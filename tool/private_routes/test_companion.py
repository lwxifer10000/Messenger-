import base64
import json
import sqlite3
import tempfile
from pathlib import Path
import unittest
from unittest.mock import patch, AsyncMock

import nostr_sdk as n
from companion import Mailbox, Nostr, Session, Briar, Companion, PREFIX

DATA = base64.b64encode(b"sealed").decode()
FRAME = PREFIX + DATA


class TestAdapters(unittest.IsolatedAsyncioTestCase):
    async def test_real_nip59(self):
        a, b, outsider = [n.Keys.generate() for _ in range(3)]

        def make(local, peer):
            return Nostr(dict(secret=local.secret_key().to_hex(), peer=peer.public_key().to_hex(),
                              relays=["wss://relay.invalid"]))

        sender = make(a, b)
        event = await sender.wrap(FRAME)
        self.assertNotEqual(event.author(), a.public_key())
        self.assertNotIn(FRAME, event.as_json())
        self.assertEqual(await make(b, a).unwrap(event), FRAME)
        with self.assertRaises(ValueError):
            await make(b, outsider).unwrap(event)
        with self.assertRaises(ValueError):
            Nostr(dict(secret=a.secret_key().to_hex(), peer=b.public_key().to_hex(),
                       relays=["ws://relay.invalid"]))

    async def test_private_relay(self):
        await self.relay_round_trip(False)

    async def test_authenticated_relay(self):
        await self.relay_round_trip(True)

    async def relay_round_trip(self, auth):
        a, b = n.Keys.generate(), n.Keys.generate()
        with tempfile.TemporaryDirectory() as tmp:
            builder = n.RelayBuilder().addr("127.0.0.1").auth_dm(auth)
            if auth:
                builder = builder.nip42(n.RelayBuilderNip42(mode=n.RelayBuilderNip42Mode.BOTH))
            relay = n.LocalRelay(builder.database(n.NostrDatabase.lmdb(tmp)))
            await relay.run()
            try:
                def make(local, peer):
                    return Nostr(dict(secret=local.secret_key().to_hex(), peer=peer.public_key().to_hex(),
                                      relays=["wss://relay.invalid"], nip42=auth))
                sender, receiver = make(a, b), make(b, a)
                # Isolated SDK relay. Production configuration only accepts WSS.
                sender.relays = receiver.relays = [str(await relay.url())]
                await sender.transfer(FRAME)
                self.assertEqual(await receiver.transfer(None), [FRAME])
            finally:
                relay.shutdown()

    async def test_session_cli(self):
        peer = "05" + "1"*64
        client = Session(dict(peer=peer, store="/tmp"))
        proc = AsyncMock(returncode=0)
        async def answer(obj):
            proc.communicate.return_value = (json.dumps(dict(ok=True, chat=peer, **obj)).encode(), b"")
        with patch("companion.asyncio.create_subprocess_exec", return_value=proc) as call:
            await answer(dict(state="sent", unknown=False))
            await client.transfer(FRAME)
            self.assertNotIn(FRAME, call.call_args.args)
            proc.communicate.assert_awaited_once_with(FRAME.encode())
            await answer(dict(state="unknown", unknown=True))
            with self.assertRaises(ValueError):
                await client.transfer(FRAME)
            row = {"from": peer, "chat": peer, "mine": False, "text": FRAME}
            await answer(dict(messages=[row, dict(row, mine=True), {**row, "from": "other"}]))
            self.assertEqual(await client.transfer(None), [FRAME])

    async def test_briar_headless(self):
        client = Briar(dict(contact=42, bearer="t"*32))
        with patch("companion.HTTPConnection") as http:
            response = http.return_value.getresponse.return_value
            response.status = 200
            row = dict(contactId=42, local=False, type="PrivateMessage", text=FRAME)
            response.read.return_value = json.dumps([row, dict(row, contactId=43), dict(row, local=True)])
            self.assertEqual(await client.transfer(None), [FRAME])
            await client.transfer(FRAME)
            self.assertEqual(http.return_value.request.call_args.args[:3],
                             ("POST", "/v1/messages/42", json.dumps({"text": FRAME})))
            response.status = 307
            with self.assertRaises(ValueError):
                await client.transfer(FRAME)

    async def test_reopen_and_remote_outage(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "inbox.db"
            db = sqlite3.connect(path)
            frames = [PREFIX + base64.b64encode(i.to_bytes(2, "big")).decode()
                      for i in range(600)]
            pending = Mailbox(db).read("briar", frames)
            self.assertEqual(len(pending), 8)
            self.assertEqual(db.execute("SELECT count(*) FROM queue").fetchone()[0], 512)
            db.close()
            db = sqlite3.connect(path)
            try:
                adapter = AsyncMock()
                adapter.transfer.side_effect = ConnectionError()
                bridge = Companion({"local": ({"briar": adapter}, Mailbox(db))})
                read = await bridge.dispatch(["local", "briar", "read", ""])
                self.assertEqual(read["packets"], pending)
                adapter.transfer.assert_not_called()
            finally:
                db.close()

    async def test_queue(self):
        db = sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        box = Mailbox(db)
        client = AsyncMock()
        client.transfer.return_value = [FRAME, None, FRAME, "MR1.invalid!", "other"]
        bridge = Companion({"local": ({"session": client}, box)})
        with self.assertRaises(ValueError):
            await bridge.dispatch(["wrong", "session", "read", ""])
        with self.assertRaises(ValueError):
            await bridge.dispatch(["local", "nostr", "read", ""])
        with self.assertRaises(ValueError):
            await bridge.dispatch(["local", "session", "send", "A"*20000])
        client.transfer.assert_not_called()
        read = ["local", "session", "read", ""]
        self.assertEqual((await bridge.dispatch(read))["packets"], [DATA])
        digest = db.execute("SELECT digest FROM queue").fetchone()[0]
        self.assertEqual((await bridge.dispatch(read))["packets"], [DATA])
        await bridge.dispatch(["local", "session", "defer", digest])
        self.assertEqual((await bridge.dispatch(read))["packets"], [])
        db.execute("UPDATE queue SET due=0")
        await bridge.dispatch(["local", "session", "consume", digest])
        self.assertEqual((await bridge.dispatch(read))["packets"], [])


if __name__ == "__main__":
    unittest.main()
