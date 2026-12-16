package io.github.nahida4479.ripplo.transport.lora

import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import org.json.JSONArray
import org.json.JSONObject

/** MP1 shares the private application port with LoraFragments v1, never its prefix.
 * Called under RadioInbox's lock. Incoming data cannot schedule a transmission.
 */
internal class RadioPhotos {
    companion object {
        const val BODY = 192
        const val HEADER = 26
        const val MAGIC = 0x4d5031
        private const val REPORT = 128
        private const val ORIGINAL = 129
        private const val LIMIT = 12

        fun matches(bytes: ByteArray) = bytes.size in HEADER+1..HEADER+BODY &&
            ByteBuffer.wrap(bytes).int.ushr(8) == MAGIC

        private fun valid(bytes: ByteArray): Boolean {
            if (bytes.size !in 52..2450) return false
            val w = bytes[0].toInt()
            val h = bytes[1].toInt()
            return w in 2..80 && h in 2..80 && w % 2 == 0 && h % 2 == 0 && bytes.size == 50 + w*h/2
        }

        private fun ByteArray.hex() = joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }
        private fun String.bytes() = chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        private fun key(nonce: ByteArray, bytes: ByteArray) =
            (nonce + MessageDigest.getInstance("SHA-256").digest(nonce + bytes).copyOf(12)).hex()
    }

    private class Item(val peer: Long, val channel: Int, val id: String, val size: Int,
                       val original: String, val time: Long, val data: ByteArray) {
        val out = original.isNotEmpty()
        val count = (size + BODY - 1) / BODY
        val all = (1 shl count) - 1
        var have = 0
        var missing = 0
        var unread = ""
        var confirmed = false
        var requested = false
        var retries = 0
        var reports = 0
        var corrupt = false
        var active = false
        var control = 0
        val complete get() = have == all
        fun frame(op: Int, body: ByteArray): ByteArray = ByteBuffer.allocate(HEADER + body.size)
            .putInt((MAGIC shl 8) or op).putShort(size.toShort()).put(id.bytes()).put(body).array()
        fun json(store: Boolean) = JSONObject().put("peer",peer).put("channel",channel).put("id",id)
            .put("size",size).put("original",original).put("time",time)
            .put("data",if (store || out || complete) data.hex() else "")
            .put("unread",unread).put("have",have).put("missing",missing).put("confirmed",confirmed).put("requested",requested)
            .put("retries",retries).put("reports",reports).put("corrupt",corrupt)
            .put("active",!store && (active || control != 0))
    }

    private val items = mutableListOf<Item>()
    fun clear(channel: Int? = null) {
        items.removeAll { channel == null || it.channel == channel }
    }
    fun snapshot(store: Boolean) = JSONArray().also { a -> items.forEach { a.put(it.json(store)) } }
    fun restore(saved: JSONArray, allowed: (Int) -> Boolean) {
        require(saved.length() <= LIMIT)
        for (i in 0 until saved.length()) {
            val m = saved.getJSONObject(i)
            val index = m.getInt("channel")
            if (!allowed(index)) continue
            val p = Item(m.getLong("peer"),index,m.getString("id"),m.getInt("size"),
                m.getString("original"),m.getLong("time"),m.getString("data").bytes())
            require(p.size in 52..2450 && p.data.size == p.size && p.id.length == 40)
            p.unread = m.optString("unread","")
            p.have = m.getInt("have")
            p.missing = m.getInt("missing")
            p.confirmed = m.getBoolean("confirmed")
            p.requested = m.getBoolean("requested")
            p.retries = m.getInt("retries")
            p.reports = m.getInt("reports")
            p.corrupt = m.getBoolean("corrupt")
            items.add(p)
        }
    }

    private fun insert(p: Item): Boolean {
        if (items.size >= LIMIT) {
            // A remote sender cannot displace a local transfer.
            val old = items.firstOrNull { !it.active && it.control == 0 && (!it.out || p.out && it.complete) }
                ?: return false
            items.remove(old)
        }
        items.add(p)
        return true
    }

    fun action(peer: Long, channel: Int, action: String, id: String, data: String, original: String): Boolean {
        val busy = items.any { it.active || it.control != 0 }
        if (action == "start") {
            if (busy || data.length !in 104..4900 || data.length % 2 != 0 ||
                !original.matches(Regex("[0-9a-f]{64}")) || !data.matches(Regex("[0-9a-f]+"))) return false
            val bytes = data.bytes()
            if (!valid(bytes)) return false
            val uid = key(ByteArray(8).also { SecureRandom().nextBytes(it) }, bytes)
            return insert(Item(peer,channel,uid,bytes.size,original,System.currentTimeMillis(),bytes).also { it.active = true })
        }
        val p = items.firstOrNull { it.peer == peer && it.channel == channel && it.id == id } ?: return false
        when {
            action == "remove" -> items.remove(p)
            action == "pause" -> { p.active = false; p.control = 0 }
            busy -> return false
            action == "resume" && p.out && !p.complete && !p.confirmed -> p.active = true
            action == "repair" && p.out && p.complete && !p.confirmed && p.retries < 2 -> {
                // With no report, the user can explicitly repeat a whole lost transfer.
                p.have = p.all xor (p.missing.takeIf { it != 0 } ?: p.all)
                p.missing = 0
                p.retries++
                p.active = true
            }
            action == "report" && !p.out && p.reports < 5 -> p.control = REPORT
            action == "original" && !p.out && p.complete && p.reports < 5 -> p.control = ORIGINAL
            else -> return false
        }
        return true
    }

    class Frame(val peer: Long, val channel: Int, val id: String, val op: Int, val bytes: ByteArray)
    fun next(): Frame? {
        val p = items.firstOrNull { it.active || it.control != 0 } ?: return null
        val op = if (p.control != 0) p.control else Integer.numberOfTrailingZeros(p.all xor p.have)
        val body = if (p.control != 0) ByteBuffer.allocate(2).putShort((p.all xor p.have).toShort()).array()
            else p.data.copyOfRange(op*BODY, minOf(p.size, (op+1)*BODY))
        return Frame(p.peer,p.channel,p.id,op,p.frame(op,body))
    }

    fun written(frame: Frame): Boolean {
        val p = items.firstOrNull { it.id == frame.id && it.peer == frame.peer && it.channel == frame.channel } ?: return false
        if (frame.op >= REPORT) {
            p.control = 0
            p.reports++
            if (frame.op == ORIGINAL) p.requested = true
        } else {
            p.have = p.have or (1 shl frame.op)
            if (p.complete) p.active = false
        }
        return true
    }

    fun unreadCount() = items.count { it.unread.isNotEmpty() }

    fun markRead(ids: Set<String>) {
        for (p in items) if (p.unread in ids) p.unread = ""
    }

    fun receive(peer: Long, channel: Int, raw: ByteArray, now: Long, arrival: (RadioEvent) -> Unit = {}): Boolean {
        if (!matches(raw)) return false
        val buf = ByteBuffer.wrap(raw)
        val op = buf.int and 255
        val size = buf.short.toInt()
        if (size !in 52..2450) return false
        val id = ByteArray(20).also { buf.get(it) }.hex()
        val old = items.firstOrNull { it.peer == peer && it.channel == channel && it.id == id }
        if (old != null && size != old.size) return false
        if (op == REPORT || op == ORIGINAL) {
            if (old == null || !old.out || buf.remaining() != 2) return false
            val mask = buf.short.toInt()
            if (mask !in 0..old.all || (op == ORIGINAL && mask != 0) || (mask != 0 && old.confirmed)) return false
            if ((op == ORIGINAL && !old.requested) || (mask != 0 && mask != old.missing)) {
                old.unread = java.util.UUID.randomUUID().toString()
                arrival(RadioEvent.REQUEST)
            }
            if (mask == 0) {
                old.confirmed = true
                old.have = old.all
                old.active = false
                if (op == ORIGINAL) old.requested = true
            }
            old.missing = mask
            return true
        }
        if (op*BODY >= size || buf.remaining() != minOf(BODY,size-op*BODY)) return false
        val p = old ?: Item(peer,channel,id,size,"",now,ByteArray(size)).also { if (!insert(it)) return false }
        if (p.out || p.have and (1 shl op) != 0) return false
        buf.get(p.data,op*BODY,buf.remaining())
        p.have = p.have or (1 shl op)
        p.corrupt = false
        if (p.complete && (!valid(p.data) || key(raw.copyOfRange(6,14),p.data) != p.id)) {
            p.have = 0
            p.data.fill(0)
            p.corrupt = true
        } else if (p.complete) {
            p.unread = java.util.UUID.randomUUID().toString()
            arrival(RadioEvent.PHOTO)
        }
        return true
    }
}

/** Rate limit across reconnects; the radio firmware remains responsible for regional duty cycles. */
internal class PhotoPacer {
    private var nextAt = Long.MIN_VALUE
    @Synchronized fun take(now: Long): Boolean {
        if (now < nextAt) return false
        nextAt = now + 30_000L
        return true
    }
}
