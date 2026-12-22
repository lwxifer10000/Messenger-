"""Loopback only. No external traffic or production credentials."""
from companion import Companion, Mailbox, Nostr
import nostr_sdk as n
import asyncio
import hashlib
from pathlib import Path
import sqlite3
import ssl
import sys
import subprocess
import tempfile


class TestAdapter:
    def __init__(self):
        self.items = []
        self.writes = 0

    async def transfer(self, text):
        if text:
            self.writes += 1
            if self.writes > 1:
                raise ConnectionError("synthetic transport outage")
            self.other.items.append(text)
        else:
            return self.items


class Stalled:
    async def transfer(self, text):
        print("stalled", file=sys.stderr, flush=True)
        await asyncio.sleep(10)


async def run(root):
    key, cert = root/"test.key", root/"test.pem"
    subprocess.run(["openssl", "req", "-x509", "-nodes", "-newkey", "rsa:2048",
                    "-days", "1", "-subj", "/CN=localhost", "-keyout", key, "-out", cert],
                   check=True, stderr=subprocess.DEVNULL)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
    pin = hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest()
    a, b = {}, {}
    for route in ["session", "briar", "nostr"]:
        a[route], b[route] = TestAdapter(), TestAdapter()
        a[route].other, b[route].other = b[route], a[route]
    relay = n.LocalRelay(n.RelayBuilder().addr("127.0.0.1").auth_dm(False)
                         .database(n.NostrDatabase.lmdb(str(root / "relay"))))
    await relay.run()
    x, y = n.Keys.generate(), n.Keys.generate()
    for routes, local, peer in [(a, x, y), (b, y, x)]:
        client = Nostr(dict(secret=local.secret_key().to_hex(), peer=peer.public_key().to_hex(),
                            relays=["wss://relay.invalid"]))
        client.relays = [str(await relay.url())]
        routes["nostr"] = client
    boxes = {token*64: (routes, Mailbox(sqlite3.connect(":memory:")))
             for token, routes in [("a", a), ("b", b)]}
    boxes["c"*64] = ({"briar": Stalled(), "session": Stalled()},
                     Mailbox(sqlite3.connect(":memory:")))
    server = await asyncio.start_server(Companion(boxes).handle, "127.0.0.1", 18754, ssl=ctx)
    print(pin, flush=True)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        asyncio.run(run(Path(tmp)))
