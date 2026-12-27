"""Diagnostic only. Run with the JVM classpath for NostrPublicReadKt.

The SDK reads on loopback. Python handles TLS via the configured system proxy.
Only one synthetic mailbox REQ per connection may reach a fixed public relay.
No events, authentication responses, proxy fallback or saved identities.
"""
import asyncio
import json
import os
import re
import sys
from collections import Counter

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve
from websockets.exceptions import InvalidStatus
from websockets.proxy import get_proxy
from websockets.uri import parse_uri

RELAYS = {"/0": "wss://relay.damus.io/", "/1": "wss://nos.lol/"}


def mailbox(raw):
    op, sub, query = json.loads(raw)
    if (op != "REQ" or not isinstance(sub, str) or not re.fullmatch(r"[a-zA-Z0-9_-]{1,128}", sub)
            or set(query) != {"kinds", "#p", "limit"} or query["kinds"] != [1059]
            or query["limit"] != 128 or not isinstance(query["#p"], list)
            or len(query["#p"]) != 1 or not re.fullmatch("[a-f0-9]{64}", query["#p"][0])):
        raise ValueError("Unexpected SDK request")
    return sub, json.dumps([op, sub, query])


async def main(cp):
    completed = Counter()

    # Connect upstream before the SDK starts its mailbox timer. Otherwise
    # a failed WSS upgrade looks like a truncated subscription to the SDK.
    upstream = {}

    async def upgrade(local, request):
        url = RELAYS.get(request.path)
        if not url or not get_proxy(parse_uri(url)):
            return local.respond(403, "No approved proxy route")
        try:
            upstream[local] = await connect(url, proxy=True, open_timeout=4, close_timeout=1)
        except InvalidStatus as exc:
            status = exc.response.status_code
            print(url, "HTTP", status)
            # Avoid an immediate SDK retry if the upstream requested backoff.
            if "Retry-After" in exc.response.headers:
                return local.respond(429, "Retry later")
            return local.respond(status if status in (502, 503, 504) else 403, "Upgrade failed")
        except Exception as exc:
            print(url, type(exc).__name__)
            return local.respond(403, "Connection unavailable")

    async def probe(local):
        url = RELAYS[local.request.path]
        remote = upstream.pop(local)
        try:
            async with asyncio.timeout(6):
                sub, request = mailbox(await local.recv())
                await remote.send(request)
                async for raw in remote:
                    response = json.loads(raw)
                    if response[:2] == ["EOSE", sub]:
                        await local.send(raw)
                        completed[url] += 1
                        print(url, "EOSE")
                        await remote.send(json.dumps(["CLOSE", sub]))
                        break
                    if response[0] == "AUTH" or response[:2] in (
                            ["EVENT", sub], ["CLOSED", sub]):
                        await local.send(raw)
                        if response[0] == "CLOSED":
                            return
                # Let the SDK consume EOSE before closing its connection.
                await local.wait_closed()
        except Exception as exc:
            print(url, type(exc).__name__)
        finally:
            await remote.close()

    async with serve(probe, "127.0.0.1", 0, max_size=2048, process_request=upgrade) as server:
        port = server.sockets[0].getsockname()[1]
        proc = await asyncio.create_subprocess_exec(
            "java", "-cp", cp, "io.github.nahida4479.ripplo.bridge.NostrPublicReadKt",
            env={**os.environ, "NOSTR_READ_PROBE_PORT": str(port)})
        status = await proc.wait()
        for remote in list(upstream.values()):
            await remote.close()
        if status or any(completed[url] != 2 for url in RELAYS.values()):
            raise SystemExit("Incomplete SDK read through system proxy")


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1]))
