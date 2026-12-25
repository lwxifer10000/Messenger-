package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.mesh.Packet
import io.github.nahida4479.ripplo.platform.Opener
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class BackgroundJournalTest {
    @get:Rule val folder = TemporaryFolder()
    @Test fun newDataAndKeyRecoveryWakeAttachedConsumer() {
        val q = Inbox(folder.newFile())
        assertTrue(q.drain().isEmpty())
        assertTrue(q.add(frame(1), "peer"))
        assertEquals(40L, q.drainDelay())
        val raw = q.drain(retainedOnly = true, acceptData = true).single()
        assertTrue(q.confirm(raw.receipt!!))
        assertTrue(q.addOpened(ByteArray(80), null, true))
        val id = q.drain().single().receipt!!
        assertTrue(q.deferOpen(id, missingKey = true))
        assertTrue(q.keyAvailable())
        assertEquals(id, q.drain().single().receipt)
        assertFalse(q.keyAvailable())
    }

    @Test fun fullJournalAllowsOnlyBoundedRawHandoff() {
        val file = folder.newFile()
        val q = Inbox(file)
        repeat(1800) { assertTrue(q.add(frame(1), "peer")) }
        repeat(200) { assertTrue(q.addOpened(ByteArray(80), null, true)) }
        assertNull(q.storeLeased(ByteArray(80), handoff = true))
        val batch = q.drain(retainedOnly = true, acceptData = true)
        assertEquals(32, batch.size)
        val length = file.length()
        assertNull(q.storeLeased(ByteArray(80)))
        val staged = q.storeLeased(ByteArray(80), handoff = true)!!
        assertTrue(Inbox(file).drain().any { it.receipt == staged.receipt })
        batch.forEach { assertTrue(q.confirm(it.receipt!!)) }
        val next = q.drain(retainedOnly = true, acceptData = true)
        assertEquals(32, next.size)
        // No migration rewrite for the second page.
        assertTrue(file.length() > length)
    }

    @Test fun rawKeyBarrierResetsBackoffOnUnlock() {
        val q = Inbox(folder.newFile())
        assertTrue(q.add(frame(1), "peer"))
        repeat(10) { q.drain(retainedOnly = true, waitingForKey = true) }
        assertEquals(300000L, q.drainDelay())
        assertTrue(q.keyAvailable())
        assertEquals(40L, q.drainDelay())
        assertFalse(q.keyAvailable())
        assertEquals(1, q.drain(retainedOnly = true, acceptData = true).size)
    }

    @Test fun fragmentsDoNotCausePerMessageCompaction() {
        val file = folder.newFile()
        val q = Inbox(file)
        assertTrue(q.add(frame(2), "peer"))
        var size = file.length()
        repeat(10) {
            assertTrue(q.add(frame(1), "peer"))
            val row = q.drain(retainedOnly = true, acceptData = true).single()
            assertTrue(q.confirm(row.receipt!!))
            assertTrue(file.length() > size)
            size = file.length()
        }
        assertEquals(1, Inbox(file).drain().size)
    }

    @Test fun controlsCannotConsumeTheFinalTextSlots() {
        val q = Inbox(folder.newFile())
        repeat(1856) { assertTrue(q.add(frame(3), "control")) }
        assertFalse(q.add(frame(3), "control"))
        repeat(16) { assertTrue(q.add(frame(1), "peer")) }
        assertFalse(q.add(frame(1), "peer"))
        repeat(128) { assertTrue(q.addOpened(ByteArray(80), null, true)) }
        assertFalse(q.hasRoom())
    }

    @Test fun fragmentsLeaveSpaceForRawMessagesAndControls() {
        val q = Inbox(folder.newFile())
        repeat(1800) { assertTrue(q.add(frame(2), "sender")) }
        assertFalse(q.add(frame(2), "sender"))
        assertTrue(q.add(frame(1), "peer"))
        assertTrue(q.add(frame(3), "peer"))
        assertEquals(2, q.drain(retainedOnly = true, acceptData = true).size)
    }

    @Test fun lostCallbackDoesNotBlockAnotherPageOrDuplicateDelivery() {
        var clock = 0L
        val q = Inbox(folder.newFile()) { clock }
        repeat(34) { assertTrue(q.add(frame(1), "peer")) }
        val page = q.drain(retainedOnly = true, acceptData = true)
        page.drop(1).forEach { assertTrue(q.confirm(it.receipt!!)) }
        assertTrue(q.drain().isEmpty())
        clock = 60000000000L
        val next = q.drain(retainedOnly = true, acceptData = true)
        assertEquals(2, next.size)
        assertTrue(q.confirm(page.first().receipt!!))
        next.forEach { assertTrue(q.confirm(it.receipt!!)) }
        assertTrue(q.drain().isEmpty())
    }

    @Test fun directHandoffHasBoundedRecoveryAndLateConfirmation() {
        var clock = 0L
        val q = Inbox(folder.newFile()) { clock }
        val token = q.storeLeased(ByteArray(80))!!.receipt!!
        assertEquals(300000L, q.recoveryDelay())
        clock = 299999000000L
        assertTrue(q.confirm(token))
        assertNull(q.recoveryDelay())
        clock *= 2
        assertTrue(q.drain().isEmpty())
    }

    @Test fun continuousSmallAppendsDoNotCopyALargeLiveBacklogEvery128Rows() {
        val file = folder.newFile()
        val q = Inbox(file)
        repeat(1024) { assertTrue(q.add(frame(3), "peer")) }
        val original = file.length()
        repeat(4) {
            q.drain(retainedOnly = true, acceptData = true).forEach {
                assertTrue(q.confirm(it.receipt!!))
            }
            assertTrue(q.add(frame(3), "peer"))
        }
        assertTrue(file.length() > original)
        assertEquals(900, Inbox(file).drain().size)
    }

    @Test fun replayLostAckTwiceWithBoundedBackoff() {
        var clock = 0L
        val q = Inbox(folder.newFile()) { clock }
        assertTrue(q.add(frame(1), "peer"))
        fun read() = q.drain(retainedOnly = true, acceptData = true)
        val token = read().single().receipt!!
        assertEquals(300000L, q.recoveryDelay())
        clock = 299999000000L
        assertTrue(read().isEmpty())
        clock += 1000000L
        assertEquals(token, read().single().receipt)
        assertEquals(900000L, q.recoveryDelay())
        clock *= 3
        assertTrue(read().isEmpty())
        clock = 1200000000000L
        assertEquals(token, read().single().receipt)
        clock *= 3
        assertTrue(read().isEmpty())
        assertNull(q.recoveryDelay())
        assertTrue(q.confirm(token))
        assertTrue(q.drain(restart = true).isEmpty())
    }

    @Test fun fullRestartCommitsHandoffsBeforeMoreRawPackets() {
        val file = folder.newFile()
        val q = Inbox(file)
        repeat(1800) { assertTrue(q.add(frame(1), "peer")) }
        repeat(200) { assertTrue(q.addOpened(ByteArray(80), null, true)) }
        val raw = q.drain(retainedOnly = true, acceptData = true)
        val staged = raw.map { q.storeLeased(ByteArray(80), handoff = true)!!.receipt }
        var clock = 0L
        val recovered = Inbox(file) { clock }
        val batch = recovered.drain(retainedOnly = true, acceptData = true)
        assertEquals(staged, batch.map { it.receipt })
        batch.drop(1).forEach { assertTrue(recovered.confirm(it.receipt!!)) }
        clock = 61000000000L
        val older = recovered.drain(retainedOnly = true, acceptData = true)
        assertEquals(32, older.size)
        assertTrue(older.all { it.opened() && it.receipt !in staged })
        assertEquals(239000L, recovered.recoveryDelay())
        older.forEach { assertTrue(recovered.confirm(it.receipt!!)) }
        assertEquals(40L, recovered.drainDelay())
        assertEquals(raw.map { it.receipt },
            recovered.drain(retainedOnly = true, acceptData = true).map { it.receipt })
        assertNotNull(recovered.storeLeased(ByteArray(80), handoff = true))
        assertTrue(recovered.confirm(batch.first().receipt!!))
    }

    @Test fun missingKeySchedulesAnotherOrderedRead() {
        val q = Inbox(folder.newFile())
        assertTrue(q.add(frame(1), "peer"))
        assertTrue(q.addOpened(ByteArray(80), null, true))
        repeat(12) {
            assertTrue(q.drain(retainedOnly = true, waitingForKey = true).isEmpty())
            assertTrue(q.drainDelay()!! in 1500L..300000L)
        }
        assertEquals(300000L, q.drainDelay())
        val batch = q.drain(retainedOnly = true, acceptData = true)
        assertEquals(listOf(false, true), batch.map { it.opened() })
        assertNull(q.drainDelay())
    }

    @Test fun repeatedRewriteFailuresBackOffUntilStorageReturns() {
        val file = folder.newFile()
        val q = Inbox(file)
        // Exercise migration of the pre-161, unmarked on-disk format.
        java.io.DataOutputStream(file.outputStream()).use {
            val packet = frame(3)
            it.writeUTF("peer")
            it.writeInt(packet.size)
            it.write(packet)
        }
        val blocks = listOf(".tmp", ".compact").map { java.io.File(file.path + it) }
        blocks.forEach { assertTrue(it.mkdir()) }
        for (delay in listOf(1500L, 3000L, 6000L)) {
            assertTrue(q.drain(retainedOnly = true, acceptData = true).isEmpty())
            assertEquals(delay, q.drainDelay())
        }
        blocks.forEach { assertTrue(it.delete()) }
        assertEquals("peer", q.drain(retainedOnly = true, acceptData = true).single().from)
        assertNull(q.drainDelay())
    }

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
