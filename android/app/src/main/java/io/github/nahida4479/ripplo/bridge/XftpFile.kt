package io.github.nahida4479.ripplo.bridge

import java.io.DataInputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

// A private, opaque file for the SimpleX client. File metadata and the fresh
// key travel together in the Signal-sealed caption. Each record authenticates
// its length context and position, including the final partial record.
internal object XftpFile {
    const val MAX = 999_900_000L
    const val BLOCK = 262144
    const val PART = 512L * 1024 * 1024
    const val MAX_PARTS = 16
    const val MAX_TOTAL = PART * MAX_PARTS

    // A single sequential provider descriptor, including non-seekable URIs.
    // The worker never reopens or skips a source to find a later part.
    class Parts(private val total: Long) : java.io.Closeable {
        @Volatile private var source: InputStream? = null
        @Volatile private var closed = false
        private var position = 0L

        fun sealNext(offset: Long, size: Long, target: OutputStream, open: () -> InputStream): ByteArray {
            check(!closed && position == offset)
            require(offset >= 0 && size in 1..MAX && size <= total - offset)
            val input = source ?: open().also { source = it }
            try {
                check(!closed)
                val last = size == total - offset
                val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
                transform(input, target, key, size, true, last)
                check(!closed)
                position += size
                if (last) close()
                return key
            } catch (e: Exception) {
                close()
                throw e
            }
        }

        override fun close() {
            closed = true
            runCatching { source?.close() }
            source = null
        }
    }

    data class Piece(val file: File, val key: ByteArray, val size: Long)

    fun exportParts(parts: List<Piece>, total: Long, destination: () -> OutputStream) {
        require(parts.size in 2..MAX_PARTS && total in 1..MAX_TOTAL)
        require(parts.map { it.file }.distinct().size == parts.size)
        require(parts.all { it.size in 1..MAX } && parts.sumOf { it.size } == total)
        // Do not open the public destination until every part authenticates.
        for (part in parts) check(verifiedCopy(part.file, part.key, part.size))
        destination().use { out ->
            for (part in parts) {
                part.file.inputStream().use { open(it, out, part.key, part.size) }
            }
        }
    }

    fun wireSize(size: Long): Long {
        require(size in 1..MAX)
        return size + 16 * ((size + BLOCK - 1) / BLOCK)
    }

    fun hasSpace(available: Long, size: Long): Boolean =
        size in 1..MAX && available >= wireSize(size) + 48L * 1024 * 1024

    fun hasPartsSpace(available: Long, size: Long): Boolean {
        if (size <= MAX || size > MAX_TOTAL) return false
        // Every part is retained as encrypted chat history. Keep one
        // additional part free for SDK upload staging as well.
        var needed = wireSize(PART) + 48L * 1024 * 1024
        var left = size
        while (left > 0) {
            needed += wireSize(minOf(PART, left))
            left -= PART
        }
        return available >= needed
    }

    fun privateFile(files: File, path: String): File {
        val root = File(files, "mobile-smp").canonicalFile
        val file = File(path).canonicalFile
        val relative = file.relativeTo(root).invariantSeparatorsPath
        require(Regex("[a-f0-9]{64}/files/[a-f0-9]{32}\\.mxf").matches(relative))
        return file
    }

    fun attachment(root: File, id: String): File {
        require(Regex("[a-f0-9]{32}").matches(id))
        return File(File(root, "received"), "$id.mxf")
    }

    // Same authenticated records as seal(), but never stage the original in plaintext.
    fun sink(target: OutputStream, size: Long, key: ByteArray): OutputStream {
        require(size in 1..MAX && key.size == 32)
        val secret = SecretKeySpec(key, "AES")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        return object : OutputStream() {
            private val buffer = ByteArray(BLOCK)
            private var used = 0
            private var remaining = size
            private var record = 0
            override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)
            override fun write(bytes: ByteArray, off: Int, len: Int) {
                require(len >= 0 && len <= remaining && off >= 0 && off <= bytes.size - len)
                var pos = off
                while (pos < off + len) {
                    val count = minOf(BLOCK - used, off + len - pos)
                    bytes.copyInto(buffer, used, pos, pos + count)
                    pos += count
                    used += count
                    remaining -= count
                    if (used == BLOCK || remaining == 0L) {
                        val nonce = ByteBuffer.allocate(12).putLong(size).putInt(record++).array()
                        cipher.init(Cipher.ENCRYPT_MODE, secret, GCMParameterSpec(128, nonce))
                        target.write(cipher.doFinal(buffer, 0, used))
                        used = 0
                    }
                }
            }
            override fun close() {
                buffer.fill(0)
                target.close()
                check(remaining == 0L && used == 0)
            }
        }
    }

    fun seal(source: InputStream, target: OutputStream, size: Long): ByteArray {
        val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
        transform(source, target, key, size, true)
        return key
    }

    fun open(source: InputStream, target: OutputStream?, key: ByteArray, size: Long) =
        transform(source, target, key, size, false)

    // A storage or provider error is still retryable. Only a completed
    // copy with the wrong length or failed authentication is invalid.
    fun verifiedCopy(file: File, key: ByteArray, size: Long): Boolean {
        require(size in 1..MAX && key.size == 32)
        return file.inputStream().use { input ->
            if (input.channel.size() != wireSize(size)) return@use false
            try {
                open(input, null, key, size)
                true
            } catch (_: javax.crypto.BadPaddingException) {
                false
            }
        }
    }

    // Re-check the stored file before opening the public destination.
    // Rewind the same descriptor and authenticate each block again on export.
    // A digest is released only after every record and EOF authenticate.
    fun digest(source: InputStream, key: ByteArray, size: Long): ByteArray {
        val hash = java.security.MessageDigest.getInstance("SHA-256")
        open(source, object : OutputStream() {
            override fun write(b: Int) = hash.update(b.toByte())
            override fun write(b: ByteArray, off: Int, len: Int) = hash.update(b, off, len)
        }, key, size)
        return hash.digest()
    }

    fun export(file: File, key: ByteArray, size: Long, destination: () -> OutputStream) {
        file.inputStream().use { input ->
            open(input, null, key, size)
            input.channel.position(0)
            destination().use { out -> open(input, out, key, size) }
        }
    }

    private fun transform(source: InputStream, target: OutputStream?, key: ByteArray, size: Long, seal: Boolean,
                          checkEnd: Boolean = true) {
        require(key.size == 32 && size in 1..MAX)
        val input = DataInputStream(source)
        val secret = SecretKeySpec(key, "AES")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val buffer = ByteArray(BLOCK + 16)
        var remaining = size
        var record = 0
        while (remaining > 0) {
            val n = minOf(remaining, BLOCK.toLong()).toInt()
            val length = if (seal) n else n + 16
            input.readFully(buffer, 0, length)
            val nonce = ByteBuffer.allocate(12).putLong(size).putInt(record++).array()
            cipher.init(if (seal) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE, secret, GCMParameterSpec(128, nonce))
            val block = cipher.doFinal(buffer, 0, length)
            target?.write(block)
            remaining -= n
        }
        if (checkEnd) require(input.read() == -1)
    }
}
