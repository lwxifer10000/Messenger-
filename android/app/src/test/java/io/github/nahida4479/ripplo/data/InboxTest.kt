package io.github.nahida4479.ripplo.data

import java.io.DataOutputStream
import java.io.File
import java.io.FileOutputStream
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class InboxTest {
    @get:Rule val folder = TemporaryFolder()
    private val file by lazy { File(folder.root, "mesh_inbox.bin") }
    private val inbox by lazy { Inbox(file) }
    private fun bytes(n: Int) = ByteArray(80) { n.toByte() }
    private fun text(n: Int) = assertTrue(inbox.addOpened(bytes(n), null, retain = true))

    @Test fun lockedReceiverStoresBeforeCallbackAndRecoversAfterProcessDeath() {
        val batch = (0 until 40).map { inbox.storeLeased(bytes(it))!! }
        assertTrue(inbox.drain().isEmpty())
        for (item in batch.take(20)) assertTrue(inbox.confirm(item.receipt!!))
        val recovered = Inbox(file)
        val pending = recovered.drain()
        assertEquals(batch.drop(20).map { it.receipt },pending.map { it.receipt })
        pending.forEachIndexed { index,item ->
            assertArrayEquals(bytes(index+20),item.packet)
            assertTrue(recovered.confirm(item.receipt!!))
        }
        assertTrue(Inbox(file).drain().isEmpty())
    }

    @Test fun pausedDeliveryReturnsOriginalRecordWithoutDuplicate() {
        assertNull(inbox.storeLeased(ByteArray(0)))
        val event = inbox.storeLeased(bytes(7))!!
        assertTrue(inbox.requeue(event))
        val row = inbox.drain().single()
        assertEquals(event.receipt,row.receipt)
        assertTrue(inbox.confirm(row.receipt!!))
        assertFalse(inbox.confirm(row.receipt!!))
        assertTrue(Inbox(file).drain().isEmpty())
    }

    @Test fun parallelBackgroundSubmissionsAreConfirmedWithoutDraining() {
        val executor = java.util.concurrent.Executors.newFixedThreadPool(4)
        try {
            val tasks = (0 until 160).map { n ->
                executor.submit<String> {
                    val item = inbox.storeLeased(bytes(n))!!
                    assertTrue(inbox.confirm(item.receipt!!))
                    item.receipt
                }
            }
            assertEquals(160,tasks.map { it.get() }.toSet().size)
            assertTrue(Inbox(file).drain().isEmpty())
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun killedAfterDrainBeforeHistoryCommit() {
        text(1)
        val item = inbox.drain().single()
        assertTrue(inbox.drain().isEmpty())
        val restarted = Inbox(file)
        val retry = restarted.drain().single()
        assertEquals(item.receipt, retry.receipt)
        assertArrayEquals(bytes(1), retry.packet)
        assertTrue(restarted.confirm(retry.receipt!!))
        assertTrue(Inbox(file).drain().isEmpty())
    }

    @Test fun interruptedBatchReplaysOnlyUnconfirmedRecordsInOrder() {
        repeat(5) { text(it) }
        val items = inbox.drain()
        assertFalse(inbox.confirm("unknown"))
        for (i in listOf(3, 0, 2)) {
            assertTrue(inbox.confirm(items[i].receipt!!))
            assertFalse(inbox.confirm(items[i].receipt!!))
        }
        text(5)
        val restart = Inbox(file)
        val retry = restart.drain()
        assertEquals(listOf(1, 4, 5), retry.map { it.packet[0].toInt() })
        retry.forEach { assertTrue(restart.confirm(it.receipt!!)) }
        assertTrue(Inbox(file).drain().isEmpty())
    }

    @Test fun legacyPacketsAndCallsStillDrainOnceAndKeepTextOffsetsValid() {
        inbox.add(bytes(0), "peer")
        text(1)
        inbox.addOpened(bytes(2), null)
        inbox.addOpened(bytes(3), "call")
        val rows = inbox.drain()
        assertEquals(4, rows.size)
        assertEquals("peer", rows.first().from)
        assertTrue(rows[2].opened())
        assertNull(rows[2].receipt)
        inbox.addOpened(bytes(4), "call")
        text(5)
        inbox.removeCall("call")
        assertTrue(inbox.confirm(rows[1].receipt!!))
        assertArrayEquals(bytes(5), Inbox(file).drain().single().packet)
    }

    @Test fun pauseAndRetryReleaseTheLeaseWithoutAppendingDuplicates() {
        text(1)
        val size = file.length()
        repeat(12) {
            val item = inbox.drain().single()
            assertTrue(inbox.requeue(item))
            assertEquals(size, file.length())
        }
        val item = inbox.drain().single()
        assertEquals(item.receipt, inbox.drain(restart = true).single().receipt)
        assertTrue(inbox.confirm(item.receipt!!))
    }

    @Test fun incompleteTailIsRepairedBeforeNewAppend() {
        text(1)
        DataOutputStream(FileOutputStream(file, true)).use {
            it.writeUTF("peer")
            it.writeInt(128)
            it.writeByte(7)
        }
        val restarted = Inbox(file)
        assertTrue(restarted.addOpened(bytes(2), null, retain = true))
        assertEquals(listOf(1, 2), Inbox(file).drain().map { it.packet[0].toInt() })
    }

    @Test fun failedReplacementDoesNotConsumePackets() {
        inbox.add(bytes(0), "peer")
        text(1)
        val blocker = File(file.path + ".tmp")
        blocker.mkdir()
        File(blocker, "keep").createNewFile()
        assertTrue(inbox.drain().isEmpty())
        blocker.deleteRecursively()
        assertEquals(2, inbox.drain().size)
    }

    @Test fun fullInboxKeepsOnlyUnconfirmedRecordsAfterRestart() {
        repeat(Inbox.MAX) { text(it) }
        assertFalse(inbox.hasRoom())
        assertFalse(inbox.addOpened(bytes(7), null, retain = true))
        val batch = inbox.drain()
        assertEquals(Inbox.MAX, batch.size)
        assertFalse(inbox.hasRoom())
        val remaining = batch.filterIndexed { index, item ->
            if (index % 2 == 0) assertTrue(inbox.confirm(item.receipt!!))
            index % 2 != 0
        }
        assertTrue(inbox.hasRoom())
        text(7)
        val recovered = Inbox(file).drain()
        assertEquals(remaining.size + 1, recovered.size)
        assertEquals(remaining.map { it.receipt }, recovered.dropLast(1).map { it.receipt })
        assertArrayEquals(bytes(7), recovered.last().packet)
    }

    @Test fun boundedStorageCompactsWhileOlderRecordsAreInFlight() {
        repeat(140) { text(it) }
        val before = file.length()
        val rows = inbox.drain()
        rows.drop(1).forEach { assertTrue(inbox.confirm(it.receipt!!)) }
        text(7)
        assertTrue(file.length() < before)
        assertTrue(inbox.confirm(rows[0].receipt!!))
        assertArrayEquals(bytes(7), Inbox(file).drain().single().packet)
    }
}
