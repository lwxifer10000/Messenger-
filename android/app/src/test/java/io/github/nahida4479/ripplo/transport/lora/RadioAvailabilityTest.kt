package io.github.nahida4479.ripplo.transport.lora

import org.junit.Assert.*
import org.junit.Test

class RadioAvailabilityTest {
    @Test fun anUnavailablePhoneIsNotASequenceOfFailedStationConnections() {
        for (reason in listOf("bluetooth_off", "ble_permission")) {
            val plan = RadioRecovery()
            repeat(5) { plan.failed(reason, it * 300000L, 0) }
            assertTrue(plan.bluetoothRestored(1205000L, false) { true })
            plan.failed("radio_not_found", 1211000L, 0)
            assertFalse(plan.due(1225999L))
            assertTrue(plan.due(1226000L))
        }
    }

    @Test fun reEnablingBluetoothKeepsThePowerProfile() {
        val plan = RadioRecovery()
        plan.adapt(RadioSearch.SAVER)
        repeat(5) { plan.failed("bluetooth_off", it * 300000L, 0) }
        plan.begin()
        plan.failed("radio_connect_failed", 1500000L, 0)
        assertFalse(plan.due(1589999L))
        assertTrue(plan.due(1590000L))
    }
}
