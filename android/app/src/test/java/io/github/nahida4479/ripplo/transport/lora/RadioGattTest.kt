package io.github.nahida4479.ripplo.transport.lora

import io.github.nahida4479.ripplo.transport.lora.RadioGatt.Op
import java.io.IOException
import org.junit.Assert.*
import org.junit.Test

class RadioGattTest {
    private val gate = RadioGatt()

    @Test fun onlyTheRequestedOperationMayCompleteTheWait() {
        for (op in Op.values()) {
            val request = gate.begin(op)
            for (other in Op.values()) {
                if (op != other) gate.finish(other, 0, byteArrayOf(8))
            }
            assertEquals(1L, request.done.count)
            gate.finish(op, 15)
            assertEquals(15, gate.await(request, 100))
            assertNull(request.bytes)
        }
    }

    @Test fun lateReadsCannotOverwriteAnAcceptedPacketOrConfirmAWrite() {
        val read = gate.begin(Op.READ)
        gate.finish(Op.READ, 0, byteArrayOf(42))
        gate.finish(Op.READ, 1, byteArrayOf(5))
        assertEquals(0, gate.await(read, 100))
        val write = gate.begin(Op.WRITE)
        gate.finish(Op.READ, 0, byteArrayOf(7))
        assertArrayEquals(byteArrayOf(42), read.bytes)
        assertEquals(1L, write.done.count)
        gate.finish(Op.WRITE, 0)
        assertEquals(0, gate.await(write, 100))
    }

    @Test fun disconnectBetweenStepsCannotBeErasedByTheNextRequest() {
        val connected = gate.begin(Op.CONNECT)
        gate.finish(Op.CONNECT, 0)
        assertEquals(0, gate.await(connected, 100))
        gate.close()
        assertThrows(IOException::class.java) { gate.begin(Op.MTU) }
    }

    @Test fun closingReleasesWaitersAndRejectsLateSuccess() {
        val request = gate.begin(Op.READ)
        gate.close()
        gate.close()
        gate.finish(Op.READ, 0, byteArrayOf(1))
        assertEquals(0L, request.done.count)
        assertNull(request.bytes)
        assertThrows(IOException::class.java) { gate.await(request, 100) }
    }

    @Test fun timeoutDiscardsTheSessionEvenIfTheCallbackEventuallyArrives() {
        val request = gate.begin(Op.SERVICES)
        assertThrows(IOException::class.java) { gate.await(request, 1) }
        gate.finish(Op.SERVICES, 0)
        assertThrows(IOException::class.java) { gate.begin(Op.SERVICES) }
    }

    @Test fun revokedPermissionCannotLeavePendingOperation() {
        val denied = SecurityException("revoked")
        val error = assertThrows(IOException::class.java) {
            gate.start(Op.WRITE) { throw denied }
        }
        assertSame(denied, error.cause)
        gate.finish(Op.WRITE, 0)
        assertThrows(IOException::class.java) { gate.begin(Op.READ) }
    }

    @Test fun rejectedStartRequiresFreshConnection() {
        assertThrows(IOException::class.java) { gate.start(Op.MTU) { false } }
        assertThrows(IOException::class.java) { gate.begin(Op.MTU) }
    }

    @Test fun immediateCompletionIsNotLost() {
        val request = gate.start(Op.READ) {
            gate.finish(Op.READ, 0, byteArrayOf(7))
            true
        }
        assertEquals(0, gate.await(request, 100))
        assertArrayEquals(byteArrayOf(7), request.bytes)
    }
}
