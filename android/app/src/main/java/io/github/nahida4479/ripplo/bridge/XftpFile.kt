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
    fun wireSize(size: Long): Long {
        require(size in 1..MAX)
        return size + 16 * ((size + BLOCK - 1) / BLOCK)
    }

    fun privateFile(files: File, path: String): File {
        val root = File(files, "mobile-smp").canonicalFile
        val file = File(path).canonicalFile
        val relative = file.relativeTo(root).invariantSeparatorsPath
        require(Regex("[a-f0-9]{64}/files/[a-f0-9]{32}\\.mxf").matches(relative))
        return file
    }

    fun seal(source: InputStream, target: OutputStream, size: Long): ByteArray {
        val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
        transform(source, target, key, size, true)
        return key
    }

    fun open(source: InputStream, target: OutputStream?, key: ByteArray, size: Long) =
        transform(source, target, key, size, false)

    // Re-check the stored file before opening the public destination.
    // Rewind the same descriptor and authenticate each block again on export.
    fun export(file: File, key: ByteArray, size: Long, destination: () -> OutputStream) {
        file.inputStream().use { input ->
            open(input, null, key, size)
            input.channel.position(0)
            destination().use { out -> open(input, out, key, size) }
        }
    }

    private fun transform(source: InputStream, target: OutputStream?, key: ByteArray, size: Long, seal: Boolean) {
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
        require(input.read() == -1)
    }
}
