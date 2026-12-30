package io.github.nahida4479.ripplo.update

import io.github.nahida4479.ripplo.data.TemporaryCache
import java.io.EOFException
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ReleaseDownloadTest {
    @get:Rule val folder = TemporaryFolder()
    private val body = "abcdef"
    private val sha = MessageDigest.getInstance("SHA-256").digest(body.toByteArray())
        .joinToString("") { "%02x".format(it) }

    private class Reply(val status: Int, val text: String = "", val range: String? = null,
                        val size: Long = text.length.toLong()) :
        HttpURLConnection(URI("https://example.invalid/").toURL()) {
        var closed = false
        override fun connect() {}
        override fun disconnect() { closed = true }
        override fun usingProxy() = false
        override fun getResponseCode() = status
        override fun getContentLengthLong() = size
        override fun getHeaderField(name: String?) = if (name == "Content-Range") range else null
        override fun getInputStream() = text.byteInputStream()
    }

    @Test fun interruptedBodyResumesAndCompletedDeferredFileIsRecheckedLocally() {
        val file = ReleaseDownload.target(folder.root, sha)
        val first = Reply(200, "abc", size = 6)
        assertThrows(EOFException::class.java) {
            ReleaseDownload.fetch(file, sha, 6, { first }) {}
        }
        assertTrue(first.closed)
        assertEquals("abc", file.readText())
        val progress = mutableListOf<Double>()
        ReleaseDownload.fetch(file, sha, 6, {
            assertEquals(3L, it)
            Reply(206, "def", "bytes 3-5/6")
        }) { progress.add(it) }
        assertEquals(body, file.readText())
        assertEquals(listOf(0.99), progress)
        ReleaseDownload.fetch(file, sha, 6, { error("unexpected network") }) {}
    }

    @Test fun invalidRangesAndBadPrefixesRestartOnlyOnce() {
        val file = ReleaseDownload.target(folder.root, sha)
        for (bad in listOf(Reply(416), Reply(206, "def", "bytes 0-2/6"),
            Reply(206, "def", "bytes 3-4/6"), Reply(206, "def", "bytes 3-6/7"),
            Reply(206, "def", "bytes 3-5/6", 2), Reply(206, "def", "bytes 3-5/6"))) {
            file.writeText("bad")
            val offsets = mutableListOf<Long>()
            ReleaseDownload.fetch(file, sha, 6, {
                offsets.add(it)
                if (it == 0L) Reply(200, body) else bad
            }) {}
            assertTrue(bad.closed)
            assertEquals(listOf(3L, 0L), offsets)
            assertEquals(body, file.readText())
        }
    }

    @Test fun fullResponseReplacesPrefixAndRejectsBadDigestOrOversizedStream() {
        val file = ReleaseDownload.target(folder.root, sha)
        file.writeText("abc")
        ReleaseDownload.fetch(file, sha, 6, { Reply(200, body) }) {}
        assertEquals(body, file.readText())
        file.delete()
        for (bad in listOf(Reply(200, "abcdefg", size = -1), Reply(200, "abcdeg"),
            Reply(206, body, "bytes 0-5/6"))) {
            assertThrows(IOException::class.java) { ReleaseDownload.fetch(file, sha, 6, { bad }) {} }
            assertFalse(file.exists())
            assertTrue(bad.closed)
        }
    }

    @Test fun pruneOnlyInactiveExpiredOrSupersededDownloads() {
        val root = folder.root
        val now = 100000000L
        val other = ReleaseDownload.target(root, "b".repeat(64)).apply { writeText("old") }
        val file = ReleaseDownload.target(root, sha).apply { writeText("abc") }
        assertFalse(other.exists())
        assertTrue(file.setLastModified(now - 1000))
        TemporaryCache.prune(root, AtomicBoolean(), now)
        assertTrue(file.exists())
        assertTrue(file.setLastModified(1000L))
        TemporaryCache.prune(root, AtomicBoolean(true), now)
        assertTrue(file.exists())
        TemporaryCache.prune(root, AtomicBoolean(), now)
        assertFalse(file.exists())
    }
}
