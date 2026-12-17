package io.github.nahida4479.ripplo.data

import android.app.NotificationManager
import android.content.Context
import java.io.File
import java.security.KeyStore

// Only fixed names in Messenger's own private directories. No telephony provider access.
internal object LegacyCleanup {
    private val transfer = Regex("""mms-[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.pdu""", RegexOption.IGNORE_CASE)

    internal fun files(privateDir: File, cache: File) {
        for (suffix in listOf("", "-wal", "-shm", "-journal")) {
            val file = File(privateDir, "mms.db$suffix")
            if (file.isFile) file.delete()
        }
        cache.listFiles()?.forEach {
            if (transfer.matches(it.name) && it.isFile) it.delete()
        }
    }

    @Synchronized
    fun retire(ctx: Context) {
        runCatching { files(ctx.noBackupFilesDir, ctx.cacheDir) }
        for (name in listOf("sms-contacts", "sms-folders", "sms-recent", "sms-results", "sms-warnings", "sms-drafts")) {
            runCatching { ctx.deleteSharedPreferences(name) }
        }
        runCatching {
            val keys = KeyStore.getInstance("AndroidKeyStore")
            keys.load(null)
            if (keys.containsAlias("sms_draft_key")) keys.deleteEntry("sms_draft_key")
        }
        runCatching {
            val manager = ctx.getSystemService(NotificationManager::class.java) ?: return@runCatching
            for (channel in manager.notificationChannels) {
                if (channel.id == "messenger.sms" || channel.id.startsWith("messenger.sms.")) {
                    manager.deleteNotificationChannel(channel.id)
                }
            }
        }
    }
}
