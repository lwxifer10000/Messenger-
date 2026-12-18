package io.github.nahida4479.ripplo.data

import android.app.NotificationManager
import android.content.Context
import java.io.File
import java.security.KeyStore

// Only fixed names in Messenger's own private directories. No telephony provider access.
internal object LegacyCleanup {
    private val transfer = Regex("""mms-[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.pdu""", RegexOption.IGNORE_CASE)

    internal fun files(privateDir: File, cache: File): Boolean {
        var complete = true
        for (suffix in listOf("", "-wal", "-shm", "-journal")) {
            val file = File(privateDir, "mms.db$suffix")
            if (file.isFile && !file.delete()) complete = false
        }
        val entries = cache.listFiles() ?: return false
        for (file in entries) {
            if (transfer.matches(file.name) && file.isFile && !file.delete()) complete = false
        }
        return complete
    }

    // The marker is installation-local, never restored with the profile. A
    // failed step or a killed process keeps the operation eligible for retry.
    @Synchronized
    internal fun once(dir: File, clean: () -> Boolean) {
        val marker = File(dir, ".retired-inbox-v1")
        if (!marker.isFile && clean()) marker.createNewFile()
    }

    fun retire(ctx: Context) {
        try {
            once(ctx.noBackupFilesDir) {
                var complete = runCatching { files(ctx.noBackupFilesDir, ctx.cacheDir) }.getOrDefault(false)
                for (name in listOf("sms-contacts", "sms-folders", "sms-recent", "sms-results", "sms-warnings", "sms-drafts")) {
                    if (!runCatching { ctx.deleteSharedPreferences(name) }.getOrDefault(false)) complete = false
                }
                runCatching {
                    val keys = KeyStore.getInstance("AndroidKeyStore")
                    keys.load(null)
                    if (keys.containsAlias("sms_draft_key")) keys.deleteEntry("sms_draft_key")
                }.onFailure { complete = false }
                runCatching {
                    val manager = checkNotNull(ctx.getSystemService(NotificationManager::class.java))
                    for (channel in manager.notificationChannels) {
                        if (channel.id == "messenger.sms" || channel.id.startsWith("messenger.sms.")) {
                            manager.deleteNotificationChannel(channel.id)
                        }
                    }
                }.onFailure { complete = false }
                complete
            }
        } catch (_: Exception) {
            // Private storage may still be locked during package replacement.
        }
    }
}
