package io.github.nahida4479.ripplo

import org.junit.Assert.*
import org.junit.Test

class MobileDeviceTest {
    private val touch = "android.hardware.touchscreen"

    @Test fun noSimOrCameraRequired() {
        assertTrue(MobileDevice.supported(setOf(touch)::contains))
        assertTrue(MobileDevice.supported(setOf(touch, "android.hardware.telephony")::contains))
    }

    @Test fun rejectOtherDeviceTypesEvenWithTouch() {
        assertFalse(MobileDevice.supported { false })
        for (type in listOf("automotive", "watch", "television", "pc", "embedded", "xr")) {
            assertFalse(MobileDevice.supported(setOf(touch, "android.hardware.type.$type")::contains))
        }
        assertFalse(MobileDevice.supported(setOf(touch, "android.software.leanback")::contains))
    }
}
