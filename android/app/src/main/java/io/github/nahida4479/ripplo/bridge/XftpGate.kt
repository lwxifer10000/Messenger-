package io.github.nahida4479.ripplo.bridge

import java.io.FilterInputStream
import java.io.InputStream
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** One gate per document token. No waits on the UI or SimpleX threads. */
internal class XftpGate {
    private val lock = ReentrantLock()
    private val changed = lock.newCondition()
    private var paused = false
    private var cancelled = false

    fun pause(value: Boolean) = lock.withLock {
        paused = value
        if (!paused) changed.signalAll()
    }

    fun cancel() = lock.withLock {
        cancelled = true
        changed.signalAll()
    }

    fun checkpoint() = lock.withLock {
        while (!cancelled && paused) changed.await()
        check(!cancelled)
    }

    fun wrap(input: InputStream) = object : FilterInputStream(input) {
        override fun read(): Int {
            checkpoint()
            return super.read()
        }

        override fun read(bytes: ByteArray, off: Int, len: Int): Int {
            checkpoint()
            return super.read(bytes, off, len)
        }

        override fun skip(count: Long): Long {
            checkpoint()
            return super.skip(minOf(count, XftpFile.BLOCK.toLong()))
        }
    }
}
