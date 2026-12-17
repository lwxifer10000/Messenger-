package io.github.nahida4479.ripplo.mesh

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class DirectFileTest {
    @Test fun noCrossingToRadioOrCellular() {
        for (m in listOf("wifi-direct","wifi-aware","lan")) assertTrue(DirectFile.allowed(4_295_000_000L,m))
        for (m in listOf("ble","l2cap")) {
            assertTrue(DirectFile.allowed(2_000_000_000,m))
            assertFalse(DirectFile.allowed(2_000_000_001,m))
        }
        for (m in listOf("lora","mqtt","smp","mobile","")) assertFalse(DirectFile.allowed(123,m))
    }

    private fun copy(input: InputStream, output: OutputStream, size: Long, corrupt: Boolean = false, commit: () -> Unit = {}) {
        lateinit var sender: DirectFile
        lateinit var receiver: DirectFile
        val key = ByteArray(32).also(java.security.SecureRandom()::nextBytes)
        var sent = 0L
        sender = DirectFile("peer",size,key,{
            check(it.size + Packet.HEADER <= Packet.MAX_PACKET)
            if (corrupt) it[it.lastIndex] = (it.last().toInt() xor 1).toByte()
            receiver.enqueue(it)
            true
        }, { sent = it })
        receiver = DirectFile("peer",size,key,{ sender.enqueue(it);true },{})
        val task = FutureTask<Unit> { try { receiver.receive(output,commit) } catch (e: Exception) { receiver.abort(); throw e } }
        Thread(task).apply { isDaemon=true;start() }
        try {
            sender.send(input)
            task.get(5, TimeUnit.SECONDS)
            assertEquals(size,sent)
        } finally { receiver.cancel() }
    }

    @Test fun authenticatedStreamWithShortFinalBlock() {
        val data = ByteArray(DirectFile.BLOCK * 26 + 3) { it.toByte() }
        val out = ByteArrayOutputStream()
        copy(ByteArrayInputStream(data),out,data.size.toLong())
        assertArrayEquals(data,out.toByteArray())
    }

    @Test fun noReceiptUntilChatStorageSucceeds() {
        val out = ByteArrayOutputStream()
        var attempted = false
        val attempt = runCatching {
            copy(ByteArrayInputStream(ByteArray(31)), out, 31) {
                attempted = out.size() == 31
                throw java.io.IOException("storage full")
            }
        }
        assertTrue(attempted)
        assertTrue(attempt.isFailure)
    }

    @Test fun rejectsTamperingAndLengthMismatch() {
        for (size in listOf(100L,101L,99L)) {
            val out=ByteArrayOutputStream()
            assertTrue(runCatching { copy(ByteArrayInputStream(ByteArray(100)),out,size,size==100L) }.isFailure)
            assertEquals(0,out.size())
        }
    }

    @Test fun streamsBeyondSignedIntWithoutFileAllocation() {
        val size = 2_147_483_719L
        val src = MessageDigest.getInstance("SHA-256")
        val dst = MessageDigest.getInstance("SHA-256")
        val input = object: InputStream() {
            var count = 0L
            override fun read() = -1
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                java.util.Arrays.fill(b,off,off+len,(count++ % 251).toByte())
                src.update(b,off,len)
                return len
            }
        }
        val output = object: OutputStream() {
            var bytes = 0L
            override fun write(n: Int) = error("expected bulk write")
            override fun write(b: ByteArray, off: Int, len: Int) {
                bytes += len
                dst.update(b,off,len)
            }
        }
        copy(input,output,size)
        assertEquals(size,output.bytes)
        assertArrayEquals(src.digest(),dst.digest())
    }
}
