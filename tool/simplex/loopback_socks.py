"""SOCKS5 fixture for the isolated SMP/XFTP namespace. No external routes."""
import asyncio
import socket


async def copy(reader, writer):
    while data := await reader.read(65536):
        writer.write(data)
        await writer.drain()
    writer.write_eof()


async def handle(reader, writer):
    take = reader.readexactly
    upstream = None
    try:
        version, count = await take(2)
        methods = await take(count)
        if version != 5 or not ({0, 2} & set(methods)):
            return
        auth = 2 if 2 in methods else 0
        writer.write(bytes([5, auth]))
        if auth:
            version, size = await take(2)
            if version != 1:
                return
            await take(size)
            await take((await take(1))[0])
            writer.write(bytes([1, 0]))
        version, command, reserved, kind = await take(4)
        if (version, command, reserved) != (5, 1, 0):
            return
        if kind == 1:
            host = socket.inet_ntoa(await take(4))
        elif kind == 3:
            host = (await take((await take(1))[0])).decode('ascii')
        else:
            return
        port = int.from_bytes(await take(2), 'big')
        if host not in ('127.0.0.1', '127.0.0.2') or port not in (5223, 5233):
            return
        source, upstream = await asyncio.open_connection(host, port)
        writer.write(bytes([5, 0, 0, 1, 127, 0, 0, 1, 0, 0]))
        await asyncio.gather(copy(reader, upstream), copy(source, writer))
    except (OSError, asyncio.IncompleteReadError, UnicodeError):
        pass
    finally:
        if upstream:
            upstream.close()
        writer.close()


async def main():
    async with await asyncio.start_server(handle, '127.0.0.1', 9150) as server:
        await server.serve_forever()


asyncio.run(main())
