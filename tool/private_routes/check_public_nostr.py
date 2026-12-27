"""Read-only public NIP-59 mailbox probe. Requires websockets >= 15."""
import argparse
import asyncio
import json
import secrets

from websockets.asyncio.client import connect
from websockets.exceptions import InvalidStatus
from websockets.uri import parse_uri
from websockets.proxy import get_proxy


async def check(host, direct, retry=True):
    url = "wss://" + host + "/"
    proxy = not direct and get_proxy(parse_uri(url)) is not None
    print(host, "system proxy" if proxy else "direct")
    sub = secrets.token_hex(8)
    query = {"kinds": [1059], "#p": [secrets.token_hex(32)], "limit": 1}
    try:
        async with asyncio.timeout(20):
            async with connect(url, proxy=True if proxy else None, close_timeout=2) as ws:
                await ws.send(json.dumps(["REQ", sub, query]))
                async for raw in ws:
                    message = json.loads(raw)
                    if message[:2] == ["EOSE", sub]:
                        await ws.send(json.dumps(["CLOSE", sub]))
                        print(host, "EOSE")
                        return True
                    if message[:2] == ["CLOSED", sub]:
                        print(host, "CLOSED", str(message[2]).split(":")[0][:32])
                        return False
                    if message[0] == "AUTH":
                        print(host, "AUTH challenge")
        print(host, "No EOSE")
    except InvalidStatus as error:
        status = error.response.status_code
        print(host, "HTTP", status)
        if retry and status in (502, 503, 504) and "Retry-After" not in error.response.headers:
            await asyncio.sleep(3)
            return await check(host, direct, retry=False)
    except Exception as error:
        print(host, type(error).__name__)
    return False


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--direct", action="store_true", help="Compare with the SDK's direct WSS route")
    direct = parser.parse_args().direct
    return all(await asyncio.gather(check("relay.damus.io", direct), check("nos.lol", direct)))


if __name__ == "__main__":
    raise SystemExit(0 if asyncio.run(main()) else 1)
