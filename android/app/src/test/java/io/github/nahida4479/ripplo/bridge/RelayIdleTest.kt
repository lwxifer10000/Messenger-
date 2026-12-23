package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.assertEquals
import org.junit.Test

class RelayIdleTest {
    @Test fun visibilityAndMedia() {
        for (flags in 0..127) {
            fun flag(mask: Int) = (flags and mask) != 0
            val action = RelayIdle.decide(flag(1), flag(2), flag(4), flag(8), flag(16), flag(32), flag(64))
            val expected = when {
                flag(1) -> RelayIdle.KEEP
                (flags and 56) != 0 -> RelayIdle.RECHECK
                !flag(4) || flag(2) -> RelayIdle.SERVICE_ONLY
                flag(64) -> RelayIdle.SUSPEND
                else -> RelayIdle.GRACE
            }
            assertEquals(expected, action)
        }
    }
}
