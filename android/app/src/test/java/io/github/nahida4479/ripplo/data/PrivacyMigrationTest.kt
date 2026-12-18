package io.github.nahida4479.ripplo.data

import org.junit.Assert.*
import org.junit.Test
import kotlin.io.path.createTempDirectory

class PrivacyMigrationTest {
    @Test fun cleanupRetriesFailuresAndSkipsSuccessfulLaunches() {
        val dir = createTempDirectory().toFile()
        try {
            var runs = 0
            LegacyCleanup.once(dir) { runs++; false }
            LegacyCleanup.once(dir) { runs++; true }
            repeat(5) { LegacyCleanup.once(dir) { error("already clean") } }
            assertEquals(2, runs)
        } finally { dir.deleteRecursively() }
    }

    @Test fun cleanupKeepsOtherDataAndCanBeRepeated() {
        val dir = createTempDirectory().toFile()
        try {
            val cache = dir.resolve("cache").also { it.mkdir() }
            val dead = listOf("mms.db","mms.db-wal","mms.db-shm","mms.db-journal").map { dir.resolve(it) } +
                cache.resolve("mms-0c8b7c8e-1df4-4c36-8cb0-c06ef722931c.pdu")
            val keep = listOf(dir.resolve("ripplo.db"),dir.resolve("mms.db.bak"),cache.resolve("mms-other.pdu"),
                cache.resolve("mms.db"),dir.resolve(dead.last().name))
            for (file in dead + keep) file.writeText("check")
            repeat(2) { LegacyCleanup.files(dir,cache) }
            assertTrue(dead.none { it.exists() })
            assertTrue(keep.all { it.readText() == "check" })
        } finally { dir.deleteRecursively() }
    }

    @Test fun protectedMetadataIsBoundToRowAndGroup() {
        val key = ByteArray(32) { it.toByte() }
        val index = PrivateIndex(key)
        val store = "messages"
        val label = "chat/María-Ștefan/42"
        val id = index.key(store, label)
        assertEquals(id, PrivateIndex(key).key(store, label))
        assertNotEquals(id, index.index(store, label))
        assertNotEquals(id, index.key("contacts", label))
        assertNotEquals(id, PrivateIndex(ByteArray(32)).key(store, label))
        for (idx in listOf(null, "", label)) {
            val group = index.index(store, idx)
            val bytes = index.seal(store, id, group, label, idx)
            assertFalse(String(bytes).contains(label))
            assertFalse(bytes.contentEquals(index.seal(store, id, group, label, idx)))
            assertEquals(label to idx, PrivateIndex(key).open(store, id, group, bytes))
            assertTrue(runCatching { index.open(store, "other", group, bytes) }.isFailure)
            assertTrue(runCatching { index.open(store, id, "other", bytes) }.isFailure)
            assertTrue(runCatching { index.open("contacts", id, group, bytes) }.isFailure)
            bytes[16] = (bytes[16].toInt() xor 1).toByte()
            assertTrue(runCatching { index.open(store, id, group, bytes) }.isFailure)
        }
    }
}
