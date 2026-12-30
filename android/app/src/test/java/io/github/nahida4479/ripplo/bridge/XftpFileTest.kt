package io.github.nahida4479.ripplo.bridge

import java.io.ByteArrayOutputStream
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class XftpFileTest {
    @Test fun gatePausesAndCancelsReadsWithoutLosingPosition() {
        val executor = java.util.concurrent.Executors.newSingleThreadExecutor()
        val gate = XftpGate()
        val data = gate.wrap(byteArrayOf(21, 22, 23).inputStream())
        val ms = java.util.concurrent.TimeUnit.MILLISECONDS
        try {
            assertEquals(21, data.read())
            gate.pause(true)
            val entered = java.util.concurrent.CountDownLatch(1)
            val pending = executor.submit<Int> { entered.countDown(); data.read() }
            assertTrue(entered.await(3000, ms))
            assertThrows(java.util.concurrent.TimeoutException::class.java) { pending.get(30, ms) }
            gate.pause(false)
            assertEquals(22, pending.get(3000, ms).toInt())
            gate.pause(true)
            val blocked = executor.submit<Long> { data.skip(1) }
            gate.cancel()
            val error = assertThrows(java.util.concurrent.ExecutionException::class.java) { blocked.get(3000, ms) }
            assertTrue(error.cause is IllegalStateException)
        } finally {
            gate.cancel()
            data.close()
            executor.shutdownNow()
        }
    }

    @Test fun slicerLimitsTheStagingReservationToOneBlock() {
        val block = XftpFile.SLICE
        val total = XftpFile.MAX_TOTAL
        assertEquals(128L, total / block)
        val available = XftpFile.wireSize(block) * 2 + 48L * 1024 * 1024
        assertTrue(XftpFile.hasPartsSpace(available, total, total - block, block))
        assertFalse(XftpFile.hasPartsSpace(available - 1, total, total - block, block))
        assertFalse(XftpFile.hasPartsSpace(available, total, total - block))
        assertFalse(XftpFile.hasPartsSpace(available, total, total - 1, block))
        assertFalse(XftpFile.hasPartsSpace(available, total, total - block, 0))
    }

    @Test fun resumedSourceStartsAtVerifiedBoundaryEvenOnPipes() {
        val content = ByteArray(XftpFile.BLOCK + 29) { it.toByte() }
        val step = (XftpFile.BLOCK / 2).toLong()
        val size = content.size.toLong()
        val hashes = XftpFile.fingerprints(content.inputStream(), size, step)
        assertEquals(96, hashes.size)
        val changed = content.copyOf().also { it[1] = (it[1].toInt() xor 4).toByte() }
        assertFalse(hashes.contentEquals(XftpFile.fingerprints(changed.inputStream(), size, step)))
        val pipe = object : java.io.ByteArrayInputStream(content) {
            override fun skip(n: Long) = 0L
        }
        val source = XftpFile.Parts(size, step, hashes, step)
        val restored = ByteArrayOutputStream()
        var opens = 0
        for ((offset, length) in listOf(step to step, step * 2 to 29L)) {
            val out = ByteArrayOutputStream()
            val key = source.sealNext(offset, length, out) { opens++; pipe }
            XftpFile.open(out.toByteArray().inputStream(), restored, key, length)
        }
        assertEquals(1, opens)
        assertArrayEquals(content.copyOfRange(step.toInt(), content.size), restored.toByteArray())
    }

    @Test fun changedSourceAfterReselectionNeverCommits() {
        val bytes = ByteArray(9)
        val hashes = XftpFile.fingerprints(bytes.inputStream(), 9, 4)
        bytes[5] = 1
        val folder = java.nio.file.Files.createTempDirectory("xftp-verify").toFile()
        try {
            val file = File(folder, "sealed.mxf")
            val source = XftpFile.Parts(9, 4, hashes, 4)
            assertThrows(IllegalStateException::class.java) {
                XftpFile.stage(file) { output ->
                    source.sealNext(4, 4, output) { bytes.inputStream() }
                }
            }
            assertTrue(folder.listFiles().orEmpty().isEmpty())
            assertThrows(IllegalArgumentException::class.java) {
                XftpFile.Parts(9, 2, hashes, 4)
            }
            assertThrows(java.io.EOFException::class.java) {
                XftpFile.fingerprints(bytes.inputStream(), 10, 4)
            }
            assertThrows(IllegalArgumentException::class.java) {
                XftpFile.fingerprints(bytes.inputStream(), 8, 4)
            }
            assertThrows(IllegalStateException::class.java) {
                XftpFile.fingerprints(bytes.inputStream(), 9, 4) { false }
            }
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test fun startupCleansInterruptedStagingOnlyAndReservesOnlyRemainingBytes() {
        val files = java.nio.file.Files.createTempDirectory("xftp-clean").toFile()
        try {
            val dir = File(files, "mobile-smp/${"a".repeat(64)}/files").also { it.mkdirs() }
            val stored = File(dir, "${"b".repeat(32)}.mxf")
            val previous = File(dir, stored.name + ".partial229").also { it.writeText("interrupted") }
            val other = File(dir, "user.partial229").also { it.writeText("other") }
            stored.writeText("keep")
            XftpFile.cleanStaging(files)
            assertFalse(previous.exists())
            assertEquals("keep", stored.readText())
            assertEquals("other", other.readText())
            val active = File(dir, "${"c".repeat(32)}.mxf")
            XftpFile.stage(active) { out ->
                out.write(42)
                XftpFile.cleanStaging(files)
                ByteArray(32)
            }
            assertArrayEquals(byteArrayOf(42), active.readBytes())
            val total = 2 * XftpFile.PART + 1
            val space = 2 * XftpFile.wireSize(1) + 48L * 1024 * 1024
            assertTrue(XftpFile.hasPartsSpace(space, total, total - 1))
            assertFalse(XftpFile.hasPartsSpace(space, total, 0))
            assertFalse(XftpFile.hasPartsSpace(space, total, total - 2))
        } finally {
            files.deleteRecursively()
        }
    }

    @Test fun nonSeekableSourceIsReadOnceAndAuthenticatedBeforeJoining() {
        val content = ByteArray(XftpFile.BLOCK * 2 + 35) { (it * 127).toByte() }
        var opens = 0
        var closes = 0
        val stream = object : java.io.ByteArrayInputStream(content) {
            override fun close() { closes++; super.close() }
            override fun skip(n: Long): Long = error("no seeking")
        }
        val source = XftpFile.Parts(content.size.toLong())
        val folder = java.nio.file.Files.createTempDirectory("xftp-parts").toFile()
        try {
            var offset = 0L
            val parts = listOf(XftpFile.BLOCK + 13, XftpFile.BLOCK, 22).map {
                val file = File(folder, "$offset.mxf")
                val key = file.outputStream().use { out ->
                    source.sealNext(offset, it.toLong(), out) { opens++; stream }
                }
                offset += it
                XftpFile.Piece(file, key, it.toLong())
            }
            assertEquals(1, opens)
            assertEquals(1, closes)
            assertFalse(parts.first().key.contentEquals(parts.last().key))
            val output = ByteArrayOutputStream()
            XftpFile.exportParts(parts, offset) { output }
            assertArrayEquals(content, output.toByteArray())
            assertThrows(IllegalArgumentException::class.java) {
                XftpFile.exportParts(parts + parts.last(), offset + 22) { error("duplicate part") }
            }
            assertThrows(IllegalArgumentException::class.java) {
                XftpFile.exportParts(parts, offset - 1) { error("wrong size") }
            }
            val damaged = parts.last().file
            damaged.writeBytes(damaged.readBytes().also { it[1] = (it[1].toInt() xor 1).toByte() })
            var opened = false
            assertThrows(IllegalStateException::class.java) {
                XftpFile.exportParts(parts, offset) { opened = true; output }
            }
            assertFalse(opened)
        } finally {
            source.close()
            folder.deleteRecursively()
        }
    }

    @Test fun multipartRejectsReplayAndShortOrOverlongProviders() {
        val out = ByteArrayOutputStream()
        val source = XftpFile.Parts(4)
        source.sealNext(0, 2, out) { ByteArray(4).inputStream() }
        assertThrows(IllegalStateException::class.java) {
            source.sealNext(0, 2, out) { error("unexpected reopen") }
        }
        source.close()
        assertThrows(IllegalStateException::class.java) {
            source.sealNext(2, 2, out) { error("cancelled pick") }
        }
        assertThrows(java.io.EOFException::class.java) {
            XftpFile.Parts(4).sealNext(0, 4, out) { ByteArray(3).inputStream() }
        }
        assertThrows(IllegalArgumentException::class.java) {
            XftpFile.Parts(4).sealNext(0, 4, out) { ByteArray(5).inputStream() }
        }
    }

    @Test fun multipartSpaceIncludesEncryptedHistoryAndStaging() {
        val n = 2 * XftpFile.PART + 1
        val required = 3 * XftpFile.wireSize(XftpFile.PART) + XftpFile.wireSize(1) + 48L * 1024 * 1024
        assertTrue(XftpFile.hasPartsSpace(required, n))
        assertFalse(XftpFile.hasPartsSpace(required - 1, n))
        assertFalse(XftpFile.hasPartsSpace(Long.MAX_VALUE, XftpFile.MAX_TOTAL + 1))
        assertFalse(XftpFile.hasPartsSpace(Long.MAX_VALUE, XftpFile.MAX))
    }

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
