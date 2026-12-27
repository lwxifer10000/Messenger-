package io.github.nahida4479.ripplo.data

import java.io.File
import java.nio.file.Files
import java.util.concurrent.atomic.AtomicBoolean
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class TemporaryCacheTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun onlyStaleOwnedCopiesArePruned() {
        val root = folder.newFolder()
        fun old(path: String) = File(root, path).apply {
            parentFile!!.mkdirs()
            writeText("copy")
            assertTrue(setLastModified(100000L))
        }
        val stale = listOf(old("share/s1234"), old("bk-876.enc"), old("update.apk"))
        val keep = listOf(old("share/myfile"), old("backup.enc"), old("att/s1234"),
            old("bk-other.enc"), old("share/s789").apply { setLastModified(100000000L) })
        val link = Files.createSymbolicLink(File(root, "bk-999.enc").toPath(), keep.first().toPath())
        val busy = AtomicBoolean()
        TemporaryCache.prune(root, busy, 100000001L)
        assertTrue(stale.none { it.exists() })
        assertTrue(keep.all { it.exists() })
        assertTrue(Files.isSymbolicLink(link))
        assertFalse(busy.get())
    }

    @Test fun activeUpdateAndLinkedDirectoryAreUntouched() {
        val root = folder.newFolder()
        val apk = File(root, "update.apk").apply { writeText("active") }
        val outside = folder.newFolder()
        val original = File(outside, "s123").apply { writeText("original"); setLastModified(100000L) }
        Files.createSymbolicLink(File(root, "share").toPath(), outside.toPath())
        val busy = AtomicBoolean(true)
        TemporaryCache.prune(root, busy)
        assertTrue(busy.get())
        assertTrue(apk.exists())
        assertTrue(original.exists())
    }
}
