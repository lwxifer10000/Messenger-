package io.github.nahida4479.ripplo.transport.lora

import java.io.ByteArrayOutputStream

internal object LoraProto {
    const val PORT_APP = 256
    const val PORT_ADMIN = 6
    const val HOP_LIMIT = 5L
    const val BROADCAST = 0xFFFFFFFFL
    private const val LORA_FIELD = 6
    private const val HOP_FIELD = 8
    private const val TX_ENABLED_FIELD = 9
    private const val RX_BOOST_FIELD = 13
    private const val ADMIN_GET_CONFIG = 5
    private const val ADMIN_SET_CONFIG = 34
    private const val ADMIN_PASSKEY = 101
    private const val LORA_CONFIG_TYPE = 5L
    private val EMPTY = ByteArray(0)

    class Field(val num: Int, val wire: Int, val value: Long, val bytes: ByteArray)

    sealed class In
    const val PORT_TEXT = 1
    const val PORT_POSITION = 3
    const val PORT_USER = 4
    const val PORT_ROUTING = 5
    const val PORT_TELEMETRY = 67
    const val MAX_TEXT_BYTES = 200

    class InPacket(val from: Long, val port: Int, val payload: ByteArray,
        val to: Long, val channel: Int, val id: Long, val snr: Float?, val rssi: Int?,
        val viaMqtt: Boolean, val requestId: Long, val received: Long) : In()
    class InChannel(val index: Int, val role: Int, val name: String, val uplink: Boolean, val digest: ByteArray) : In()
    class Metrics(val battery: Int?, val voltage: Float?, val utilization: Float?, val airTx: Float?, val uptime: Long? = null)
    class Environment(val temperature: Float?, val humidity: Float?, val pressure: Float?)
    class Fix(val geo: String, val at: Long, val altitude: Int?)
    class InMyNode(val num: Long) : In()
    class InLora(val raw: ByteArray) : In()
    class InDone(val id: Long) : In()
    class InNode(val num: Long, val lastHeard: Long, val viaMqtt: Boolean,
        val name: String, val snr: Float?, val metrics: Metrics?, val hops: Int?, val fix: Fix? = null) : In()

    private class Reader(val b: ByteArray) {
        var i = 0

        fun varint(): Long {
            var r = 0L
            var s = 0
            while (true) {
                if (i >= b.size || s > 63) throw IllegalArgumentException("varint")
                val x = b[i++].toInt() and 0xFF
                require(s != 63 || x <= 1) { "varint overflow" }
                r = r or ((x and 0x7F).toLong() shl s)
                if (x < 0x80) return r
                s += 7
            }
        }

        fun take(n: Long): ByteArray {
            if (n < 0 || n > b.size - i) throw IllegalArgumentException("length")
            val o = b.copyOfRange(i, i + n.toInt())
            i += n.toInt()
            return o
        }
    }

    private class Writer {
        val o = ByteArrayOutputStream()

        fun varint(v: Long) {
            var x = v
            while ((x and 0x7FL.inv()) != 0L) {
                o.write(((x and 0x7F) or 0x80).toInt())
                x = x ushr 7
            }
            o.write(x.toInt())
        }

        fun key(num: Int, wire: Int) = varint(((num shl 3) or wire).toLong())

        fun v(num: Int, value: Long) {
            key(num, 0)
            varint(value)
        }

        fun f32(num: Int, value: Long) {
            key(num, 5)
            for (k in 0..3) o.write(((value ushr (8 * k)) and 0xFF).toInt())
        }

        fun b(num: Int, bytes: ByteArray) {
            key(num, 2)
            varint(bytes.size.toLong())
            o.write(bytes)
        }

        fun raw(f: Field) {
            when (f.wire) {
                0 -> v(f.num, f.value)
                2 -> b(f.num, f.bytes)
                else -> {
                    key(f.num, f.wire)
                    o.write(f.bytes)
                }
            }
        }

        fun out(): ByteArray = o.toByteArray()
    }

    fun fields(b: ByteArray): List<Field> {
        val r = Reader(b)
        val out = ArrayList<Field>()
        while (r.i < b.size) {
            val key = r.varint()
            require(key in 8..0xffffffffL) { "invalid field" }
            val num = (key ushr 3).toInt()
            when ((key and 7).toInt()) {
                0 -> out.add(Field(num, 0, r.varint(), EMPTY))
                1 -> out.add(Field(num, 1, 0, r.take(8)))
                2 -> out.add(Field(num, 2, 0, r.take(r.varint())))
                5 -> {
                    val x = r.take(4)
                    var v = 0L
                    for (k in 3 downTo 0) v = (v shl 8) or (x[k].toLong() and 0xFF)
                    out.add(Field(num, 5, v, x))
                }
                else -> throw IllegalArgumentException("wire type")
            }
        }
        return out
    }

    private fun data(port: Int, payload: ByteArray, wantResponse: Boolean): ByteArray {
        val w = Writer()
        w.v(1, port.toLong())
        w.b(2, payload)
        if (wantResponse) w.v(3, 1)
        return w.out()
    }

    private fun toRadio(to: Long, id: Long, data: ByteArray): ByteArray {
        val p = Writer()
        p.f32(2, to)
        p.b(4, data)
        p.f32(6, id)
        p.v(9, HOP_LIMIT)
        val t = Writer()
        t.b(1, p.out())
        return t.out()
    }

    fun wantConfig(id: Long): ByteArray {
        val w = Writer()
        w.v(3, id and 0xFFFFFFFFL)
        return w.out()
    }

    fun heartbeat(nonce: Long): ByteArray {
        val h = Writer()
        h.v(1, nonce and 0xFFFFFFFFL)
        val t = Writer()
        t.b(7, h.out())
        return t.out()
    }

    fun appPacket(payload: ByteArray, id: Long): ByteArray = toRadio(BROADCAST, id, data(PORT_APP, payload, false))

    fun adminGetLora(node: Long, id: Long): ByteArray {
        val a = Writer()
        a.v(ADMIN_GET_CONFIG, LORA_CONFIG_TYPE)
        return toRadio(node, id, data(PORT_ADMIN, a.out(), true))
    }

    fun adminSetLora(node: Long, id: Long, lora: ByteArray, passkey: ByteArray): ByteArray {
        val cfg = Writer()
        cfg.b(LORA_FIELD, lora)
        val a = Writer()
        a.b(ADMIN_SET_CONFIG, cfg.out())
        if (passkey.isNotEmpty()) a.b(ADMIN_PASSKEY, passkey)
        return toRadio(node, id, data(PORT_ADMIN, a.out(), false))
    }

    fun hopLimit(lora: ByteArray): Long = fields(lora).firstOrNull { it.num == HOP_FIELD && it.wire == 0 }?.value ?: 0L

    fun withHopLimit(lora: ByteArray): ByteArray {
        val w = Writer()
        for (f in fields(lora)) if (f.num != HOP_FIELD && f.num != TX_ENABLED_FIELD && f.num != RX_BOOST_FIELD) w.raw(f)
        w.v(HOP_FIELD, HOP_LIMIT)
        w.v(TX_ENABLED_FIELD, 1)
        w.v(RX_BOOST_FIELD, 1)
        return w.out()
    }

    fun rangeMaxed(lora: ByteArray): Boolean {
        val f = fields(lora)
        fun on(n: Int) = f.firstOrNull { it.num == n && it.wire == 0 }?.value == 1L
        return hopLimit(lora) == HOP_LIMIT && on(TX_ENABLED_FIELD) && on(RX_BOOST_FIELD)
    }

    fun passkey(admin: ByteArray): ByteArray? = fields(admin).firstOrNull { it.num == ADMIN_PASSKEY && it.wire == 2 }?.bytes

    fun channelInfo(raw: ByteArray): InChannel {
        val c = fields(raw)
        val index = c.number(1) ?: 0L
        val role = c.number(3) ?: 0L
        require(index in 0..7 && role in 0..2)
        val settings = c.blob(2)?.let { fields(it) }.orEmpty()
        // Retain a fingerprint to detect external changes without keeping the PSK.
        return InChannel(index.toInt(), role.toInt(), label(settings.blob(3)), settings.number(5) == 1L,
            java.security.MessageDigest.getInstance("SHA-256").digest(raw))
    }

    private fun localAdmin(self: Long, id: Long, payload: ByteArray, response: Boolean): ByteArray {
        require(self in 1 until BROADCAST && id in 1..BROADCAST && payload.size <= 233)
        val packet = Writer().apply {
            f32(2, self)
            b(4, data(PORT_ADMIN, payload, response))
            f32(6, id)
            v(10, 1)
        }
        return Writer().apply { b(1, packet.out()) }.out()
    }

    fun readChannel(self: Long, id: Long, index: Int): ByteArray {
        require(index in 1..7)
        val request = Writer().apply { v(1, index + 1L) }
        return localAdmin(self, id, request.out(), true)
    }

    fun channelReply(reply: ByteArray): ByteArray =
        fields(reply).singleOrNull { it.num == 2 && it.wire == 2 }?.bytes ?: throw IllegalArgumentException("channel")

    fun validName(name: String) = name.isNotBlank() && name == name.trim() &&
        name.toByteArray().size <= 11 && name.all { it.isLetterOrDigit() || it in " _-" }

    fun reviseSecondary(reply: ByteArray, old: InChannel, name: String, stopUplink: Boolean): ByteArray {
        val raw = channelReply(reply)
        val channel = channelInfo(raw)
        require(old.digest.contentEquals(channel.digest) && old.index == channel.index &&
            channel.index in 1..7 && channel.role == 2 && old.role == 2)
        require(name != old.name || (stopUplink && channel.uplink))
        require(validName(name) && !name.equals("admin", true) && !old.name.equals("admin", true))
        val outer = fields(raw)
        require(outer.map { it.num }.distinct().size == outer.size)
        val inner = fields(requireNotNull(outer.blob(2)))
        require(inner.map { it.num }.distinct().size == inner.size)
        val settings = Writer()
        for (f in inner) when {
            f.num == 3 -> settings.b(3, name.toByteArray())
            f.num == 5 && stopUplink -> Unit
            else -> settings.raw(f)
        }
        if (inner.none { it.num == 3 }) settings.b(3, name.toByteArray())
        return Writer().apply {
            for (f in outer) if (f.num == 2) b(2, settings.out()) else raw(f)
        }.out()
    }

    fun writeChannel(self: Long, id: Long, raw: ByteArray, pass: ByteArray?): ByteArray {
        val c = channelInfo(raw)
        require(c.index in 1..7 && c.role == 2)
        val admin = Writer().apply {
            b(33, raw)
            if (pass != null && pass.isNotEmpty()) b(ADMIN_PASSKEY, pass)
        }
        return localAdmin(self, id, admin.out(), false)
    }

    fun textPacket(channel: Int, to: Long, id: Long, text: String, hops: Int): ByteArray {
        val bytes = text.toByteArray(Charsets.UTF_8)
        require(channel in 0..7 && to in 1..BROADCAST && id in 1..BROADCAST && hops in 0..7)
        require(text.isNotBlank() && bytes.size <= MAX_TEXT_BYTES && !text.contains(0.toChar()))
        return userPacket(channel, to, id, PORT_TEXT, bytes, hops)
    }

    fun positionBytes(lat: Int, lon: Int, seconds: Long): ByteArray {
        require(lat in -900000000..900000000 && lon in -1800000000..1800000000)
        require(lat != 0 || lon != 0)
        require(seconds in 1..BROADCAST)
        return Writer().apply {
            f32(1, lat.toLong())
            f32(2, lon.toLong())
            f32(4, seconds)
            v(23, 32)
        }.out()
    }

    fun coordinates(bytes: ByteArray): String? {
        val fields = fields(bytes)
        val lat = fields.number(1, 5)?.toInt() ?: return null
        val lon = fields.number(2, 5)?.toInt() ?: return null
        if (lat !in -900000000..900000000 || lon !in -1800000000..1800000000 || (lat == 0 && lon == 0)) return null
        return String.format(java.util.Locale.US, "geo:%.7f,%.7f", lat / 1e7, lon / 1e7)
    }

    fun userPacket(channel: Int, to: Long, id: Long, port: Int, bytes: ByteArray, hops: Int): ByteArray {
        require(channel in 0..7 && to in 1..BROADCAST && id in 1..BROADCAST && hops in 0..7)
        require(port == PORT_TEXT || port == PORT_POSITION ||
            (port == PORT_APP && to != BROADCAST && RadioPhotos.matches(bytes)))
        val packet = Writer()
        packet.f32(2, to)
        packet.v(3, channel.toLong())
        packet.b(4, data(port, bytes, false))
        packet.f32(6, id)
        if (hops > 0) packet.v(9, hops.toLong())
        if (to != BROADCAST && port != PORT_APP) packet.v(10, 1)
        return Writer().apply { b(1, packet.out()) }.out()
    }

    private fun List<Field>.number(n: Int, wire: Int = 0) =
        firstOrNull { it.num == n && it.wire == wire }?.value
    private fun List<Field>.blob(n: Int) = firstOrNull { it.num == n && it.wire == 2 }?.bytes
    private fun List<Field>.float(n: Int) =
        number(n, 5)?.let { Float.fromBits(it.toInt()) }?.takeIf { it.isFinite() }

    private fun label(bytes: ByteArray?): String = bytes?.toString(Charsets.UTF_8)
        ?.filterNot { it.isISOControl() || it.code in 0x202a..0x202e || it.code in 0x2066..0x2069 }
        ?.trim()?.take(48) ?: ""

    fun userName(bytes: ByteArray): String {
        val user = fields(bytes)
        return label(user.blob(2)).ifEmpty { label(user.blob(3)) }
    }

    private fun metrics(bytes: ByteArray): Metrics {
        val m = fields(bytes)
        return Metrics(m.number(1)?.takeIf { it in 0..101 }?.toInt(),
            m.float(2)?.takeIf { it in 0f..100f }, m.float(3)?.takeIf { it in 0f..100f },
            m.float(4)?.takeIf { it in 0f..100f }, m.number(5)?.takeIf { it in 0..BROADCAST })
    }

    fun environment(bytes: ByteArray): Environment? {
        val env = fields(bytes).blob(3)?.let(::fields) ?: return null
        return Environment(env.float(1)?.takeIf { it in -100f..125f },
            env.float(2)?.takeIf { it in 0f..100f }, env.float(3)?.takeIf { it in 100f..1200f })
    }

    fun fix(bytes: ByteArray, now: Long): Fix? {
        val geo = coordinates(bytes) ?: return null
        val data = fields(bytes)
        val time = listOf(4, 7).mapNotNull { data.number(it, 5)?.times(1000L) }
            .firstOrNull { it in LoraSession.MIN_VALID_MS..now } ?: 0L
        return Fix(geo, time, data.number(3)?.toInt()?.takeIf { it in -500..20000 })
    }

    fun telemetry(bytes: ByteArray): Metrics? = fields(bytes).blob(2)?.let { metrics(it) }
    fun routingError(bytes: ByteArray): Long? = fields(bytes).number(3)

    fun parse(b: ByteArray): In? {
        for (f in fields(b)) {
            when {
                f.num == 2 && f.wire == 2 -> return packet(f.bytes)
                f.num == 3 && f.wire == 2 -> {
                    val n = fields(f.bytes).firstOrNull { it.num == 1 && it.wire == 0 } ?: return null
                    return InMyNode(n.value)
                }
                f.num == 5 && f.wire == 2 -> {
                    val l = fields(f.bytes).firstOrNull { it.num == LORA_FIELD && it.wire == 2 } ?: return null
                    return InLora(l.bytes)
                }
                f.num == 4 && f.wire == 2 -> {
                    val n = fields(f.bytes)
                    val num = n.firstOrNull { it.num == 1 && it.wire == 0 }?.value ?: return null
                    val heard = n.firstOrNull { it.num == 5 && it.wire == 5 }?.value ?: 0L
                    val mqtt = (n.firstOrNull { it.num == 8 && it.wire == 0 }?.value ?: 0L) != 0L
                    return InNode(num, heard, mqtt, n.blob(2)?.let { userName(it) } ?: "",
                        n.float(4), n.blob(6)?.let { metrics(it) }, n.number(9)?.takeIf { it in 0..7 }?.toInt(),
                        if (mqtt || n.number(11) == 1L) null else n.blob(3)?.let { fix(it, System.currentTimeMillis()) })
                }
                f.num == 10 && f.wire == 2 -> return channelInfo(f.bytes)
                f.num == 7 && f.wire == 0 -> return InDone(f.value)
            }
        }
        return null
    }

    private fun packet(b: ByteArray): In? {
        val fs = fields(b)
        val from = fs.firstOrNull { it.num == 1 && it.wire == 5 }?.value ?: 0L
        val d = fs.firstOrNull { it.num == 4 && it.wire == 2 } ?: return null
        val ds = fields(d.bytes)
        val port = ds.firstOrNull { it.num == 1 && it.wire == 0 }?.value ?: return null
        val payload = ds.firstOrNull { it.num == 2 && it.wire == 2 }?.bytes ?: EMPTY
        val channel = fs.number(3) ?: 0L
        if (channel !in 0..7 || port !in 1..65535) return null
        return InPacket(from, port.toInt(), payload, fs.number(2, 5) ?: 0L,
            channel.toInt(), fs.number(6, 5) ?: 0L, fs.float(8),
            fs.number(12)?.toInt()?.takeIf { it in -200..0 },
            fs.number(14) == 1L || fs.number(21) == 5L, ds.number(6, 5) ?: 0L,
            fs.number(7, 5) ?: 0L)
    }
}
