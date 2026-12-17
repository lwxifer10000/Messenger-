package io.github.nahida4479.ripplo.mesh

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** Binds the selected Android document to exactly one reliable data channel.
 * The token is local to this phone and never sent to the remote peer.
 * Only the document worker may wait for a connection, never WebRTC or the UI. */
internal class FilePipe(val token: String, private val file: DirectFile) {
    companion object {
        const val MAX_FRAME = DirectFile.BLOCK + 38
        private val slot = AtomicReference<FilePipe?>()
        fun find(token: String) = slot.get()?.takeIf { it.token == token }
    }

    private val ready = CountDownLatch(1)
    @Volatile private var output: ((ByteArray) -> Boolean)? = null

    fun register(): Boolean = token.matches(Regex("[a-f0-9]{32}")) &&
        file.size in 1..DirectFile.OTHER_MAX && slot.compareAndSet(null, this)

    @Synchronized fun open(send: (ByteArray) -> Boolean) {
        if (slot.get() !== this || output != null) return
        output = send
        ready.countDown()
    }

    fun write(data: ByteArray): Boolean {
        if (!ready.await(40, TimeUnit.SECONDS) || slot.get() !== this) return false
        return output?.invoke(data) == true
    }

    fun read(data: ByteArray) {
        if (slot.get() === this && data.firstOrNull() == DirectFile.TAG &&
            data.size <= MAX_FRAME) file.enqueue(data)
    }

    @Synchronized fun release(cancel: Boolean = false) {
        if (!slot.compareAndSet(this, null)) return
        output = null
        ready.countDown()
        if (cancel) file.cancel()
    }
}
