package io.github.nahida4479.ripplo.bridge

import java.io.*
import org.briarproject.bramble.api.crypto.SecretKey
import java.util.concurrent.*
import org.briarproject.bramble.api.sync.*
import org.junit.Test
import org.junit.Assert.*

class BrambleExchangeTest {
    @Test fun restoredCapabilitiesIgnoreDelayedUpdatesAndWaitForStorageBeforeAck() {
        val author = "a".repeat(64)
        val versions = GroupId(ByteArray(32))
        val messages = GroupId(ByteArray(32) { 2 })
        var stored: ByteArray? = null
        var fail = false
        fun resume() = BrambleResume("test", author, { stored }, {
            if (fail) throw IOException("disk full")
            stored = it
        })
        resume().install(BrambleResume.State(author, versions, messages, "", ByteArray(32),
            1, 2, 3, Array(4) { ByteArray(32) }, true, 3, true))
        val initial = stored!!
        // Released formats had either no suffix, only the minor version,
        // or the minor version plus the private-group capability.
        for (missing in 8..10) {
            stored = initial.copyOf(initial.size - missing)
            val state = resume().restore()
            assertEquals(-1L, state.revision)
            assertEquals(missing == 8, state.privateGroups)
            assertEquals(if (missing == 10) 0 else 3, state.minor)
            assertEquals(2L, state.outgoing)
            assertEquals(3L, state.incoming)
        }
        val factory = org.briarproject.bramble.sync.MessageFactoryImpl()
        fun deliver(version: Long, groups: Boolean): Boolean {
            val r = resume()
            val state = r.restore()
            val input = ByteArrayOutputStream()
            val output = ByteArrayOutputStream()
            val sender = org.briarproject.bramble.sync.SyncRecordWriterImpl(factory,
                org.briarproject.bramble.record.RecordWriterImpl(input))
            sender.writeVersions(Versions(SyncConstants.SUPPORTED_VERSIONS))
            val body = BrambleBdf.encode(listOf(
                listOf(BrambleChat.CLIENT, 0, 3, true),
                listOf(BrambleGroups.CLIENT, 0, 0, groups),
                listOf(BrambleGroups.INVITATIONS, 0, 1, groups)), version)
            sender.writeMessage(factory.createMessage(versions, 100, body))
            sender.flush()
            val chat = BrambleChat(input.toByteArray().inputStream(), output, author,
                versions, messages, state.ready)
            r.bindNegotiation(chat)
            chat.start()
            val start = output.size()
            if (fail) {
                assertThrows(IOException::class.java) { chat.next { _, _ -> error("unexpected") } }
                assertEquals(start, output.size())
            } else {
                assertTrue(chat.next { _, _ -> error("unexpected") })
                assertTrue(output.size() > start)
            }
            return chat.privateGroups
        }
        assertTrue(deliver(2, true))
        assertTrue(deliver(5, true))
        assertEquals(5L, resume().restore().revision)
        assertTrue(deliver(4, false))
        assertTrue(deliver(5, false))
        fail = true
        assertTrue(deliver(6, false))
        assertEquals(5L, resume().restore().revision)
        fail = false
        assertFalse(deliver(6, false))
        assertEquals(6L, resume().restore().revision)
        assertFalse(deliver(5, true))
    }

    @Test fun creatorRelaysSignedRecordsAndFileFramesWithoutChangingAuthor() {
        val rng = java.security.SecureRandom()
        fun key() = org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(rng)
        fun id(g: BrambleGroups) = org.bouncycastle.util.encoders.Hex.toHexString(g.mine)
        val creator = key()
        val creatorId = id(BrambleGroups(creator, "0".repeat(64)))
        val first = BrambleGroups(key(), creatorId)
        val second = BrambleGroups(key(), creatorId)
        val left = BrambleGroups(creator, id(first))
        val right = BrambleGroups(creator, id(second))
        fun invite(host:BrambleGroups, guest:BrambleGroups):String {
            val m=host.create("ab".repeat(32),"invite",10,"Lab")
            val room=guest.receive(m.first)!!["room"] as String
            host.receive(guest.create(room,"accept",12,"").first)
            guest.receive(host.create(room,"shared",13,"").first)
            guest.receive(host.create(room,"join",11,"").first)
            return room
        }
        val room=invite(left,first)
        assertEquals(room,invite(right,second))
        fun route(m: Message): Map<String,Any> {
            val e=left.receive(m)!!
            val routed=right.forward(room,e["kind"] as String,m.timestamp,e["wire"] as String,e["id"] as String)
            assertEquals(m.id,routed.first.id)
            return second.receive(routed.first)!!
        }
        assertEquals(id(first),route(first.create(room,"join",14,"").first)["member"])
        val raw=java.nio.ByteBuffer.allocate(30774).putInt(48,30721).array()
        fun frame(bytes:ByteArray)=java.util.Base64.getEncoder().encodeToString(bytes)
        val f=first.create(room,"piece",15,frame(raw),filename="Școală.pdf")
        assertEquals("Școală.pdf",f.second["filename"])
        assertTrue(second.incoming(f.first,false).isEmpty())
        val changed=f.first.body.clone()
        changed[changed.size-4]=(changed[changed.size-4].toInt() xor 1).toByte()
        val invalid=org.briarproject.bramble.sync.MessageFactoryImpl().createMessage(f.first.groupId,15,changed)
        assertTrue(runCatching { second.receive(invalid) }.isFailure)
        assertEquals(frame(raw),route(f.first)["frame"])
        val tail=raw.copyOf(55).also { it[53]=1 }
        assertEquals(frame(tail),route(first.create(room,"piece",16,frame(tail),filename="Școală.pdf").first)["frame"])
        assertEquals("after",route(first.create(room,"post",17,"after").first)["text"])
        assertTrue(runCatching { right.forward(room,"piece",16,f.second["wire"] as String,f.second["id"] as String) }.isFailure)
        right.create(room,"closed",18,"")
        assertTrue(runCatching { right.forward(room,"piece",15,f.second["wire"] as String,f.second["id"] as String) }.isFailure)
    }

    @Test fun thirdMemberReplyWaitsForBothParentAndAuthorAcrossRestart() {
        val random = java.security.SecureRandom()
        fun key() = org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(random)
        fun id(g: BrambleGroups) = org.bouncycastle.util.encoders.Hex.toHexString(g.mine)
        val creator = key()
        val creatorId = id(BrambleGroups(creator, "0".repeat(64)))
        val alice = BrambleGroups(key(), creatorId)
        val bobKey = key()
        val bob = BrambleGroups(bobKey, creatorId)
        val salt = "42".repeat(32)
        val history = mutableListOf<Map<String,Any>>()
        fun onboard(peer: BrambleGroups): String {
            val host = BrambleGroups(creator, id(peer))
            val invite = peer.receive(host.create(salt, "invite", 10, "Friends").first)!!
            val room = invite["room"] as String
            val accept = peer.create(room, "accept", 11, "")
            host.receive(accept.first)
            val shared = peer.receive(host.create(room, "shared", 12, "").first)!!
            if (peer === bob) history.addAll(listOf(invite, accept.second, shared))
            return room
        }
        val room = onboard(alice)
        assertEquals(room, onboard(bob))
        val aj = alice.create(room, "join", 13, "")
        val bj = bob.create(room, "join", 14, "")
        val post = alice.create(room, "post", 15, "Salut")
        bob.receive(aj.first)
        bob.receive(post.first)
        val parent = post.second["id"] as String
        assertTrue(runCatching { bob.create(room, "post", 16, "bad", aj.second["id"] as String) }.isFailure)
        val reply = bob.create(room, "post", 17, "Bună", parent)
        assertEquals(parent, alice.receive(bj.first)?.let { alice.receive(reply.first)?.get("parent") })
        val carol = BrambleGroups(key(), creatorId)
        assertEquals(room, onboard(carol))
        assertTrue(carol.incoming(reply.first).isEmpty())
        assertTrue(carol.incoming(post.first).isEmpty())
        assertEquals(2, carol.incoming(aj.first).size)
        val batch = carol.incoming(bj.first)
        assertEquals(listOf("join", "post"), batch.map { it.second["kind"] })
        assertEquals(parent, batch.last().second["parent"])
        val resumed = BrambleGroups(bobKey, creatorId)
        resumed.restore(history + listOf(bj.second, aj.second, post.second))
        assertEquals(reply.first.id, resumed.create(room, "post", 17, "Bună", parent).first.id)
        assertEquals(parent, resumed.receive(reply.first)?.get("parent"))
    }

    @Test fun signedInvitationSurvivesReconnectAndBothMembersCanPost() {
        val random = java.security.SecureRandom()
        val a = org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(random)
        val b = org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(random)
        fun id(g: BrambleGroups) = org.bouncycastle.util.encoders.Hex.toHexString(g.mine)
        val sender = BrambleGroups(a, id(BrambleGroups(b, "0".repeat(64))))
        val guest = BrambleGroups(b, id(sender))
        val salt = "ab".repeat(32)
        val (invite, event) = sender.create(salt, "invite", 10, "Echipă")
        val room = event["room"] as String
        assertNotEquals(salt, room)
        assertEquals(room, guest.receive(invite)?.get("room"))
        val restored = BrambleGroups(a, id(guest))
        restored.restore(listOf(event))
        assertEquals(invite.id, restored.create(salt, "invite", 10, "Echipă").first.id)
        assertTrue(runCatching { restored.create(room, "accept", 11, "") }.isFailure)
        assertTrue(runCatching { restored.create(room, "shared", 11, "") }.isFailure)
        assertEquals("accept", restored.receive(guest.create(room, "accept", 12, "").first)?.get("kind"))
        assertEquals("shared", guest.receive(restored.create(room, "shared", 13, "").first)?.get("kind"))
        assertEquals("join", guest.receive(restored.create(room, "join", 14, "").first)?.get("kind"))
        assertEquals("join", restored.receive(guest.create(room, "join", 15, "").first)?.get("kind"))
        assertEquals("hello", guest.receive(restored.create(room, "post", 16, "hello").first)?.get("text"))
        assertEquals("salut", restored.receive(guest.create(room, "post", 17, "salut").first)?.get("text"))
        val leave = guest.create(room, "closed", 18, "").first
        assertEquals(leave.id, guest.create(room, "closed", 18, "").first.id)
        assertEquals("closed", restored.receive(leave)?.get("kind"))
        assertTrue(runCatching { restored.create(room, "post", 19, "late") }.isFailure)
        assertTrue(runCatching { guest.create(room, "post", 20, "late") }.isFailure)
        val (second, secondEvent) = restored.create("cd".repeat(32), "invite", 21, "Two")
        val secondRoom = secondEvent["room"] as String
        guest.receive(second)
        restored.receive(guest.create(secondRoom, "accept", 22, "").first)
        guest.receive(restored.create(secondRoom, "shared", 23, "").first)
        assertEquals("closed", guest.receive(restored.create(secondRoom, "closed", 24, "").first)?.get("kind"))
    }

    @Test fun corruptedStreamDoesNotReachPersistence() {
        val group = GroupId(ByteArray(32))
        val up = BrambleExchange.Direction(1, SecretKey(ByteArray(32) { 4 }))
        val down = BrambleExchange.Direction(2, SecretKey(ByteArray(32) { 5 }))
        val bytes = ByteArrayOutputStream()
        val sender = BrambleExchange(ByteArrayInputStream(byteArrayOf()), bytes, group, down, up)
        // No peer reply is available. Capture only the encrypted version negotiation.
        assertTrue(runCatching { sender.offer(byteArrayOf(1, 2), 42) }.isFailure)
        val wire = bytes.toByteArray()
        assertTrue(wire.size > 32)
        wire[wire.lastIndex] = (wire.last().toInt() xor 1).toByte()
        val receiver = BrambleExchange(ByteArrayInputStream(wire), ByteArrayOutputStream(), group, up, down)
        assertThrows(IOException::class.java) {
            receiver.receive({ error("unexpected lookup") }) { _, _ -> error("unexpected persistence") }
        }
        assertThrows(IllegalArgumentException::class.java) {
            BrambleExchange(ByteArrayInputStream(wire), bytes, group, up, up)
        }
    }

    @Test fun retransmissionAndPersistenceFailure() {
        val group = GroupId(ByteArray(32) { 7 })
        val frames = mutableMapOf<MessageId, ByteArray>()
        val pool = Executors.newSingleThreadExecutor()
        try {
            for (attempt in 0..2) {
                val a = PipedInputStream(32768)
                val b = PipedInputStream(32768)
                val up = BrambleExchange.Direction(attempt.toLong(), SecretKey(ByteArray(32) { 4 }))
                val down = BrambleExchange.Direction(attempt.toLong(), SecretKey(ByteArray(32) { 5 }))
                val sender = BrambleExchange(a, PipedOutputStream(b), group, down, up)
                val response = PipedOutputStream(a)
                val receiver = BrambleExchange(b, response, group, up, down)
                val packet = byteArrayOf(1, 2, 3)
                val sent = pool.submit<MessageId> { sender.offer(packet, 42) }
                val accepted = runCatching {
                    response.use {
                        receiver.receive(frames::containsKey) { id, data ->
                            if (attempt == 0) false else {
                                check(attempt == 1)
                                frames[id] = data
                                true
                            }
                        }
                    }
                }
                if (attempt == 0) {
                    assertTrue(accepted.isFailure)
                    assertThrows(ExecutionException::class.java) { sent.get(3, TimeUnit.SECONDS) }
                } else {
                    accepted.getOrThrow()
                    assertArrayEquals(packet, frames[sent.get(3, TimeUnit.SECONDS)])
                }
            }
            assertEquals(1, frames.size)
        } finally { pool.shutdownNow() }
    }
}
