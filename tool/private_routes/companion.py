"""Experimental single-user, loopback-only transport for sealed Messenger frames."""
import asyncio
import base64
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import sqlite3
import ssl
import sys
import time
from datetime import timedelta
from http.client import HTTPConnection

PREFIX = "MR1."
PORT = 18754
LIMIT = 14000


def check(ok):
    if not ok:
        raise ValueError("invalid route or frame")


def unframe(text):
    check(isinstance(text, str) and text.startswith(PREFIX) and len(text) <= 18672)
    data = base64.b64decode(text[len(PREFIX):], validate=True)
    check(0 < len(data) <= LIMIT)
    return data


class Briar:
    def __init__(self, config):
        self.peer = config["contact"]
        check(type(self.peer) is int and self.peer > 0)
        self.token = config["bearer"]
        check(re.fullmatch(r"[a-zA-Z0-9+/=_-]{24,256}", self.token))

    def request(self, text=None):
        conn = HTTPConnection("127.0.0.1", 7000, timeout=6)
        try:
            headers = {"Authorization": "Bearer " + self.token, "Content-Type": "application/json"}
            body = json.dumps({"text": text}) if text else None
            conn.request("POST" if text else "GET", f"/v1/messages/{self.peer}", body, headers)
            response = conn.getresponse()
            check(200 <= response.status < 300)
            if not text:
                rows = json.loads(response.read(4 * 1024 * 1024 + 1))
                check(isinstance(rows, list))
                return [m.get("text") for m in rows if isinstance(m, dict)
                        and m.get("type") == "PrivateMessage" and m.get("local") is False
                        and m.get("contactId") == self.peer]
        finally:
            conn.close()

    async def transfer(self, text):
        return await asyncio.to_thread(self.request, text)


class Session:
    def __init__(self, config):
        self.peer = config["peer"]
        check(re.fullmatch("05[0-9a-f]{64}", self.peer))
        self.store = config["store"]
        check(Path(self.store).is_absolute() and Path(self.store).is_dir())

    async def transfer(self, text):
        # Dedicated unlocked s05 store. Never supply seed material to the bridge.
        args = ["send", "--chat", self.peer, "--text", "-"] if text else [
            "read", "--chat", self.peer, "--limit", "128"]
        proc = await asyncio.create_subprocess_exec(
            "s05", "--store", self.store, *args, stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
        try:
            result, _ = await proc.communicate(text.encode() if text else b"")
        finally:
            if proc.returncode is None:
                proc.kill()
                await proc.wait()
        check(proc.returncode == 0 and len(result) <= 4 * 1024 * 1024)
        obj = json.loads(result)
        check(obj["ok"] is True and obj["chat"] == self.peer)
        if text:
            check(obj["state"] == "sent" and obj["unknown"] is False)
        else:
            return [m.get("text") for m in obj["messages"] if m.get("mine") is False
                    and m.get("from") == self.peer and m.get("chat") == self.peer]


class Nostr:
    def __init__(self, config):
        import nostr_sdk as n
        self.n = n
        keys = n.Keys.parse(config["secret"])
        self.signer = n.NostrSigner.keys(keys)
        self.author = keys.public_key()
        self.peer = n.PublicKey.parse(config["peer"])
        check(self.author != self.peer)
        self.auth = config.get("nip42", False)
        check(type(self.auth) is bool)
        self.relays = config["relays"]
        check(1 <= len(self.relays) <= 4)
        check(not self.auth or len(self.relays) == 1)
        for url in self.relays:
            check(url.startswith("wss://") and "@" not in url and "#" not in url)
            n.RelayUrl.parse(url)

    async def wrap(self, text):
        n = self.n
        rumor = n.EventBuilder.private_msg_rumor(self.peer, text).build(self.author)
        expiry = n.Tag.expiration(n.Timestamp.from_secs(int(time.time()) + 604800))
        return await n.gift_wrap(self.signer, self.peer, rumor, [expiry])

    async def unwrap(self, event):
        n = self.n
        check(event.verify() and event.kind() == n.Kind(1059) and not event.is_expired())
        gift = await n.UnwrappedGift.from_gift_wrap(self.signer, event)
        rumor = gift.rumor()
        check(gift.sender() == self.peer and rumor.author() == self.peer
              and rumor.kind() == n.Kind(14))
        check(["p", self.author.to_hex()] in [t.as_vec() for t in rumor.tags().to_vec()])
        check(-300 <= int(time.time()) - rumor.created_at().as_secs() <= 604800)
        return rumor.content()

    async def transfer(self, text):
        n = self.n
        # Only the dedicated mailbox key may authenticate, only on explicit
        # opt-in. Avoid linking the same authenticated key across relays.
        client = n.Client(self.signer) if self.auth else n.Client()
        client.automatic_authentication(self.auth)
        try:
            for url in self.relays:
                await client.add_relay(n.RelayUrl.parse(url))
            check((await client.try_connect(timedelta(seconds=4))).success)
            if text:
                check((await client.send_event(await self.wrap(text))).success)
                return
            query = n.Filter().kind(n.Kind(1059)).pubkey(self.author).limit(128)
            events = await client.fetch_events(query, timedelta(seconds=5))
            result = []
            for event in events.to_vec():
                try:
                    result.append(await self.unwrap(event))
                except Exception:
                    # Reject unrelated, expired and invalid gifts independently.
                    continue
            return result
        finally:
            await client.shutdown()


class Mailbox:
    def __init__(self, db):
        self.db = db
        db.execute("CREATE TABLE IF NOT EXISTS queue(route TEXT, digest TEXT, data BLOB, "
                   "due INTEGER, expires INTEGER, PRIMARY KEY(route,digest))")

    def read(self, route, frames):
        now = int(time.time())
        with self.db:
            self.db.execute("DELETE FROM queue WHERE expires <= ?", (now,))
            pending = self.db.execute(
                "SELECT count(*) FROM queue WHERE route=? AND data IS NOT NULL", (route,)
            ).fetchone()[0]
            for frame in frames:
                if pending >= 512:
                    # Never evict an older unprocessed frame to fit a new one.
                    break
                try:
                    data = unframe(frame)
                except ValueError:
                    continue
                digest = hashlib.sha256(data).hexdigest()
                cursor = self.db.execute("INSERT OR IGNORE INTO queue VALUES(?,?,?,?,?)",
                                         (route, digest, data, now, now + 8 * 86400))
                pending += cursor.rowcount
            rows = self.db.execute("SELECT data FROM queue WHERE route=? AND due<=? "
                                   "AND data IS NOT NULL ORDER BY due,rowid LIMIT 8", (route, now))
            result = []
            for row, in rows:
                if sum(map(len, result)) + 4*((len(row)+2)//3) > 64000:
                    break
                result.append(base64.b64encode(row).decode())
            return result

    def update(self, route, action, digest):
        check(re.fullmatch("[a-f0-9]{64}", digest))
        with self.db:
            self.db.execute("UPDATE queue SET data=CASE WHEN ? THEN NULL ELSE data END,"
                            "due=? WHERE route=? AND digest=?",
                            (action == "consume", int(time.time())+600, route, digest))


class Companion:
    def __init__(self, boxes):
        self.boxes = boxes
        self.locks = {}

    async def dispatch(self, request):
        token, route, action, data = request
        check(isinstance(token, str) and isinstance(data, str))
        box = next((v for k, v in self.boxes.items() if hmac.compare_digest(token, k)), None)
        check(box and route in box[0])
        adapters, mailbox = box
        if action in ("consume", "defer"):
            mailbox.update(route, action, data)
            return {"ok": True}
        check(action in ("send", "read"))
        text = PREFIX + data if action == "send" else None
        if text:
            unframe(text)
        # A previous response may have been lost. Drain it before making
        # another remote request, including while that provider is down.
        if not text:
            queued = mailbox.read(route, [])
            if queued:
                return {"ok": True, "packets": queued}
        lock = self.locks.setdefault((token, route), asyncio.Lock())
        async with lock:
            frames = await adapters[route].transfer(text)
        if text:
            return {"ok": True}
        return {"ok": True, "packets": mailbox.read(route, frames)}

    async def handle(self, reader, writer):
        try:
            async with asyncio.timeout(16):
                result = await self.dispatch(json.loads(await reader.readline()))
                writer.write(json.dumps(result).encode()+b"\n")
                await writer.drain()
        except Exception as error:
            # Finish the frame explicitly so the sender can fail over now
            # instead of waiting for a transport-level TLS close timeout.
            if not writer.is_closing():
                writer.write(b'{"ok":false}\n')
                await writer.drain()
            print("Route request failed", type(error).__name__, file=sys.stderr)
        finally:
            writer.close()


async def serve(root):
    check(root.is_dir() and root.stat().st_mode & 0o077 == 0)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    ctx.load_cert_chain(root/"cert.pem", root/"key.pem")
    cert = ssl.PEM_cert_to_DER_cert((root/"cert.pem").read_text())
    pin = hashlib.sha256(cert).hexdigest()
    boxes = {}
    types = {"nostr": Nostr, "briar": Briar, "session": Session}
    for path in root.glob("*.json"):
        check(re.fullmatch("[a-zA-Z0-9_-]+", path.stem))
        config = json.loads(path.read_text())
        adapters = {name: types[name](value) for name, value in config.items()}
        check(adapters)
        token = secrets.token_hex(32)
        # A change in the remote bindings must never inherit the old inbox.
        scope = hashlib.sha256(path.read_bytes()).hexdigest()
        boxes[token] = adapters, Mailbox(sqlite3.connect(root/f"{path.stem}-{scope}.sqlite"))
        (root/(path.stem+".pair")).write_text(f"mr1/{pin}/{token}/" + ",".join(adapters))
    check(boxes)
    server = await asyncio.start_server(Companion(boxes).handle, "127.0.0.1", PORT,
                                        ssl=ctx, ssl_handshake_timeout=3, limit=20000)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    os.umask(0o077)
    asyncio.run(serve(Path(sys.argv[1])))
