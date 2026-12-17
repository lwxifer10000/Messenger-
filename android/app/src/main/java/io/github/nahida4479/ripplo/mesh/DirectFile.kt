package io.github.nahida4479.ripplo.mesh

import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.security.SecureRandom
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** One foreground transfer. A fresh key is sent only in the Signal envelope.
 * Each frame binds direction, byte offset and total size to its GCM tag. */
internal class DirectFile(
    val node: String, val size: Long, secret: ByteArray,
    private val emit: (ByteArray) -> Boolean,
    private val progress: (Long) -> Unit,
    private val repair: Boolean = false,
    private val recovery: (Boolean) -> Unit = {},
    private val retryMs: Long = 3500,
    private val timeoutMs: Long = 65000
) {
    companion object {
        const val TAG: Byte = 6
        const val OTHER_MAX = 2_000_000_000L
        const val BLOCK = 60 * 1024
        const val WINDOW = 12
        private const val HEADER = 22
        private const val DATA: Byte = 1
        private const val ACK: Byte = 2
        private const val STOP: Byte = 3
        private const val MISSING: Byte = 4
        private const val RECEIPT: Byte = 5
        private val capability = byteArrayOf(1)
        fun allowed(size: Long, medium: String) = size > 0 && when (medium) {
            "lan", "wifi-direct", "wifi-aware" -> true
            "ble", "l2cap" -> size <= OTHER_MAX
            else -> false
        }
    }

    init { require(size > 0 && secret.size == 32) }
    private val key = SecretKeySpec(secret, "AES")
    private val rng = SecureRandom()
    private val queue = ArrayBlockingQueue<ByteArray>(WINDOW * 2)
    @Volatile private var closed = false
    private var last = 0L

    fun enqueue(packet: ByteArray) {
        if (!closed && packet.size in HEADER+16..HEADER+16+BLOCK) queue.offer(packet)
    }

    fun cancel() {
        closed = true
        queue.clear()
        queue.offer(ByteArray(0))
    }

    private fun cipher(mode: Int, bytes: ByteArray): Cipher {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(mode, key, GCMParameterSpec(128, bytes, 10, 12))
        c.updateAAD(bytes, 0, 10)
        c.updateAAD(ByteBuffer.allocate(8).putLong(size).array())
        return c
    }

    private fun frame(type: Byte, offset: Long, buffer: ByteArray = ByteArray(0), count: Int = 0): ByteArray {
        val bytes = ByteArray(HEADER + count + 16)
        ByteBuffer.wrap(bytes).put(TAG).put(type).putLong(offset).put(ByteArray(12).also(rng::nextBytes))
        cipher(Cipher.ENCRYPT_MODE, bytes).doFinal(buffer, 0, count, bytes, HEADER)
        return bytes
    }

    private data class Message(val type: Byte, val offset: Long, val data: ByteArray)

    private fun deadline(ms: Long) = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(ms)

    private fun next(until: Long, pollMs: Long? = null): Message? {
        check(!closed)
        val left = until - System.nanoTime()
        check(left > 0)
        val wait = if (pollMs == null) left else minOf(left, TimeUnit.MILLISECONDS.toNanos(pollMs))
        val packet = queue.poll(wait, TimeUnit.NANOSECONDS) ?: return null
        check(!closed && packet.size >= HEADER + 16 && packet[0] == TAG)
        val plain = cipher(Cipher.DECRYPT_MODE, packet).doFinal(packet, HEADER, packet.size - HEADER)
        val offset = ByteBuffer.wrap(packet, 2, 8).long
        check(packet[1] != STOP && offset in 0..size && (offset == size || offset % BLOCK == 0L))
        return Message(packet[1], offset, plain)
    }

    private var waiting = false
    private fun waiting(value: Boolean) {
        if (value == waiting) return
        waiting = value
        recovery(value)
    }

    // Select the family once. A transient Wi-Fi loss must not silently enqueue
    // a large burst on an available Bluetooth connection, or vice versa.
    private var wifi: Boolean? = null
    private var budget = 0
    private var nextBurst = 0L

    // Only the Android document worker calls this. Leave headroom under
    // the 200 frames/second ingress limit for voice, video and mesh control.
    fun paceLocal() {
        if (budget == 0) {
            val delay = nextBurst - System.nanoTime()
            if (nextBurst != 0L && delay > 0) TimeUnit.NANOSECONDS.sleep(delay)
            nextBurst = deadline(90)
            budget = WINDOW
        }
        budget--
    }

    fun accepts(medium: String): Boolean {
        if (!allowed(size, medium)) return false
        val localWifi = medium != "ble" && medium != "l2cap"
        if (wifi == null) wifi = localWifi
        return wifi == localWifi
    }

    private fun report(offset: Long) {
        val now = System.nanoTime()
        if (offset == size || now - last >= 250_000_000L) {
            last = now
            progress(offset)
        }
    }

    fun send(input: InputStream) {
        val ready = requireNotNull(next(deadline(180000)))
        check(ready.type == ACK && ready.offset == 0L)
        val adaptive = repair && ready.data.contentEquals(capability)
        check(adaptive || ready.data.isEmpty())
        val block = ByteArray(BLOCK)
        var offset = 0L
        while (offset < size) {
            // Cache one encrypted window only. Retrying never seeks or reads
            // the source again, including non-seekable Android content URIs.
            val start = offset
            val window = ArrayList<ByteArray>(WINDOW)
            while (window.size < WINDOW && offset < size) {
                check(!closed)
                val count = minOf(size - offset, BLOCK.toLong()).toInt()
                var n = 0
                while (n < count) {
                    val read = input.read(block, n, count - n)
                    check(read > 0)
                    n += read
                }
                if (offset + count == size) check(input.read() == -1)
                window.add(frame(DATA, offset, block, count))
                offset += count
            }
            fun transmit(from: Int) {
                for (i in from until window.size) {
                    check(!closed)
                    if (!emit(window[i])) {
                        check(adaptive)
                        waiting(true)
                        break
                    }
                }
            }
            transmit(0)
            var until = deadline(timeoutMs)
            var requested = start
            while (true) {
                val m = next(until, if (adaptive) retryMs * 2 else null)
                if (m == null) {
                    check(adaptive && System.nanoTime() < until)
                    waiting(true)
                    continue
                }
                check(m.type == ACK || (adaptive && m.type == MISSING))
                check(m.offset <= offset)
                if (m.offset == offset) {
                    check(m.data.isEmpty() && (offset < size || m.type == ACK))
                    break
                }
                check(adaptive)
                if (m.offset < requested) continue
                if (m.type == ACK && !(m.offset == 0L && m.data.contentEquals(capability))) continue
                if (m.offset > requested) {
                    requested = m.offset
                    until = deadline(timeoutMs)
                    report(requested)
                }
                waiting(true)
                transmit(((m.offset - start) / BLOCK).toInt())
            }
            waiting(false)
            report(offset)
        }
        if (adaptive) runCatching { emit(frame(RECEIPT, size)) }
    }

    fun receive(output: OutputStream, commit: () -> Unit = {}) {
        var offset = 0L
        output.use {
            while (offset < size) {
                val end = offset + minOf(size - offset, WINDOW.toLong() * BLOCK)
                val hello = offset == 0L && repair
                val initial = if (hello) frame(ACK, 0, capability, 1) else frame(ACK, offset)
                if (!emit(initial)) {
                    check(repair)
                    waiting(true)
                }
                var until = deadline(timeoutMs)
                while (offset < end) {
                    val m = next(until, if (repair) retryMs else null)
                    if (m == null) {
                        check(repair && System.nanoTime() < until)
                        waiting(true)
                        // A request at a window boundary is also a cumulative
                        // receipt if the previous acknowledgement was lost.
                        emit(if (offset == 0L) initial else frame(MISSING, offset))
                        continue
                    }
                    check(m.type == DATA)
                    if (repair && m.offset != offset) continue
                    check(m.offset == offset && m.data.size.toLong() == minOf(size - offset, BLOCK.toLong()))
                    it.write(m.data)
                    offset += m.data.size
                    until = deadline(timeoutMs)
                    waiting(false)
                }
                if (offset < size) report(offset)
            }
        }
        // A private chat photo also has to be committed to encrypted history.
        commit()
        // The stream is now fully authenticated and closed. Losing a receipt
        // must never remove the user's completed document.
        report(offset)
        runCatching {
            val ack = frame(ACK, offset)
            if (!repair) {
                emit(ack)
            } else {
                repeat(4) {
                    if (closed) return
                    emit(ack)
                    val until = deadline(minOf(750L, retryMs))
                    while (System.nanoTime() < until) {
                        val m = next(until) ?: break
                        if (m.type == RECEIPT && m.offset == size && m.data.isEmpty()) return
                    }
                }
            }
        }
    }

    fun abort() {
        cancel()
        runCatching { emit(frame(STOP, 0)) }
    }
}
