"""Opt-in public test. Requires websockets >=15 and compiled NostrReceiptKt."""
import asyncio
import json
import secrets
import sys
from contextlib import asynccontextmanager
from websockets.asyncio.client import connect
from websockets.exceptions import InvalidStatus

HOST = "wss://relay.damus.io/"


@asynccontextmanager
async def socket(host):
    for delay in (2, 4, 8, None):
        try:
            ws = await connect(host, close_timeout=2, open_timeout=6)
            break
        except InvalidStatus as e:
            print(host, e.response.status_code, flush=True)
            if not delay or e.response.status_code not in (502, 503, 504) or "Retry-After" in e.response.headers:
                raise
            await asyncio.sleep(delay)
    try:
        yield ws
    finally:
        await ws.close()


async def deliver(tx, rx, recipient, event):
    if event["kind"] != 1059 or ["p", recipient] not in event["tags"]:
        raise ValueError("Invalid synthetic recipient")
    if not any(tag[0] == "expiration" for tag in event["tags"]):
        raise ValueError("No expiration")
    await tx.send(json.dumps(["EVENT", event]))
    while True:
        reply = json.loads(await tx.recv())
        if reply[:2] == ["OK", event["id"]]:
            if reply[2] is not True:
                raise RuntimeError("Relay declined " + reply[3][:60])
            print("Relay OK", flush=True)
            break
    for wait in (1, 3, 6):
        await asyncio.sleep(wait)
        sub = secrets.token_hex(8)
        await rx.send(json.dumps(["REQ", sub, {"kinds": [1059], "#p": [recipient], "limit": 1}]))
        try:
            while True:
                r = json.loads(await rx.recv())
                if r[:2] == ["EVENT", sub] and r[2]["id"] == event["id"]:
                    return r[2]
                if r[:2] in (["EOSE", sub], ["CLOSED", sub]):
                    break
        finally:
            await rx.send(json.dumps(["CLOSE", sub]))
    raise RuntimeError("No matching stored event")


async def main(cp):
    # Switching relays is safe only before the synthetic packet is created.
    for host in (HOST, "wss://nos.lol/"):
        started = False
        try:
            async with socket(host) as left, socket(host) as right:
                for ws in (left, right):
                    await asyncio.wait_for(await ws.ping(), 5)
                started = True
                print("Verified both sockets", host, flush=True)
                await exchange(cp, left, right)
                return
        except (InvalidStatus, TimeoutError, OSError):
            if started or host != HOST:
                raise


async def exchange(cp, tx, rx):
    proc = await asyncio.create_subprocess_exec(
        "java", "-cp", cp, "io.github.nahida4479.ripplo.bridge.NostrReceiptKt",
        stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE)
    try:
        for kind in ("packet", "receipt"):
            recipient = (await proc.stdout.readline()).decode().strip()
            event = json.loads(await proc.stdout.readline())
            data = await deliver(tx, rx, recipient, event)
            tx, rx = rx, tx
            print("Read back", kind, flush=True)
            proc.stdin.write((json.dumps(data) + "\n").encode())
            await proc.stdin.drain()
        if await proc.stdout.readline() != b"CONFIRMED\n" or await proc.wait() != 0:
            raise RuntimeError("Receipt failed")
        print("PASS authenticated NIP-59 round trip")
    finally:
        if proc.returncode is None:
            proc.terminate()
            await proc.wait()


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] != "--send-synthetic":
        sys.exit("Explicit --send-synthetic CLASSPATH required")
    asyncio.run(asyncio.wait_for(main(sys.argv[2]), timeout=130))
