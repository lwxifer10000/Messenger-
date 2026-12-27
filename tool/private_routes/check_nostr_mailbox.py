"""Run with python3 check_nostr_mailbox.py <JVM classpath including NostrMailboxKt>."""
import asyncio
import json
import os
import sys
from collections import Counter

from websockets.asyncio.server import serve


async def main(classpath):
    requests = Counter()
    writes = Counter()
    ids = set()
    recovery = []

    async def upgrade(ws, request):
        if request.path == "/transient":
            requests["upgrade"] += 1
            if requests["upgrade"] == 1:
                return ws.respond(503, "Temporary outage")

    async def handle(ws):
        async for message in ws:
            request = json.loads(message)
            if request[0] == "EVENT":
                path = ws.request.path
                event = request[1]
                assert event["kind"] == 1059
                if path == "/interrupted":
                    recovery.append(event)
                    await ws.send(json.dumps(["OK", event["id"], True, ""]))
                    continue
                ids.add(event["id"])
                writes[path.lstrip("/")] += 1
                if path == "/hang":
                    continue
                if path == "/normal":
                    await asyncio.sleep(0.1)
                ok = path in ("/normal", "/accept")
                await ws.send(json.dumps(["OK", event["id"], ok, "" if ok else "blocked: test"]))
                continue
            if request[0] != "REQ":
                continue
            path = ws.request.path
            requests[path] += 1
            if path in ("/interrupted", "/transient"):
                for event in recovery:
                    await ws.send(json.dumps(["EVENT", request[1], event]))
                if path == "/interrupted" and requests[path] == 1:
                    await ws.close(1011, "interrupted before EOSE")
                    return
                else:
                    await ws.send(json.dumps(["EOSE", request[1]]))
            elif path == "/closed":
                await ws.send(json.dumps(["CLOSED", request[1], "restricted: test"]))
            elif path == "/ok":
                await ws.send(json.dumps(["EOSE", request[1]]))
            # The silent mailbox accepts REQ but never finishes the response.

    async with serve(handle, "127.0.0.1", 0, process_request=upgrade) as server:
        port = server.sockets[0].getsockname()[1]
        process = await asyncio.create_subprocess_exec(
            "java", "-cp", classpath,
            "io.github.nahida4479.ripplo.bridge.NostrMailboxKt",
            env={**os.environ, "MAILBOX_TEST_PORT": str(port)},
        )
        if await process.wait() or any(requests[path] < count for path, count in
                                      {"/closed": 2, "/silent": 1, "/ok": 2}.items()):
            raise SystemExit("SDK mailbox test failed")
        if requests["upgrade"] != 2 or requests["/transient"] != 1:
            raise SystemExit("Missing or repeated handshake retry")
        if len(recovery) != 1 or requests["/interrupted"] != 3:
            raise SystemExit("Unexpected mailbox retry count")
        if writes != Counter(hang=3, accept=3, normal=4, reject=2, deny=1) or len(ids) != 13:
            raise SystemExit(f"Unexpected SDK writes {writes}, distinct IDs {len(ids)}")


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1]))
