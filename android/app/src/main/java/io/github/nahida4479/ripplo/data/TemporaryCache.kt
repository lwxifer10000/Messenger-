package io.github.nahida4479.ripplo.data

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.concurrent.atomic.AtomicBoolean

/** Only disposable staging copies. Never walk into attachments or backup destinations. */
internal object TemporaryCache {
    private val backup = Regex("""bk-[0-9]+\.enc""")
    private val share = Regex("""s-?[0-9]+""")
    private const val DAY = 86_400_000L

    fun prune(cache: File, updateBusy: AtomicBoolean, now: Long = System.currentTimeMillis()) {
        // Both manual and background updates hold this guard until the installer has a copy.
        val apk = File(cache, "update.apk")
        if (apk.exists() && updateBusy.compareAndSet(false, true)) {
            try {
                remove(apk)
            } finally {
                updateBusy.set(false)
            }
        }
        // A share may arrive while the activity is starting.
        for ((dir, pattern) in listOf(cache to backup, File(cache, "share") to share)) {
            if (!Files.isDirectory(dir.toPath(), LinkOption.NOFOLLOW_LINKS)) continue
            for (file in dir.listFiles() ?: continue) {
                if (pattern.matches(file.name) && file.lastModified() in 1..(now - DAY)) {
                    remove(file)
                }
            }
        }
    }

    private fun remove(file: File) {
        if (Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS)) file.delete()
    }
}
