package io.github.nahida4479.ripplo.platform

import android.content.Context
import io.github.nahida4479.ripplo.data.Inbox
import android.util.Base64
import android.os.SystemClock
import io.github.nahida4479.ripplo.MainActivity
import io.github.nahida4479.ripplo.R
import io.github.nahida4479.ripplo.calls.Ringer
import io.github.nahida4479.ripplo.crypto.SignalCore
import io.github.nahida4479.ripplo.mesh.Ids
import io.github.nahida4479.ripplo.mesh.Shared
import java.nio.charset.StandardCharsets
import java.security.SecureRandom
import java.util.regex.Pattern
import org.json.JSONObject

internal object Opener {
    private val receipts = setOf("savedV1", "savedCheckV1", "readV1",
        "smpLocalCheck", "smpLocalSaved", "smpLocalNeeded")
    private const val INVITE_GAP_MS = 24L * 3600 * 1000
    private const val MAX_BODY = 200
    private const val MAX_TEXT = 1000
    private val WIRE_ID: Pattern = Pattern.compile("^[A-Za-z0-9_-]{1,64}$")
    private val INVITED = HashMap<String, Long>()
    private val RNG = SecureRandom()
    private val NONE = arrayOf<String?>(null, null)
    private val ring = IncomingRing(SystemClock::elapsedRealtime)

    class Result(
        private val sealed: ByteArray,
        private val callId: String?,
        val retain: Boolean,
        private val alert: (() -> Unit)?
    ) {
        fun store(inbox: Inbox, deliver: ((Inbox.Item) -> Boolean)?): Boolean {
            val item = if (retain && (deliver != null || alert != null)) {
                inbox.storeLeased(sealed, alert != null) ?: return false
            } else {
                if (!inbox.addOpened(sealed, callId, retain)) return false
                null
            }
            // Only alert after append and sync. A failing Android notification
            // must not prevent the receiver from committing the leased row.
            try {
                alert?.invoke()
                if (item != null && alert != null) inbox.alerted(item)
            } catch (_: Exception) {
                // Pending marker allows the normal Dart notification policy to retry.
            }
            if (item != null) {
                val accepted = try { deliver?.invoke(item) == true } catch (_: Exception) { false }
                if (!accepted) inbox.requeue(item)
            }
            return true
        }
    }

    @Synchronized
    fun forgetRinging() = ring.clear()

    // Only the original local call flow can show the main activity over keyguard.
    @Synchronized
    fun peek(token: String?): Boolean = ring.peek(token)?.let { !it.relay || it.allowLocked } == true

    @Synchronized
    fun lockedRelay(token: String?): String? =
        ring.peek(token)?.takeIf { it.relay && it.allowLocked }?.id

    @Synchronized
    fun matches(token: String?, peer: String, id: String): Boolean =
        ring.peek(token)?.let { it.peer == peer && it.id == id } == true

    @Synchronized
    fun redeem(token: String?, peer: String): IncomingRing.Offer? = ring.take(token, peer)

    @Synchronized
    fun decline(ctx: Context, token: String?, peer: String, id: String): IncomingRing.Offer? {
        val offer = ring.take(token, peer, id) ?: return null
        finish(ctx, peer, id, offer.relay)
        return offer
    }

    @Synchronized
    fun finish(ctx: Context, peer: String, id: String, relay: Boolean): IncomingRing.Offer? {
        val old = ring.finish(peer, id, relay) ?: return null
        Ringer.stop()
        Notifier.cancelCall(ctx)
        return old
    }

    @Synchronized
    fun present(ctx: Context, offer: IncomingRing.Offer): Boolean {
        val token = SignalCore.hex(ByteArray(16).also { RNG.nextBytes(it) })
        if (!ring.show(offer, token)) return false
        val remaining = (offer.until - SystemClock.elapsedRealtime()).coerceAtLeast(1L)
        val posted = try {
            Notifier.incomingCall(ctx, offer, token, remaining)
        } catch (_: RuntimeException) { false }
        if (!posted) {
            ring.clear()
            return false
        }
        Ringer.startFor(ctx, remaining)
        if (!offer.relay) MainActivity.armOverLock(ctx, remaining + 5000)
        return true
    }

    fun retainable(msg: JSONObject): Boolean = msg.optString("t") in receipts || WIRE_ID.matcher(msg.optString("id")).matches() && when (msg.optString("t")) {
                "msg" -> (msg.opt("text") as? String)?.let { it.length <= MAX_TEXT } == true
                "att" -> msg.optString("attId").length == 32
                else -> false
            }

    fun process(ctx: Context, payload: ByteArray, selfTag: ByteArray?, visibleNow: () -> Boolean): Result? {
        val (key, o) = try {
            synchronized(Shared) { Shared.dbKey(ctx) to Shared.signal(ctx).open(payload) }
        } catch (e: Exception) {
            return null
        }
        var retain = false
        var alert: (() -> Unit)? = null
        var notified = false
        var callId: String? = null
        try {
            val msg = JSONObject(String(o.plaintext, StandardCharsets.UTF_8))
            // The final attachment descriptor contains the key and hash. Retain
            // it until Dart has stored the pointer, even if chunks arrive later.
            retain = retainable(msg)
            val r = announce(ctx, key, o, msg, selfTag, visibleNow) { alert = it }
            notified = r[0] != null
            callId = r[1]
        } catch (ignored: Exception) {
        }
        return try {
            val rec = JSONObject()
                .put("tag", SignalCore.hex(o.tag))
                .put("ik", Base64.encodeToString(o.ik, Base64.NO_WRAP))
                .put("plaintext", Base64.encodeToString(o.plaintext, Base64.NO_WRAP))
                .put("localArrivalMs", System.currentTimeMillis())
                .put("notified", notified)
                .put("alertRequested", alert != null)
            Result(Shared.seal(key, rec.toString().toByteArray(StandardCharsets.UTF_8), "inbox"), callId, retain, alert)
        } catch (e: Exception) {
            null
        }
    }

    private fun cut(s: String): String = Ids.clean(s).take(MAX_BODY)

    private fun decode(s: String, len: Int): ByteArray? =
        try {
            Base64.decode(s, Base64.NO_WRAP).takeIf { it.size == len }
        } catch (e: IllegalArgumentException) {
            null
        }

    private fun memberOf(chat: JSONObject, id: String): Boolean {
        val members = chat.optJSONArray("members") ?: return false
        return (0 until members.length()).any { id == members.optString(it) }
    }

    private fun announce(ctx: Context, key: ByteArray, o: SignalCore.Opened, msg: JSONObject, selfTag: ByteArray?, visibleNow: () -> Boolean, deferAlert: (() -> Unit) -> Unit): Array<String?> {
        val id = Ids.ripploId(o.tag)
        val contact = Shared.row(ctx, key, "contacts", id)
        val (appLock, hidden) = MessageAlerts.privacy {
            val settings = Shared.readRow(ctx, key, "kv", "settings")
            (settings?.opt("appLock") != false && settings?.has("appLock") == true ||
                settings?.opt("privateAlerts") != false ||
                settings.optString("securityProfile", "balanced") !in setOf("balanced", "performance")) to !visibleNow()
        }
        val pending = contact != null && contact.optString("request") == "in"
        var name = if (contact != null) Ids.clean(contact.optString("name")) else ""
        if (name.isEmpty()) {
            val card = try {
                Ids.cardName(Base64.decode(msg.optString("c"), Base64.NO_WRAP), o.tag)
            } catch (e: IllegalArgumentException) {
                null
            }
            name = card ?: "Messenger ${id.substring(0, 4)}"
        }
        val app = ctx.getString(R.string.app_name)
        val type = msg.optString("t")
        if (type == "msg" || type == "att") {
            if (pending || !WIRE_ID.matcher(msg.optString("id")).matches()) return NONE
            val stranger = contact != null && contact.optString("addedVia") == "incoming" && contact.optLong("cardSent") == 0L
            var body = if (type == "msg") {
                val text: String? = msg.optString("text", null)
                if (text == null || text.length > MAX_TEXT) return NONE
                if (MessageAlerts.withdrawal(msg.has("reaction"), text)) return NONE
                cut(text)
            } else {
                if (contact == null || stranger) return NONE
                var caption = msg.optString("text", "")
                if (caption.length > MAX_TEXT) caption = ""
                ctx.getString(if (msg.optString("kind") == "image") R.string.notif_photo else R.string.notif_attachment) +
                    (if (caption.isEmpty()) "" else ": " + cut(caption))
            }
            if (!msg.has("g")) {
                // A suppressed notification must stay suppressed on inbox replay.
                val conversation = Shared.readRow(ctx, key, "chats", id)
                if (conversation?.optBoolean("vaultHidden") == true) return arrayOf("1", null)
                val mode = conversation?.optString("alerts").orEmpty()
                if (!MessageAlerts.allowed(mode, msg.optString("text")) {
                        Shared.readRow(ctx, key, "kv", "profile")?.optString("name").orEmpty()
                    }) return arrayOf("1", null)
            }
            var chatId = id
            var title = name
            if (msg.has("g")) {
                val g = msg.opt("g") as? String ?: return NONE
                if (g.isEmpty()) return NONE
                val chat = Shared.row(ctx, key, "chats", g)
                if (chat == null || chat.optString("type") != "group" || !memberOf(chat, id)) return NONE
                if (chat.optBoolean("vaultHidden")) return arrayOf("1", null)
                // Match Dart routeChat before the native lock-screen preview.
                val self = selfTag?.let { Ids.ripploId(it) } ?: return NONE
                if (self.isEmpty() || !GroupAlertPolicy.allowed(chat, id, self, msg, System.currentTimeMillis())) return NONE
                val text = (msg.opt("text") as? String)?.takeIf { it.length <= MAX_TEXT }.orEmpty()
                val allowed = MessageAlerts.allowed(chat.optString("alerts"), text) {
                    Shared.row(ctx, key, "kv", "profile")?.optString("name").orEmpty()
                }
                // The inbox still receives this message. Do not ring later on replay.
                if (!allowed) return arrayOf("1", null)
                chatId = g
                title = Ids.clean(chat.optString("name")) + ": " + name
            }
            if (appLock) {
                title = app
                body = ctx.getString(R.string.new_message)
            }
            // An authenticated direct Buzz must pass Dart's age, consent,
            // call, cooldown and opt-out checks. Keep notified=false so the
            // background isolate (or later replay) makes that decision once.
            if (type == "msg" && !msg.has("g") && msg.opt("buzz") == true &&
                msg.optString("text") == "⚡ Buzz!") return NONE
            deferAlert { Notifier.message(ctx, chatId, title, body) }
            return arrayOf("1", null)
        }
        if (type == "invite") {
            if ((hidden && contact == null) || (contact != null && !pending) || (contact != null && contact.optBoolean("notified"))) return NONE
            val now = System.currentTimeMillis()
            synchronized(INVITED) {
                val last = INVITED[id]
                if (last != null && now - last < INVITE_GAP_MS) return NONE
                INVITED[id] = now
            }
            if (appLock) Notifier.message(ctx, id, app, ctx.getString(R.string.new_message))
            else Notifier.invite(ctx, id, name)
            return arrayOf("1", null)
        }
        if (type == "call") {
            val mask = appLock || try {
                Shared.readRow(ctx, key, "chats", id)?.optBoolean("vaultHidden") != false
            } catch (_: Exception) { true }
            return call(ctx, id, if (mask) app else name, contact, msg)
        }
        return NONE
    }

    private fun call(ctx: Context, id: String, shown: String, contact: JSONObject?, msg: JSONObject): Array<String?> {
        val k = msg.optString("k")
        val callId = msg.optString("id", "")
        if (decode(callId, 8) == null) return NONE
        if (k == "offer") {
            val consented = contact != null && contact.optString("request") != "in" &&
                (contact.optString("addedVia") != "incoming" || contact.optLong("cardSent") > 0)
            val ts = msg.optLong("ts", 0)
            val wall = System.currentTimeMillis()
            val fresh = ts in (wall - Notifier.RING_MS + 1)..(wall + Notifier.RING_MS)
            if (!consented || !fresh || decode(msg.optString("key"), 32) == null) return NONE
            val offer = IncomingRing.Offer(id, callId, shown, false, SystemClock.elapsedRealtime() + Notifier.RING_MS - (wall - ts).coerceAtLeast(0L))
            if (present(ctx, offer)) return arrayOf("1", callId)
        }
        if (k == "end") {
            synchronized(this) { ring.cancelLocal(id, callId) }
            val ended = finish(ctx, id, callId, false) ?: return NONE
            Notifier.missedCall(ctx, ended.title, id)
            return arrayOf("1", callId)
        }
        return NONE
    }
}
