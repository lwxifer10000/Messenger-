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
    private val progress: (Long) -> Unit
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

    private fun frame(type: Byte, offset: Long, buffer: ByteArray = ByteArray(0), count: Int = 0) {
        val bytes = ByteArray(HEADER + count + 16)
        ByteBuffer.wrap(bytes).put(TAG).put(type).putLong(offset).put(ByteArray(12).also(rng::nextBytes))
        cipher(Cipher.ENCRYPT_MODE, bytes).doFinal(buffer, 0, count, bytes, HEADER)
        check(emit(bytes))
    }

    private fun next(type: Byte, offset: Long, seconds: Long = 65): ByteArray {
        val packet = requireNotNull(queue.poll(seconds, TimeUnit.SECONDS))
        check(!closed && packet.size >= HEADER + 16)
        val plain = cipher(Cipher.DECRYPT_MODE, packet).doFinal(packet, HEADER, packet.size - HEADER)
        check(packet[0] == TAG && packet[1] == type && ByteBuffer.wrap(packet, 2, 8).long == offset)
        return plain
    }

    private fun report(offset: Long) {
        val now = System.nanoTime()
        if (offset == size || now - last >= 250_000_000L) {
            last = now
            progress(offset)
        }
    }

    fun send(input: InputStream) {
        check(next(ACK, 0, 180).isEmpty())
        val block = ByteArray(BLOCK)
        var offset = 0L
        while (offset < size) {
            for (i in 0 until WINDOW) {
                if (offset == size) break
                check(!closed)
                val count = minOf(size - offset, BLOCK.toLong()).toInt()
                var n = 0
                while (n < count) {
                    val read = input.read(block, n, count - n)
                    check(read > 0)
                    n += read
                }
                if (offset + count == size) check(input.read() == -1)
                frame(DATA, offset, block, count)
                offset += count
            }
            check(next(ACK, offset).isEmpty())
            report(offset)
        }
    }

    fun receive(output: OutputStream) {
        var offset = 0L
        output.use {
            while (offset < size) {
                frame(ACK, offset)
                for (i in 0 until WINDOW) {
                    if (offset == size) break
                    val block = next(DATA, offset)
                    check(block.size.toLong() == minOf(size - offset, BLOCK.toLong()))
                    it.write(block)
                    offset += block.size
                }
                if (offset < size) report(offset)
            }
        }
        // Never acknowledge the last byte before the provider has closed.
        frame(ACK, offset)
        report(offset)
    }

    fun abort() {
        cancel()
        runCatching { frame(STOP, 0) }
    }
}
