package io.github.nahida4479.ripplo.sms

import io.github.nahida4479.ripplo.bridge.SimInput
import java.io.ByteArrayOutputStream
import java.net.URI

/** Bounded subset of OMA MMS Encapsulation and WSP. No networking or SMIL execution. */
internal object MmsPdu {
    const val MAX = 1024 * 1024
    const val MAX_OUTGOING_PHOTOS = 5
    const val MAX_PARTS = 32
    data class Notice(val sender: String, val url: String, val size: Long, val expires: Long)
    data class Message(val sender: String, val body: String, val photos: List<ByteArray>, val partial: Boolean)

    private fun ByteArrayOutputStream.uint(value: Int) {
        require(value in 0..MAX)
        if (value >= 16384) write(128 or (value ushr 14))
        if (value >= 128) write(128 or ((value ushr 7) and 127))
        write(value and 127)
    }

    private fun ByteArrayOutputStream.ascii(value: String) {
        write(value.toByteArray(Charsets.US_ASCII))
        write(0)
    }

    fun send(to: String, body: String, photos: List<ByteArray>, transaction: String, limit: Int): ByteArray {
        val number = requireNotNull(SimInput.number(to))
        require(SimInput.body(body) && transaction.matches(Regex("[a-zA-Z0-9-]{1,48}")))
        require(photos.size in 1..MAX_OUTGOING_PHOTOS)
        require(photos.all { it.size in 4..MAX && it[0] == (-1).toByte() && it[1] == (-40).toByte() })
        require(photos.sumOf { it.size } <= minOf(MAX, limit))
        val out = ByteArrayOutputStream()
        fun part(type: Int, name: String, data: ByteArray) {
            val header = ByteArrayOutputStream().apply {
                // Content-Type with Name and (for text) Charset = utf-8.
                write(name.length + if (type == 0x83) 5 else 3)
                write(type)
                if (type == 0x83) { write(0x81); write(0xea) }
                write(0x85); ascii(name)
                write(0x8e); ascii(name)
            }
            out.uint(header.size()); out.uint(data.size)
            header.writeTo(out)
            out.write(data)
        }
        with(out) {
            write(0x8c); write(0x80) // M-Send.req
            write(0x98); ascii(transaction)
            write(0x8d); write(0x92) // 1.2
            write(0x89); write(1); write(0x81) // MMSC inserts From
            write(0x97); ascii("$number/TYPE=PLMN")
            write(0x84); write(0xa3) // application/vnd.wap.multipart.mixed
            uint(photos.size + if (body.isBlank()) 0 else 1)
            if (body.isNotBlank()) part(0x83, "text.txt", body.toByteArray())
            photos.forEachIndexed { index, jpeg ->
                // Keep the original single-photo layout. Receivers use the location to identify parts.
                val name = if (index == 0) "photo.jpg" else "photo-${index + 1}.jpg"
                part(0x9e, name, jpeg)
            }
        }
        require(out.size() <= minOf(MAX, limit))
        return out.toByteArray()
    }

    // Only the protected WAP receiver supplies locations. Carrier MMS networks
    // can use private IPv4 addresses. Reject local devices and ambiguous URLs.
    fun host(url: String): String {
        require(url.length in 1..2048 && url.all { it.code in 33..126 })
        val u = URI(url)
        val h = requireNotNull(u.host).lowercase()
        require(u.scheme in setOf("http", "https") && u.rawUserInfo == null && u.rawFragment == null)
        require(u.port == -1 || u.port in 1..65535)
        require('.' in h && !h.endsWith(".") && !h.endsWith(".localhost") && !h.endsWith(".local"))
        val fields = h.split('.')
        if (fields.last().all(Char::isDigit)) {
            require(fields.size == 4 && fields.all { it.toIntOrNull() in 0..255 && it.toInt().toString() == it })
            require(fields[0] !in listOf("127", "0") && !h.startsWith("169.254.") && fields[0].toInt() < 224)
        }
        return h
    }

    private class Reader(val data: ByteArray, var pos: Int = 0, val end: Int = data.size) {
        val left get() = end - pos
        fun peek(): Int { require(left > 0); return data[pos].toInt() and 255 }
        fun octet() = peek().also { pos++ }
        fun take(n: Int): Reader {
            require(n in 0..left)
            return Reader(data, pos, pos + n).also { pos += n }
        }
        fun uint(): Int {
            var n = 0
            repeat(4) {
                val b = octet()
                n = (n shl 7) or (b and 127)
                if (b < 128) return n
            }
            error("Invalid uintvar")
        }
        fun value(): Reader {
            val length = octet()
            require(length <= 31)
            return take(if (length == 31) uint() else length)
        }
        fun integer(): Long {
            val n = octet()
            if (n >= 128) return (n and 127).toLong()
            require(n in 1..7)
            var v = 0L
            repeat(n) { v = (v shl 8) or octet().toLong() }
            return v
        }
        fun text(): String {
            if (peek() == 127) octet()
            val start = pos
            while (octet() != 0) require(pos - start <= 4096)
            return String(data, start, pos - start - 1, Charsets.UTF_8)
        }
        fun encoded(): String {
            if (peek() !in 1..31) return text()
            val r = value()
            r.integer()
            return r.text()
        }
        fun skipValue() {
            when (peek()) {
                in 0..31 -> value()
                in 32..127 -> text()
                else -> octet()
            }
        }
        fun media(): Int {
            val r = if (peek() <= 31) value() else this
            return if (r.peek() >= 128) r.octet() else when (r.text().lowercase()) {
                "text/plain" -> 0x83
                "image/jpeg" -> 0x9e
                "image/png" -> 0xa0
                "application/smil" -> SMIL
                "application/vnd.wap.multipart.mixed" -> 0xa3
                "application/vnd.wap.multipart.related" -> 0xb3
                else -> -1
            }
        }
    }

    private const val SMIL = 256
    private class Headers {
        var sender = ""
        var location = ""
        var size = 0L
        var expiry = 0L
        var absolute = false
        var media = -1
        var subject = ""
        var response = -1
        var tx = ""
    }

    private fun Reader.headers(type: Int): Headers {
        require(data.size <= MAX && octet() == 0x8c && octet() == type)
        val h = Headers()
        var count = 0
        while (left > 0) {
            require(++count <= 128)
            if (peek() < 128) { text(); skipValue(); continue }
            when (octet()) {
                0x83 -> { require(h.location.isEmpty()); h.location = text() }
                0x84 -> { h.media = media(); break }
                0x88 -> {
                    val r = value()
                    val token = r.octet()
                    require(token == 0x80 || token == 0x81)
                    h.absolute = token == 0x80
                    h.expiry = r.integer()
                }
                0x89 -> {
                    val r = value()
                    if (r.octet() == 0x80) h.sender = SimInput.number(r.encoded().substringBefore('/')).orEmpty()
                }
                0x8c -> error("Duplicate type")
                0x8e -> h.size = integer()
                0x92 -> h.response = octet()
                0x96 -> h.subject = encoded()
                0x98 -> h.tx = text()
                0x99 -> require(octet() == 0x80) // Retrieve-Status
                else -> skipValue()
            }
        }
        return h
    }

    fun notice(data: ByteArray, now: Long): Notice {
        require(data.size <= 16384)
        val h = Reader(data).headers(0x82)
        host(h.location)
        require(h.tx.isNotEmpty() && h.expiry in 1..4294967295L)
        val expires = if (h.absolute) h.expiry * 1000 else now + h.expiry * 1000
        return Notice(h.sender, h.location, h.size, expires)
    }

    fun accepted(data: ByteArray, tx: String): Boolean {
        val h = Reader(data).headers(0x81)
        return h.response == 0x80 && h.tx == tx
    }

    fun retrieve(data: ByteArray): Message {
        val r = Reader(data)
        val h = r.headers(0x84)
        val texts = mutableListOf<String>()
        if (h.subject.isNotBlank()) texts.add(h.subject)
        val images = mutableListOf<ByteArray>()
        var partial = false
        fun part(type: Int, p: Reader) {
            when {
                type == 0x83 && p.left <= 16384 -> texts.add(String(data, p.pos, p.left, Charsets.UTF_8).trimEnd('\u0000'))
                type == 0x9e || type == 0xa0 -> images.add(data.copyOfRange(p.pos, p.end))
                type != SMIL -> partial = true
            }
        }
        if (h.media == 0xa3 || h.media == 0xb3) {
            val count = r.uint()
            require(count in 1..MAX_PARTS)
            repeat(count) {
                val header = r.uint()
                val length = r.uint()
                part(r.take(header).media(), r.take(length))
            }
            require(r.left == 0)
        } else part(h.media, r)
        require(images.isNotEmpty() || texts.isNotEmpty())
        val body = texts.joinToString("\n")
        return Message(h.sender, body.take(16384), images, partial || body.length > 16384)
    }
}
