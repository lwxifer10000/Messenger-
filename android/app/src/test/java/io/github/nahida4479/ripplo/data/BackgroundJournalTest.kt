package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.mesh.Packet
import io.github.nahida4479.ripplo.platform.Opener
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class BackgroundJournalTest {
    @get:Rule val folder = TemporaryFolder()

    private fun frame(tag: Int, type: Int = Packet.DATA) =
        Packet.make(type, ByteArray(16), ByteArray(26).apply {
            this[0] = tag.toByte()
            this[24] = 1
            this[25] = 42
        }).encode()

    @Test fun fragmentsRemainInOrderAcrossBackgroundPagesAndRestart() {
        for (n in listOf(1, 30, 1800)) {
            val file = folder.newFile()
            val writer = Inbox(file)
            val chunks = List(n) { frame(2).also { assertTrue(writer.add(it, "peer")) } }
            val ids = List(21) { writer.storeLeased(ByteArray(60000))!!.receipt!! }
            val reader = Inbox(file)
            val seen = mutableListOf<String>()
            do {
                val batch = reader.drain(retainedOnly = true)
                assertTrue(batch.isNotEmpty())
                for (item in batch) {
                    val receipt = requireNotNull(item.receipt)
                    seen.add(receipt)
                    assertTrue(reader.confirm(receipt))
                }
            } while (reader.needsDrain())
            assertEquals(ids, seen)
            assertTrue(reader.drain(retainedOnly = true).isEmpty())
            assertNull(reader.drainDelay())
            val remaining = Inbox(file).drain(restart = true)
            assertEquals(chunks.size, remaining.size)
            chunks.forEachIndexed { index, bytes -> assertArrayEquals(bytes, remaining[index].packet) }
            assertTrue(Inbox(file).drain().isEmpty())
        }
    }

    @Test fun attachedConsumerDrainsKnownDataInOrderOnly() {
        val q = Inbox(folder.newFile())
        for (i in 0..34) assertTrue(q.add(frame(if (i % 2 == 0) 1 else 3), "peer$i"))
        assertTrue(q.addOpened(ByteArray(80), null, true))
        assertTrue(q.add(frame(2, Packet.APP), "unknown"))
        val first = q.drain(retainedOnly = true, acceptData = true)
        assertEquals((0..31).map { "peer$it" }, first.map { it.from })
        assertFalse(q.needsDrain())
        for (row in first) assertTrue(q.confirm(row.receipt!!))
        assertTrue(q.needsDrain())
        val rest = q.drain(retainedOnly = true, acceptData = true)
        assertEquals(listOf("peer32","peer33","peer34"), rest.take(3).map { it.from })
        for (row in rest) assertTrue(q.confirm(row.receipt!!))
        assertEquals("unknown", q.drain().single().from)
    }

    @Test fun interruptedRawHandoffKeepsBytesAndSenderUntilConfirmed() {
        val file = folder.newFile()
        val q = Inbox(file)
        val frames = List(33) { frame(if (it % 2 == 0) 1 else 3) }
        frames.forEachIndexed { i, frame -> assertTrue(q.add(frame, "peer$i")) }
        val first = q.drain(retainedOnly = true, acceptData = true)
        assertEquals(32, first.size)
        assertTrue(q.confirm(first[0].receipt!!))
        val next = Inbox(file)
        val again = next.drain(restart = true, acceptData = true)
        assertEquals(32, again.size)
        assertEquals(first[1].receipt, again[0].receipt)
        again.forEachIndexed { i, item ->
            assertFalse(item.opened())
            assertArrayEquals(frames[i+1],item.packet)
            assertEquals("peer" + (i+1), item.from)
            assertTrue(next.confirm(item.receipt!!))
        }
        assertTrue(Inbox(file).drain().isEmpty())
    }

    @Test fun storageGetsTwoBoundedRetries() {
        val q = Inbox(folder.newFile())
        assertTrue(q.add(frame(3), "sender"))
        val id = q.drain(acceptData = true).single().receipt!!
        assertEquals(false, q.storageRetry(id))
        assertEquals("sender", q.retryReleased(id)!!.from)
        assertEquals(true, q.storageRetry(id))
        assertEquals(id, q.retryReleased(id, late = true)!!.receipt)
        assertNull(q.storageRetry(id))
        assertNull(q.drainDelay())
    }

    @Test fun lateRecoveryIsBoundedAndKeepsTheOriginalReceipt() {
        val q = Inbox(folder.newFile())
        val id = q.storeLeased(ByteArray(80))!!.receipt!!
        assertTrue(q.deferOpen(id))
        assertNotNull(q.retryReleased(id))
        assertFalse(q.deferOpen(id))
        assertTrue(q.allowLateRetry(id))
        assertEquals(id, q.retryReleased(id, late = true)!!.receipt)
        assertFalse(q.deferOpen(id))
        assertFalse(q.allowLateRetry(id))
        assertEquals(id, q.drain(restart = true).single().receipt)
    }

    @Test fun successfulAlertClearsPendingMarkerOnDisk() {
        val file = folder.newFile()
        val q = Inbox(file)
        assertTrue(Opener.Result(ByteArray(80), null, true) {}.store(q, null))
        assertFalse(Inbox(file).drain(retainedOnly = true).single().alertPending)
    }

    @Test fun unclassifiedRecordsRemainBarriers() {
        for (raw in listOf(frame(1), frame(3), frame(2, Packet.APP), frame(2).apply { this[0] = 0 })) {
            val q = Inbox(folder.newFile())
            assertTrue(q.add(frame(2), "peer"))
            assertTrue(q.add(raw, "peer"))
            assertTrue(q.addOpened(ByteArray(80), null, true))
            assertTrue(q.drain(retainedOnly = true).isEmpty())
            assertNull(q.drainDelay())
            assertEquals(3, q.drain().size)
        }
    }

    @Test fun throwingReceiverReleasesLeaseImmediately() {
        val q = Inbox(folder.newFile())
        val result = Opener.Result(ByteArray(80), null, true, null)
        assertTrue(result.store(q) { error("detached") })
        val replay = q.drain(retainedOnly = true).single()
        assertTrue(q.confirm(replay.receipt!!))
        assertTrue(q.drain().isEmpty())
    }

    @Test fun failureToAppendNeverAlertsOrHandsOff() {
        val q = Inbox(folder.newFolder())
        for (withReceiver in listOf(true, false)) {
            var alerted = false
            val result = Opener.Result(ByteArray(80), null, true) { alerted = true }
            val deliver: ((Inbox.Item) -> Boolean)? = if (withReceiver) {
                { fail("unexpected delivery"); false }
            } else null
            assertFalse(result.store(q, deliver))
            assertFalse(alerted)
        }
    }

    @Test fun durableBeforeAlertAndNotificationFailureDoesNotStrandLease() {
        val file = folder.newFile()
        val q = Inbox(file)
        val events = mutableListOf<String>()
        val result = Opener.Result(ByteArray(80), null, true) {
            assertEquals(1, Inbox(file).drain(retainedOnly = true).size)
            events.add("stored")
            throw SecurityException("notification unavailable")
        }
        assertTrue(result.store(q) {
            events.add("deliver")
            false
        })
        assertEquals(listOf("stored", "deliver"), events)
        assertTrue(Inbox(file).drain(retainedOnly = true).single().alertPending)
        val replay = q.drain(retainedOnly = true).single()
        assertTrue(q.confirm(replay.receipt!!))
        assertTrue(Inbox(file).drain().isEmpty())
    }
}
