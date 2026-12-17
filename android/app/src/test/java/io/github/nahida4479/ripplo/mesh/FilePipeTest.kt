package io.github.nahida4479.ripplo.mesh

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class FilePipeTest {
    private val id = "ab".repeat(16)
    private fun pipe(size: Long = 1) = FilePipe(id, DirectFile("",size,ByteArray(32),{true},{}))

    @Test fun exclusiveRegistrationAndCap() {
        assertFalse(pipe(2_000_000_001).register())
        val p = pipe(2_000_000_000)
        assertTrue(p.register())
        try {
            assertSame(p, FilePipe.find(id))
            assertNull(FilePipe.find("ac".repeat(16)))
            assertFalse(pipe().register())
        } finally { p.release() }
        assertNull(FilePipe.find(id))
    }

    @Test fun cancelledPipeCannotWriteThroughReplacement() {
        val p = pipe()
        assertTrue(p.register())
        val waiting = FutureTask { p.write(byteArrayOf(6)) }
        Thread(waiting).start()
        p.release(cancel=true)
        val next = pipe()
        assertTrue(next.register())
        try {
            next.open { true }
            assertFalse(waiting.get(2,TimeUnit.SECONDS))
            assertFalse(p.write(byteArrayOf(6)))
            assertTrue(next.write(byteArrayOf(6)))
        } finally { next.release() }
    }

    @Test fun completeStreamAcrossReliableChannel() {
        val data = ByteArray(DirectFile.BLOCK * 25 + 99) { (it % 239).toByte() }
        val key = ByteArray(32).also(java.security.SecureRandom()::nextBytes)
        val out = ByteArrayOutputStream()
        lateinit var p: FilePipe
        val sender = DirectFile("",data.size.toLong(),key,{ p.write(it) },{})
        val receiver = DirectFile("",data.size.toLong(),key,{ p.read(it); true },{})
        p = FilePipe(id,sender)
        assertTrue(p.register())
        val sink = FutureTask<Unit> { receiver.receive(out) }
        try {
            p.open {
                check(it.size <= FilePipe.MAX_FRAME)
                receiver.enqueue(it)
                true
            }
            Thread(sink).apply { isDaemon=true;start() }
            sender.send(ByteArrayInputStream(data))
            sink.get(2,TimeUnit.SECONDS)
            assertArrayEquals(data,out.toByteArray())
        } finally { p.release(cancel=true);receiver.cancel() }
    }
}
