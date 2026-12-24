package io.github.nahida4479.ripplo.transport

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class StartBackoffTest {
    @Test fun missingPermissionSuppressesRadioFlapping() {
        val gate = RadioWake()
        repeat(360) {
            assertTrue(!gate.accept(false, false))
            assertTrue(!gate.accept(true, false, allowed = false))
        }
        assertTrue(gate.accept(true, true, allowed = true))
    }
    @Test fun radioWakeOnlyOnEdgesOrNewPermission() {
        val gate = RadioWake()
        assertTrue(gate.accept(true, false))
        repeat(720) { assertTrue(!gate.accept(true, false)) }
        assertTrue(gate.accept(true, true))
        assertTrue(!gate.accept(false, false))
        assertTrue(gate.accept(true, false))
    }
    @Test fun boundedRetriesAndRecovery() {
        val retry = StartBackoff()
        val attempts = mutableListOf<Int>()
        repeat(721) {
            if (retry.due()) {
                attempts.add(it)
                retry.failed()
            }
        }
        assertEquals(listOf(0, 1, 3, 7, 15, 31, 55), attempts.take(7))
        assertTrue(attempts.size < 36)
        retry.reset()
        assertTrue(retry.due())
        retry.failed()
        assertTrue(retry.due())
    }
}
