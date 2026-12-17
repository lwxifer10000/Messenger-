package io.github.nahida4479.ripplo.mesh

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Test

class FileRecoveryTest {
    private val key = ByteArray(32).also(java.security.SecureRandom()::nextBytes)
    private val block = DirectFile.BLOCK
    private val data = ByteArray(block * 26 + 137) { (it * 31 + it / 257).toByte() }
    private val size = data.size.toLong()
    private fun offset(bytes: ByteArray) = ByteBuffer.wrap(bytes, 2, 8).long

    private fun copy(
        legacy: Boolean = false,
        send: (ByteArray, DirectFile) -> Boolean = { b, r -> r.enqueue(b);true },
        reply: (ByteArray, DirectFile) -> Boolean = { b, s -> s.enqueue(b);true }
    ): Int {
        lateinit var sender: DirectFile
        lateinit var receiver: DirectFile
        val attempts = AtomicInteger()
        val out = ByteArrayOutputStream()
        val input = object:ByteArrayInputStream(data) {
            override fun reset() = error("no rewind")
        }
        val onRecovery: (Boolean) -> Unit = { if(it) attempts.incrementAndGet() }
        sender = DirectFile("n",size,key,{ send(it, receiver) },{},true,onRecovery,45,1500)
        receiver = DirectFile("n",size,key,{ reply(it, sender) },{},!legacy,onRecovery,45,1500)
        val sink = FutureTask<Unit> { try { receiver.receive(out) } catch(e: Exception){ receiver.abort();throw e } }
        Thread(sink).apply { isDaemon=true;start() }
        try {
            sender.send(input)
            sink.get(2, TimeUnit.SECONDS)
            assertArrayEquals(data,out.toByteArray())
            assertEquals(0,input.available())
            return attempts.get()
        } finally { receiver.cancel();sender.cancel() }
    }

    @Test fun lostMiddleAndLastPacketsAreRepairedWithoutRewinding() {
        val missing = mutableSetOf(block * 4L, block * 26L)
        val offsets = mutableListOf<Long>()
        val count = copy(send={ bytes,r ->
            if(bytes[1].toInt()==1) offsets.add(offset(bytes))
            if(!missing.remove(offset(bytes))) r.enqueue(bytes)
            true
        })
        assertTrue(count>=2)
        assertTrue(missing.isEmpty())
        assertEquals(1,offsets.count{it==0L})
        assertEquals(2,offsets.count{it==4L*block})
    }

    @Test fun duplicatesAndReorderingDoNotChangeOutput() {
        var delayed: ByteArray? = null
        copy(send={ bytes,r ->
            if(offset(bytes)==block.toLong() && delayed==null) delayed=bytes
            else {
                r.enqueue(bytes)
                if(offset(bytes)==block*2L) r.enqueue(requireNotNull(delayed))
                if(offset(bytes)==block*3L) r.enqueue(bytes)
            }
            true
        })
    }

    @Test fun lostReadyWindowAndFinalReceipts() {
        val missing = mutableSetOf(0L,block*12L,size)
        copy(reply={ bytes,s ->
            if (!missing.remove(offset(bytes))) s.enqueue(bytes)
            true
        })
        assertTrue(missing.isEmpty())
    }

    @Test fun shortLinkOutageDoesNotRestartTheDocument() {
        var lost=3
        val count = copy(send={ b,r ->
            if(offset(b)>=3L*block && lost>0){lost--;false}
            else { r.enqueue(b);true }
        })
        assertTrue(count>0)
        assertEquals(0,lost)
    }

    @Test fun closedFileSurvivesAllFinalReceiptFailures() {
        val one=byteArrayOf(91)
        val out=ByteArrayOutputStream()
        lateinit var source: DirectFile
        lateinit var sink: DirectFile
        sink=DirectFile("n",1,key,{ b ->
            if(offset(b)==1L) throw IOException("offline")
            source.enqueue(b);true
        },{},true,{},20,240)
        source=DirectFile("n",1,key,{ b->sink.enqueue(b);true },{},true,{},20,240)
        val task=FutureTask<Unit>{sink.receive(out)}
        Thread(task).apply{isDaemon=true;start()}
        assertTrue(runCatching { source.send(ByteArrayInputStream(one)) }.isFailure)
        task.get(1,TimeUnit.SECONDS)
        assertArrayEquals(one,out.toByteArray())
    }

    @Test fun noProgressExpiresAndCancelWakesReader() {
        val lost=DirectFile("n",1,key,{false},{},true,{},15,130)
        assertTrue(runCatching {lost.receive(ByteArrayOutputStream())}.isFailure)
        val idle=DirectFile("n",1,key,{true},{},true)
        val waiting=FutureTask<Boolean>{ runCatching {idle.receive(ByteArrayOutputStream())}.isFailure }
        Thread(waiting).apply {isDaemon=true;start()}
        idle.cancel()
        assertTrue(waiting.get(1, TimeUnit.SECONDS))
    }

    @Test fun preservesOldWireFormatWithOlderReceiver() {
        assertEquals(0,copy(legacy=true))
    }

    @Test fun retriesKeepTheFirstLinkFamily() {
        val wifi=DirectFile("n",size,key,{true},{})
        assertFalse(wifi.accepts("lora"))
        assertTrue(wifi.accepts("lan"))
        assertFalse(wifi.accepts("ble"))
        assertTrue(wifi.accepts("wifi-direct"))
        val bt=DirectFile("n",size,key,{true},{})
        assertTrue(bt.accepts("l2cap"))
        assertFalse(bt.accepts("lan"))
        assertTrue(bt.accepts("ble"))
    }
}
