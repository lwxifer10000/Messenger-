package io.github.nahida4479.ripplo.transport

import java.io.Closeable
import java.io.IOException

/** Only a successfully opened link takes ownership of the socket. */
internal inline fun <S : Closeable, T> S.handoff(open: (S) -> T): T {
    try {
        return open(this)
    } catch (failure: Throwable) {
        try {
            close()
        } catch (cleanup: Exception) {
            failure.addSuppressed(cleanup)
        }
        throw failure
    }
}

/** Run on the transport's dedicated accept thread. Stop by closing its server. */
internal fun <S : Closeable> acceptPeers(
    active: () -> Boolean,
    accept: () -> S,
    report: (String) -> Unit,
    pause: (Long) -> Unit = Thread::sleep,
    open: (S) -> Unit,
) {
    var delay = 100L
    while (active() && !Thread.currentThread().isInterrupted) {
        try {
            val peer = accept()
            if (!active()) {
                peer.close()
                return
            }
            peer.handoff(open)
            delay = 100L
        } catch (e: Exception) {
            if (e is InterruptedException) {
                Thread.currentThread().interrupt()
                return
            }
            if (!active()) return
            // No addresses, peer names or exception messages in diagnostics.
            report("link admission failed: ${e.javaClass.simpleName}")
            if (e is SecurityException) return
            if (e !is IOException && e !is RuntimeException) throw e
            try {
                pause(delay)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return
            }
            delay = minOf(delay * 2, 5000L)
        }
    }
}
