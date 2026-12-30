package io.github.nahida4479.ripplo.bridge

import java.io.ByteArrayOutputStream
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class XftpFileTest {
    @Test fun damagedCopyIsDistinctFromTemporaryReadFailure() {
        val file = File.createTempFile("xftp-verify", ".mxf")
        try {
            val data = ByteArray(72) { it.toByte() }
            val size = data.size.toLong()
            val key = file.outputStream().use { XftpFile.seal(data.inputStream(), it, size) }
            assertTrue(XftpFile.verifiedCopy(file, key, size))
            val bytes = file.readBytes()
            bytes[0] = bytes[0].inc()
            file.writeBytes(bytes)
            assertFalse(XftpFile.verifiedCopy(file, key, size))
            file.writeBytes(bytes.copyOf(bytes.size - 1))
            assertFalse(XftpFile.verifiedCopy(file, key, size))
            check(file.delete())
            assertThrows(java.io.IOException::class.java) {
                XftpFile.verifiedCopy(file, key, size)
            }
        } finally {
            file.delete()
        }
    }

    @Test fun digestAcrossRecordsRequiresCompleteAuthentication() {
        val bytes = ByteArray(XftpFile.BLOCK * 2 + 17) { it.toByte() }
        val size = bytes.size.toLong()
        val out = ByteArrayOutputStream()
        val key = XftpFile.seal(bytes.inputStream(), out, size)
        val wire = out.toByteArray()
        fun read(data: ByteArray) = XftpFile.digest(data.inputStream(), key, size)
        assertArrayEquals(java.security.MessageDigest.getInstance("SHA-256").digest(bytes), read(wire))
        assertTrue(runCatching { read(wire + byteArrayOf(0)) }.isFailure)
        assertTrue(runCatching { read(wire.copyOf(wire.size - 1)) }.isFailure)
        wire[wire.lastIndex] = wire.last().inc()
        assertTrue(runCatching { read(wire) }.isFailure)
    }

    @Test fun freeSpaceIncludesAuthenticationRecordsAndReserve() {
        val size = 262145L
        val required = 262177L + 48L * 1024 * 1024
        check(!XftpFile.hasSpace(required - 1, size))
        check(XftpFile.hasSpace(required, size))
        check(!XftpFile.hasSpace(Long.MAX_VALUE, Long.MAX_VALUE))
    }

    @Test fun privateReceive() {
        val key = ByteArray(32)
        val bytes = ByteArray(XftpFile.BLOCK * 2 + 17) { it.toByte() }
        val out = ByteArrayOutputStream()
        XftpFile.sink(out, bytes.size.toLong(), key).use {
            it.write(bytes, 0, 1)
            it.write(bytes, 1, bytes.size - 1)
        }
        val restored = ByteArrayOutputStream()
        XftpFile.open(out.toByteArray().inputStream(), restored, key, bytes.size.toLong())
        assertArrayEquals(bytes, restored.toByteArray())
        assertThrows(IllegalStateException::class.java) { XftpFile.sink(out, 10, key).close() }
        assertThrows(IllegalArgumentException::class.java) { XftpFile.attachment(File("."), "../attack") }
    }
    @Test fun damagedLastBlockNeverOpensExportDestination() {
        val data = ByteArray(XftpFile.BLOCK + 13) { it.toByte() }
        val size = data.size.toLong()
        val file = File.createTempFile("xftp-test", ".mxf")
        try {
            val key = file.outputStream().use { XftpFile.seal(data.inputStream(), it, size) }
            val copy = ByteArrayOutputStream()
            XftpFile.export(file, key, size) { copy }
            assertArrayEquals(data, copy.toByteArray())
            file.writeBytes(file.readBytes().also { it[it.lastIndex] = (it.last() + 1).toByte() })
            var opened = false
            assertThrows(javax.crypto.AEADBadTagException::class.java) {
                XftpFile.export(file, key, size) { opened = true; ByteArrayOutputStream() }
            }
            assertFalse(opened)
        } finally {
            file.delete()
        }
    }

    @Test fun smallAndPartialRecordsRoundTripWithIndependentKeys() {
        for (size in listOf(1, XftpFile.BLOCK, XftpFile.BLOCK + 37)) {
            val data = ByteArray(size) { it.toByte() }
            val out = ByteArrayOutputStream()
            val key = XftpFile.seal(data.inputStream(), out, size.toLong())
            val stored = out.toByteArray()
            assertEquals(XftpFile.wireSize(size.toLong()), stored.size.toLong())
            val clear = ByteArrayOutputStream()
            XftpFile.open(stored.inputStream(), clear, key, size.toLong())
            assertArrayEquals(data, clear.toByteArray())
            assertFalse(key.contentEquals(XftpFile.seal(data.inputStream(), out, size.toLong())))
        }
    }

    @Test fun rejectsCorruptReorderedAndTruncatedFiles() {
        val n = XftpFile.BLOCK * 2
        val data = ByteArray(n) { (it % 43).toByte() }
        val out = ByteArrayOutputStream()
        val key = XftpFile.seal(data.inputStream(), out, n.toLong())
        val wire = out.toByteArray()
        val half = wire.size / 2
        for (bad in listOf(wire.copyOf(wire.size - 1), wire + 0.toByte(),
            wire.copyOfRange(half, wire.size) + wire.copyOfRange(0, half),
            wire.clone().also { it[1] = (it[1].toInt() xor 1).toByte() })) {
            assertTrue(runCatching { XftpFile.open(bad.inputStream(), null, key, n.toLong()) }.isFailure)
        }
    }

    @Test fun sizeAndPathStayBounded() {
        val root = File("app")
        val dir = "app/mobile-smp/" + "f".repeat(64) + "/files/"
        val name = "a".repeat(32) + ".mxf"
        assertEquals(name, XftpFile.privateFile(root, dir + name).name)
        for (bad in listOf("../$name", "a.txt", "folder/$name", "../../chat.db")) {
            assertTrue(runCatching { XftpFile.privateFile(root, dir + bad) }.isFailure)
        }
        assertTrue(XftpFile.wireSize(XftpFile.MAX) < 1_000_000_000L)
        assertTrue(runCatching { XftpFile.wireSize(XftpFile.MAX+1) }.isFailure)
        assertTrue(runCatching { XftpFile.wireSize(0) }.isFailure)
    }
}
