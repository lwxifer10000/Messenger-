package io.github.nahida4479.ripplo.data

import java.io.InputStream
import java.security.MessageDigest

/** Runs on the single backup executor. Retire only the previous document
 * created by this installation, after re-reading and recording the new one.
 * A provider can return a different URI from renameDocument. */
internal object BackupRotation {
    fun retryWrite(error: Exception, failures: Int): Boolean =
        failures in 0..1 && (error is java.io.IOException || error.message == "incomplete_backup" ||
            error.message == "folder_unavailable") && error !is SecurityException

    fun <T> publish(
        previous: T?, publish: () -> T, open: (T) -> InputStream,
        expected: ByteArray, record: (T) -> Boolean, retire: (T) -> Unit
    ): T {
        val next = publish()
        check(previous != next) { "folder_unavailable" }
        val digest = MessageDigest.getInstance("SHA-256")
        open(next).use { input ->
            val bytes = ByteArray(65536)
            while (true) {
                val n = input.read(bytes)
                if (n < 0) break
                check(n > 0) { "folder_unavailable" }
                digest.update(bytes, 0, n)
            }
        }
        check(MessageDigest.isEqual(digest.digest(), expected)) { "incomplete_backup" }
        check(record(next)) { "backup_metadata" }
        if (previous != null) retire(previous)
        return next
    }
}
