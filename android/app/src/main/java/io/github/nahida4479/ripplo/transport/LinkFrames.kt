package io.github.nahida4479.ripplo.transport

import io.github.nahida4479.ripplo.mesh.Packet
import java.nio.ByteBuffer
import java.util.PriorityQueue
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** One writer per link. The byte budget includes the frame being written. */
internal class LinkFrames(private val limit: Long = Link.QUEUE_CAP) {
    private class Frame(val priority: Int, val seq: Long, val bytes: ByteArray) : Comparable<Frame> {
        override fun compareTo(other: Frame): Int =
            if (priority != other.priority) priority.compareTo(other.priority) else seq.compareTo(other.seq)
    }

    private val lock = ReentrantLock()
    private val ready = lock.newCondition()
    private val frames = PriorityQueue<Frame>()
    private var bytes = 0L
    private var seq = 0L
    private var videoQueued = false
    private var closed = false

    fun offer(packet: ByteArray): Boolean = lock.withLock {
        val n = packet.size
        if (closed || bytes + n + 4 > limit) return false
        val bulk = (n > Link.BULK_BYTES && packet[1].toInt() == Packet.DATA) ||
            (n > Packet.HEADER && packet[1].toInt() == Packet.APP &&
                packet[Packet.HEADER] == io.github.nahida4479.ripplo.mesh.DirectFile.TAG)
        // The group payload is encrypted. Treat large group packets as bulk
        // pictures, keeping a single pending frame behind short voice packets.
        val video = n > Packet.HEADER && packet[1].toInt() == Packet.APP &&
            (packet[Packet.HEADER].toInt() == 4 ||
                (packet[Packet.HEADER].toInt() == 7 && n > Packet.HEADER + 1024))
        if (video && videoQueued) return false
        if (video) videoQueued = true
        val frame = ByteBuffer.allocate(n + 4).putInt(n).put(packet).array()
        frames.add(Frame(if (bulk) 2 else if (video) 1 else 0, seq++, frame))
        bytes += frame.size
        ready.signal()
        true
    }

    fun take(): ByteArray? = lock.withLock {
        while (!closed && frames.isEmpty()) ready.await()
        if (closed) null else frames.remove().also { if (it.priority == 1) videoQueued = false }.bytes
    }

    fun written(size: Int) = lock.withLock {
        if (!closed) bytes -= size
    }

    fun close() = lock.withLock {
        closed = true
        frames.clear()
        bytes = 0
        ready.signalAll()
    }
}
