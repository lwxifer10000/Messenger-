package io.github.nahida4479.ripplo.data

import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Test

class BackupRotationTest {
    @Test fun transientProviderErrorsHaveTwoRetries() {
        for (i in 0..3) {
            assertEquals(i < 2, BackupRotation.retryWrite(java.io.IOException(), i))
            assertFalse(BackupRotation.retryWrite(SecurityException(), i))
        }
    }

    @Test fun failedProviderOrInterruptedCommitNeverRetiresLastGoodBackup() {
        val bytes = ByteArray(140000) { it.toByte() }
        val sum = MessageDigest.getInstance("SHA-256").digest(bytes)
        for (stage in listOf("rename", "open", "truncated", "commit", "same", "ok")) {
            val events = mutableListOf<String>()
            fun rotate() = BackupRotation.publish("old", {
                check(stage != "rename")
                if (stage == "same") "old" else "new"
            }, {
                check(stage != "open")
                events.add("read")
                (if (stage == "truncated") bytes.copyOf(65536) else bytes).inputStream()
            }, sum, { events.add("record:$it"); stage != "commit" }, { events.add("retire:$it") })
            if (stage == "ok") {
                assertEquals("new", rotate())
                assertEquals(listOf("read", "record:new", "retire:old"), events)
            } else {
                assertThrows(IllegalStateException::class.java) { rotate() }
                assertFalse(events.contains("retire:old"))
                if (stage != "commit") assertFalse(events.contains("record:new"))
            }
        }
    }
}
