package io.github.nahida4479.ripplo.transport.lora

import java.io.IOException
import java.security.SecureRandom
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

/** One user-confirmed transaction on the explicitly selected local USB/BLE radio.
 * No channel data or session passkey is passed through the Flutter bridge. */
internal class ChannelEditor(private val timeoutMs: Long = 6000) {
    private val random = SecureRandom()
    private fun id() = (random.nextInt().toLong() and 0xffffffffL).coerceAtLeast(1)
    private class Pending(val self: Long, val request: Long) {
        val result = ArrayBlockingQueue<ByteArray>(1)
    }
    @Volatile private var pending: Pending? = null

    fun receive(m: LoraProto.InPacket) {
        val req = pending ?: return
        if (!m.viaMqtt && m.port == LoraProto.PORT_ADMIN && m.requestId == req.request &&
            m.from == req.self && m.to == req.self) req.result.offer(m.payload)
    }

    private fun read(radio: LoraRadio, self: Long, index: Int): ByteArray {
        val req = Pending(self, id())
        pending = req
        try {
            radio.write(LoraProto.readChannel(self, req.request, index))
            return req.result.poll(timeoutMs, TimeUnit.MILLISECONDS) ?: throw IOException("timeout")
        } finally {
            pending = null
        }
    }

    fun edit(radio: LoraRadio, self: Long, original: LoraProto.InChannel,
             name: String, stopUplink: Boolean, current: () -> Boolean,
             commit: (LoraProto.InChannel) -> Boolean): String {
        var wrote = false
        try {
            require(current() && radio.link in setOf("ble", "usb") && self in 1 until LoraProto.BROADCAST)
            require(original.role == 2 && original.index in 1..7)
            val reply = read(radio, self, original.index)
            val updated = LoraProto.reviseSecondary(reply, original, name, stopUplink)
            val packet = LoraProto.writeChannel(self, id(), updated, LoraProto.passkey(reply))
            require(current())
            wrote = true
            radio.write(packet)
            // Some firmwares restart after a change. Never report success from a write or ACK alone.
            Thread.sleep(400)
            require(current())
            val saved = LoraProto.channelReply(read(radio, self, original.index))
            if (saved.contentEquals(updated) && current() && commit(LoraProto.channelInfo(saved))) return "verified"
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        } catch (_: IOException) {
            // The link can close between the write and read-back.
        } catch (_: IllegalArgumentException) {
            // A stale or incomplete configuration must never be written back.
        }
        return if (wrote) "unverified" else "unchanged"
    }
}
