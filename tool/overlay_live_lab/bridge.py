"""CI-only Unix socket handoff / fixed-service Lokinet SOCKS bridge.

Only the SDK namespace can reach the local TCP proxy. The server namespace
has no non-loopback interface. No arbitrary destination or operating-system
DNS lookup is implemented. No credentials or message contents are printed.
"""
import argparse
import asyncio
import hmac
import os
import socket
from collections import defaultdict

CHUNK = 24 * 1024
MAX_BYTES = 64 * 1024 * 1024
MAX_CONNECTIONS = 32
COUNTS = defaultdict(int)


async def close(writer):
    if writer:
        writer.close()
        try:
            await writer.wait_closed()
        except (OSError, ConnectionError):
            pass


async def copy(reader, writer, key=None):
    total = 0
    while data := await reader.read(CHUNK):
        total += len(data)
        if total > MAX_BYTES or key and COUNTS[key] + len(data) > MAX_BYTES:
            raise OSError("fixture limit")
        writer.write(data)
        await writer.drain()
        if key:
            COUNTS[key] += len(data)
    if writer.can_write_eof():
        writer.write_eof()


async def pipes(left, right, port=None):
    a, aw = left
    b, bw = right
    tasks = [
        asyncio.create_task(copy(a, bw, (port, "up") if port else None)),
        asyncio.create_task(copy(b, aw, (port, "down") if port else None)),
    ]
    try:
        # Preserve half-close for TLS/TCP; a bounded lifetime caps idle sockets.
        await asyncio.wait_for(asyncio.gather(*tasks), 420)
    finally:
        for t in tasks:
            t.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)


async def report():
    while True:
        await asyncio.sleep(3)
        print(
            "private_bytes "
            + " ".join(
                f"{name}_{direction}={COUNTS[(port, direction)]}"
                for name, port in (("smp", 5223), ("xftp", 5233))
                for direction in ("up", "down")
            ),
            flush=True,
        )


async def sized(reader):
    n = (await reader.readexactly(1))[0]
    if not n:
        raise ValueError("empty")
    return await reader.readexactly(n)


async def authenticate(reader, writer, user, password):
    if await reader.readexactly(1) != b"\x05" or 2 not in await sized(reader):
        raise ValueError("auth required")
    writer.write(b"\x05\x02")
    await writer.drain()
    if await reader.readexactly(1) != b"\x01":
        raise ValueError("version")
    actual_user, actual_pass = await sized(reader), await sized(reader)
    if not (hmac.compare_digest(actual_user, user) & hmac.compare_digest(actual_pass, password)):
        writer.write(b"\x01\x01")
        await writer.drain()
        raise ValueError("bad credentials")
    writer.write(b"\x01\x00")
    await writer.drain()
    header = await reader.readexactly(4)
    if header[:3] != b"\x05\x01\x00":
        raise ValueError("invalid action")
    if header[3] == 1:
        host = await reader.readexactly(4)
        allowed = host == b"\x7f\x00\x00\x01"
    elif header[3] == 3:
        allowed = await sized(reader) == b"127.0.0.1"
    else:
        raise ValueError("unknown address type")
    port = int.from_bytes(await reader.readexactly(2), "big")
    if not allowed or port not in (5223, 5233):
        raise ValueError("forbidden destination")
    return port


async def lokinet_connect(destination, port):
    # Only an exact private address previously resolved by Lokinet's DNS
    # and bound to its TUN. There is deliberately no OS fallback dialer.
    if not destination.startswith("10.77.") or destination == "10.77.0.1":
        raise ValueError("invalid mapped address")
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, b"lokibench\0")
        sock.bind(("10.77.0.1", 0))
        sock.setblocking(False)
        await asyncio.wait_for(asyncio.get_running_loop().sock_connect(sock, (destination, port)), 15)
        pair = await asyncio.open_connection(sock=sock)
        sock = None
        return pair
    finally:
        if sock:
            sock.close()


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("unix-to-local", "tcp-to-unix", "lokinet-socks"))
    parser.add_argument("--socket", required=True)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int)
    parser.add_argument("--destination")
    opts = parser.parse_args()
    slots = asyncio.Semaphore(MAX_CONNECTIONS)
    if opts.mode == "lokinet-socks":
        user = os.environ["MESSENGER_LAB_AUTH_USER"].encode()
        password = os.environ["MESSENGER_LAB_AUTH_PASS"].encode()
        assert len(user) == len(password) == 32
        asyncio.create_task(report())

    async def handler(reader, writer):
        other = None
        if slots.locked():
            await close(writer)
            return
        async with slots:
            try:
                port = None
                if opts.mode == "unix-to-local":
                    other = await asyncio.open_connection("127.0.0.1", opts.port)
                elif opts.mode == "tcp-to-unix":
                    other = await asyncio.open_unix_connection(opts.socket)
                else:
                    port = await asyncio.wait_for(authenticate(reader, writer, user, password), 8)
                    other = await lokinet_connect(opts.destination, port)
                    writer.write(b"\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x00")
                    await writer.drain()
                await pipes((reader, writer), other, port)
            except (OSError, ValueError, asyncio.IncompleteReadError, asyncio.TimeoutError):
                pass
            finally:
                await close(writer)
                if other:
                    await close(other[1])

    if opts.mode != "tcp-to-unix":
        server = await asyncio.start_unix_server(handler, opts.socket)
        os.chmod(opts.socket, 0o600)
    else:
        if opts.bind not in ("127.0.0.1", "10.77.0.1"):
            raise ValueError("invalid bind")
        server = await asyncio.start_server(handler, opts.bind, opts.port)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
