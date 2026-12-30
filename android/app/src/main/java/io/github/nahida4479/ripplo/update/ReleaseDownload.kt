package io.github.nahida4479.ripplo.update

import java.io.EOFException
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.nio.file.Files
import java.nio.file.LinkOption
import java.security.MessageDigest

/** Called under UpdateEngine.busy. Never trust a cached prefix or a completed deferred APK. */
internal object ReleaseDownload {
    private const val DAY = 86_400_000L
    val cacheName = Regex("""update-[0-9a-f]{64}\.apk""")
    private val range = Regex("""bytes ([0-9]+)-([0-9]+)/([0-9]+)""")

    fun target(cache: File, sha: String, now: Long = System.currentTimeMillis()): File {
        val name = "update-$sha.apk"
        require(cacheName.matches(name))
        for (old in cache.listFiles() ?: throw IOException("cache unavailable")) {
            if (!cacheName.matches(old.name) && old.name != "update.apk") continue
            if (!Files.isRegularFile(old.toPath(), LinkOption.NOFOLLOW_LINKS)) {
                if (old.name == name) throw IOException("invalid cache entry")
                continue
            }
            if (old.name != name || old.lastModified() !in (now - DAY)..now) {
                Files.deleteIfExists(old.toPath())
            }
        }
        return File(cache, name)
    }

    private fun matches(file: File, sha: String): Boolean {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buf = ByteArray(65536)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) } == sha
    }

    private fun partialTotal(c: HttpURLConnection, offset: Long, limit: Long): Long? {
        val match = range.matchEntire(c.getHeaderField("Content-Range") ?: return null) ?: return null
        val start = match.groupValues[1].toLongOrNull() ?: return null
        val end = match.groupValues[2].toLongOrNull() ?: return null
        val total = match.groupValues[3].toLongOrNull() ?: return null
        if (offset <= 0 || start != offset || total <= offset || total > limit || end != total - 1) return null
        if (c.contentLengthLong >= 0 && c.contentLengthLong != total - offset) return null
        return total
    }

    fun fetch(file: File, sha: String, limit: Long, open: (Long) -> HttpURLConnection,
              progress: (Double) -> Unit) {
        if (file.length() > limit) Files.delete(file.toPath())
        if (file.length() > 0 && matches(file, sha)) return
        // At most one clean restart, only if a cached prefix was in play.
        while (true) {
            val offset = file.length()
            val c = open(offset)
            var partial = false
            try {
                val status = c.responseCode
                partial = status == 206
                val total = when (status) {
                    206 -> partialTotal(c, offset, limit)
                    200 -> c.contentLengthLong.takeIf { c.getHeaderField("Content-Range") == null }
                    416 -> null
                    else -> throw IOException("download failed")
                }
                if (total == null || total > limit || c.contentEncoding?.equals("identity", true) == false) {
                    Files.deleteIfExists(file.toPath())
                    if (offset > 0) continue
                    throw IOException("invalid download response")
                }
                // A server ignoring Range returns a full 200 and replaces the prefix.
                var got = if (partial) offset else 0L
                var lastPct = -1
                c.inputStream.use { input ->
                    FileOutputStream(file, partial).use { output ->
                        val buf = ByteArray(65536)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            got += n
                            if (got > limit || (total >= 0 && got > total)) {
                                throw InvalidLength()
                            }
                            output.write(buf, 0, n)
                            if (total > 0) {
                                val pct = (got * 100 / total).toInt().coerceAtMost(99)
                                if (pct != lastPct) progress(pct / 100.0)
                                lastPct = pct
                            }
                        }
                    }
                }
                // A transient disconnect preserves only what reached disk.
                if (got == 0L || (total >= 0 && got < total)) throw EOFException("incomplete download")
                if (file.length() == got && matches(file, sha)) return
                Files.deleteIfExists(file.toPath())
                if (!partial) throw IOException("hash mismatch")
            } catch (e: InvalidLength) {
                Files.deleteIfExists(file.toPath())
                if (!partial) throw e
            } finally {
                c.disconnect()
            }
        }
    }

    private class InvalidLength : IOException("invalid download size")
}
