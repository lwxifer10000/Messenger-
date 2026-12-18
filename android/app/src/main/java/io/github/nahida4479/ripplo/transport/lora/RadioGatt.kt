package io.github.nahida4479.ripplo.transport.lora

import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** One per BluetoothGatt. Android can also report unsolicited MTU changes.
 * Only the expected operation may wake the serialized radio worker. */
internal class RadioGatt {
    enum class Op { CONNECT, MTU, SERVICES, NOTIFY, READ, WRITE }
    class Request(val op: Op) {
        internal val done = CountDownLatch(1)
        internal var status = -1
        internal var bytes: ByteArray? = null
    }

    private var pending: Request? = null
    private var disconnected = false

    @Synchronized fun begin(op: Op): Request {
        if (disconnected) throw IOException("closed")
        check(pending == null)
        return Request(op).also { pending = it }
    }

    // Register before calling Android, which can complete synchronously.
    // A failed start must never leave a phantom operation in pending.
    fun start(op: Op, send: () -> Boolean): Request {
        val request = begin(op)
        try {
            if (!send()) throw IOException("gatt busy")
        } catch (e: SecurityException) {
            close()
            throw IOException("bluetooth permission revoked", e)
        } catch (e: Exception) {
            close()
            throw e
        }
        return request
    }

    @Synchronized fun finish(op: Op, status: Int, bytes: ByteArray? = null) {
        val request = pending ?: return
        if (op != request.op) return
        pending = null
        request.status = status
        request.bytes = bytes
        request.done.countDown()
    }

    @Synchronized fun close() {
        disconnected = true
        pending?.done?.countDown()
        pending = null
    }

    @Synchronized fun ensureOpen() {
        if (disconnected) throw IOException("closed")
    }

    fun await(request: Request, timeoutMs: Long): Int {
        if (timeoutMs <= 0 || !request.done.await(timeoutMs, TimeUnit.MILLISECONDS)) {
            close()
            throw IOException("gatt timeout")
        }
        ensureOpen()
        return request.status
    }
}
