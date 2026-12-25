package io.github.nahida4479.ripplo.platform

import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.*
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.graphics.drawable.IconCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.github.nahida4479.ripplo.R
import io.github.nahida4479.ripplo.mesh.Shared
import java.lang.ref.WeakReference

/** The system sees only the keyed notification tag. Chat IDs stay in this process. */
internal object ChatBubbles {
    private const val PREFIX = "messenger.chat."
    private val main = Handler(Looper.getMainLooper())
    private val peers = LinkedHashMap<String, String>()
    private val portraits = mutableMapOf<String, String>()
    private var channel: MethodChannel? = null
    var visible = WeakReference<BubbleActivity>(null)

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("chat_bubbles", Context.MODE_PRIVATE)
    fun enabled(ctx: Context) = prefs(ctx).getBoolean("enabled", false)

    fun attach(ctx: Context, messenger: BinaryMessenger): MethodChannel {
        val link = MethodChannel(messenger, "messenger/bubbles")
        channel = link
        link.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "enabled" -> result.success(enabled(ctx))
                    "enable" -> {
                        val on = call.arguments == true
                        prefs(ctx).edit().putBoolean("enabled", on).apply()
                        if (!on) clear(ctx)
                        result.success(on)
                    }
                    "settings" -> {
                        val intent = Intent(Settings.ACTION_APP_NOTIFICATION_BUBBLE_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        try { ctx.startActivity(intent) }
                        catch (_: android.content.ActivityNotFoundException) {
                            ctx.startActivity(intent.setAction(Settings.ACTION_APP_NOTIFICATION_SETTINGS))
                        }
                        result.success(null)
                    }
                    "refresh" -> {
                        visible.get()?.refresh()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: RuntimeException) { result.error("unavailable", null, null) }
        }
        return link
    }

    fun detach(link: MethodChannel?) {
        link?.setMethodCallHandler(null)
        if (link === channel) {
            channel = null
            visible.get()?.refresh()
        }
    }

    fun conceal() {
        main.post { visible.get()?.finish() }
    }

    @Synchronized fun forget(ctx: Context, tag: String) {
        if (!tag.startsWith(PREFIX)) return
        peers.remove(tag)
        portraits.remove(tag)
        main.post { visible.get()?.takeIf { it.intent.identifier == tag }?.finish() }
        try {
            val manager = ctx.getSystemService(ShortcutManager::class.java) ?: return
            manager.removeDynamicShortcuts(listOf(tag))
            manager.removeLongLivedShortcuts(listOf(tag))
        } catch (_: RuntimeException) {
            Diag.w("Could not remove conversation shortcut")
        }
    }

    @Synchronized fun clear(ctx: Context) {
        peers.clear()
        portraits.clear()
        conceal()
        // Keep unread alerts in the notification shade when the user opts out.
        try {
            val notices = ctx.getSystemService(NotificationManager::class.java)
            for (item in notices?.activeNotifications.orEmpty()) {
                if (item.tag?.startsWith(PREFIX) != true || item.notification.bubbleMetadata == null) continue
                try {
                    val plain = Notification.Builder.recoverBuilder(ctx, item.notification)
                        .setBubbleMetadata(null).setShortcutId(null).setOnlyAlertOnce(true).build()
                    notices?.notify(item.tag, item.id, plain)
                } catch (_: RuntimeException) { Diag.w("Bubble conversion unavailable") }
            }
        } catch (_: RuntimeException) { Diag.w("Bubble notification cleanup unavailable") }
        try {
            val manager = ctx.getSystemService(ShortcutManager::class.java) ?: return
            val ids = manager.getShortcuts(ShortcutManager.FLAG_MATCH_DYNAMIC or ShortcutManager.FLAG_MATCH_CACHED)
                .map { it.id }.filter { it.startsWith(PREFIX) }
            if (ids.isNotEmpty()) {
                manager.removeDynamicShortcuts(ids)
                manager.removeLongLivedShortcuts(ids)
            }
        } catch (_: RuntimeException) { Diag.w("Bubble shortcut cleanup unavailable") }
    }

    // Android can render the shortcut instead of the bubble metadata.
    // Revoke cached portraits as soon as the preview policy is restricted.
    @Synchronized fun hidePreviews(ctx: Context) {
        conceal()
        try {
            val manager = ctx.getSystemService(ShortcutManager::class.java) ?: return
            val ids = manager.getShortcuts(ShortcutManager.FLAG_MATCH_DYNAMIC or ShortcutManager.FLAG_MATCH_CACHED)
                .map { it.id }.filter { it.startsWith(PREFIX) }
            if (ids.isNotEmpty()) {
                manager.removeDynamicShortcuts(ids)
                manager.removeLongLivedShortcuts(ids)
            }
        } catch (_: RuntimeException) {
            Diag.w("Bubble portrait cleanup unavailable")
        } finally {
            peers.clear()
            portraits.clear()
        }
    }

    fun portrait(encoded: String?): android.graphics.Bitmap? {
        if (encoded.isNullOrEmpty() || encoded.length > 24576) return null
        return try {
            val bytes = android.util.Base64.decode(encoded, android.util.Base64.DEFAULT)
            val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            if (bounds.outWidth !in 1..512 || bounds.outHeight !in 1..512) return null
            android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        } catch (_: IllegalArgumentException) { null }
    }

    @Synchronized fun bind(ctx: Context, tag: String, chat: String, title: String?, body: String?,
                           builder: NotificationCompat.Builder, avatar: String?): Boolean {
        if (!enabled(ctx) || chat.isBlank() || !tag.startsWith(PREFIX)) return false
        return try {
            val shortcuts = ctx.getSystemService(ShortcutManager::class.java) ?: return false
            val label = ctx.getString(R.string.app_name)
            val bitmap = portrait(avatar)
            val icon = bitmap?.let { IconCompat.createWithAdaptiveBitmap(it) }
                ?: IconCompat.createWithResource(ctx, R.drawable.ic_notification_large)
            val encoded = avatar?.takeIf { bitmap != null }
            if (peers[tag] != chat || portraits[tag] != encoded) {
                val shortcutIcon = bitmap?.let { Icon.createWithAdaptiveBitmap(it) }
                    ?: Icon.createWithResource(ctx, R.drawable.ic_notification_large)
                val shortcut = ShortcutInfo.Builder(ctx, tag)
                    .setShortLabel(label).setLongLived(true)
                    .setPerson(android.app.Person.Builder().setName(label).setKey(tag).setIcon(shortcutIcon).build())
                    .setIcon(shortcutIcon)
                    .setIntent((ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: return false).setIdentifier(tag))
                    .build()
                shortcuts.pushDynamicShortcut(shortcut)
                remember(tag, chat)
                if (encoded == null) portraits.remove(tag) else portraits[tag] = encoded
            }
            // Android requires a mutable bubble PI. Its component and identity are
            // explicit. BubbleActivity ignores extras supplied by the caller.
            val intent = Intent(ctx, BubbleActivity::class.java).setAction(Intent.ACTION_VIEW).setIdentifier(tag)
            val pending = PendingIntent.getActivity(ctx, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
            val metadata = NotificationCompat.BubbleMetadata.Builder(pending, icon)
                .setDesiredHeight(420).setAutoExpandBubble(false).setSuppressNotification(false).build()
            val sender = Person.Builder().setName(title?.takeIf { it.isNotBlank() } ?: label).setKey(tag).setIcon(icon).build()
            val style = NotificationCompat.MessagingStyle(Person.Builder().setName(label).build())
                .addMessage(body.orEmpty(), System.currentTimeMillis(), sender)
            // Some Android launchers display the notification large icon instead.
            if (bitmap != null) builder.setLargeIcon(bitmap)
            builder.setStyle(style).setShortcutId(tag).setBubbleMetadata(metadata)
            true
        } catch (_: RuntimeException) {
            Diag.w("Conversation bubble unavailable")
            false
        }
    }

    fun closed() { channel?.invokeMethod("close", null) }

    fun posted(tag: String) {
        main.post { visible.get()?.takeIf { it.intent.identifier == tag }?.refresh() }
    }

    @Synchronized private fun remember(tag: String, chat: String) {
        if (peers.size >= 24 && tag !in peers) {
            val expired = peers.keys.first()
            peers.remove(expired)
            portraits.remove(expired)
        }
        peers[tag] = chat
    }

    // Only a read may recover a lost in-memory mapping. Replies still require
    // the live Dart watch and a fresh permission check on the same chat.
    private fun restore(tag: String, link: MethodChannel, done: (Any?) -> Unit) {
        val owner = visible.get() ?: return done(null)
        val ctx = owner.applicationContext
        link.invokeMethod("candidates", null, object : MethodChannel.Result {
            override fun success(result: Any?) {
                val ids = result as? List<*> ?: return done(null)
                if (ids.isEmpty()) return done(null)
                Thread({
                    val peer = try {
                        val db = Shared.db(ctx)
                        ids.filterIsInstance<String>().firstOrNull { db.alertTag(it) == tag }
                    } catch (_: Exception) {
                        Diag.w("Bubble conversation lookup unavailable")
                        null
                    }
                    main.post {
                        if (peer == null || visible.get() !== owner || channel !== link ||
                            owner.intent.identifier != tag || !enabled(ctx)) {
                            done(null)
                        } else {
                            remember(tag, peer)
                            owner.refresh()
                        }
                    }
                }, "messenger-bubble-lookup").start()
            }
            override fun error(code: String, message: String?, details: Any?) = done(null)
            override fun notImplemented() = done(null)
        })
    }

    fun reportVisible(owner: BubbleActivity, tag: String, ids: List<String>) {
        if (visible.get() !== owner || owner.intent.identifier != tag || !enabled(owner)) return
        val peer = synchronized(this) { peers[tag] } ?: return
        channel?.invokeMethod("visible", mapOf("id" to peer, "ids" to ids))
    }

    fun request(tag: String, text: String?, replyTo: String? = null, done: (Any?) -> Unit) {
        val peer = synchronized(this) { peers[tag] }
        val link = channel
        if (link == null) return done(null)
        if (peer == null) return if (text == null) restore(tag, link, done) else done(null)
        link.invokeMethod(if (text == null) "read" else "reply", mapOf("id" to peer, "text" to text, "replyTo" to replyTo),
            object : MethodChannel.Result {
                override fun success(result: Any?) = done(if (channel === link) result else null)
                override fun error(code: String, message: String?, details: Any?) = done(null)
                override fun notImplemented() = done(null)
            })
    }
}
