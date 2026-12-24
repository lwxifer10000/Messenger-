package io.github.nahida4479.ripplo.transport

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class StartBackoffTest {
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
