package io.github.nahida4479.ripplo.bridge

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer

/** Bounded subset of the Briar Binary Data Format, for contacts and text.
 * No general object deserialization. Adapted from Bramble data.Types/BdfWriterImpl. */
internal object BrambleBdf {
    fun encode(vararg fields: Any): ByteArray {
        val buf = ByteArrayOutputStream()
        val out = DataOutputStream(buf)
        fun bytes(type: Int, b: ByteArray) {
            require(b.size <= 32767)
            if (b.size < 128) { out.write(type+1); out.write(b.size) }
            else { out.write(type+2); out.writeShort(b.size) }
            out.write(b)
        }
        fun item(v: Any) {
            when (v) {
                Unit -> out.write(0)
                is List<*> -> { out.write(96); v.forEach { item(checkNotNull(it)) }; out.write(128) }
                is Map<*,*> -> {
                    // Briar canonical BDF readers require strictly ascending keys.
                    out.write(112)
                    for ((k,x) in v.entries.sortedBy { it.key as String }) {
                        item(k as String)
                        item(checkNotNull(x))
                    }
                    out.write(128)
                }
                is Boolean -> out.write(if(v) 17 else 16)
                is Int -> item(v.toLong())
                is Long -> when (v) {
                    in -128L..127L -> { out.write(33); out.writeByte(v.toInt()) }
                    in -32768L..32767L -> { out.write(34); out.writeShort(v.toInt()) }
                    in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong() -> { out.write(36); out.writeInt(v.toInt()) }
                    else -> { out.write(40); out.writeLong(v) }
                }
                is ByteArray -> bytes(80,v)
                is String -> bytes(64,v.encodeToByteArray(throwOnInvalidSequence=true))
                else -> error("BDF type")
            }
        }
        item(fields.toList())
        return buf.toByteArray()
    }

    fun decode(raw: ByteArray): List<*> = prefix(raw).also { require(it.second == raw.size) }.first

    fun prefix(raw: ByteArray): Pair<List<*>,Int> {
        require(raw.size in 2..65535)
        val b = ByteBuffer.wrap(raw)
        var budget = 2048
        fun num(n: Int): Long = when(n) {
            1 -> b.get().toLong()
            2 -> b.short.toLong()
            4 -> b.int.toLong()
            8 -> b.long
            else -> error("BDF integer")
        }
        fun item(depth: Int): Any {
            require(depth <= 5 && --budget >= 0)
            val type = b.get().toInt()
            return when(type) {
                0 -> Unit
                16,17 -> type == 17
                33,34,36,40 -> num(type-32)
                65,66,68,81,82,84 -> {
                    val size = num(type and 15)
                    require(size in 0..b.remaining().toLong())
                    val bytes = ByteArray(size.toInt()).also { b.get(it) }
                    if (type < 80) bytes.decodeToString(throwOnInvalidSequence=true) else bytes
                }
                96 -> {
                    val list = mutableListOf<Any>()
                    while (b.get(b.position()).toInt() != -128) list.add(item(depth+1))
                    b.get()
                    list
                }
                112 -> {
                    val map = mutableMapOf<String,Any>()
                    while (b.get(b.position()).toInt() != -128) {
                        val key = item(depth+1) as String
                        require(key !in map && key.encodeToByteArray().size in 1..100)
                        map[key] = item(depth+1)
                    }
                    b.get()
                    map
                }
                else -> error("BDF tag")
            }
        }
        return (item(0) as List<*>) to b.position()
    }
}
