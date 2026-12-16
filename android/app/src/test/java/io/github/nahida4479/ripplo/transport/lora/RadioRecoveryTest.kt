package io.github.nahida4479.ripplo.transport.lora

import org.junit.Assert.*
import org.junit.Test

class RadioRecoveryTest {
    private val plan = RadioRecovery()
    private fun ticket() = plan.describe(10, 1000).getString("ticket").toLong()

    @Test fun boundedBackoffAndWallClockChanges() {
        var now = 10L
        for (seconds in listOf(15, 30, 60, 120, 300, 300)) {
            plan.failed("radio_not_found", now, 1000)
            val delta = seconds * 1000L
            assertEquals(999999L + delta, plan.describe(now, 999999).getLong("retryAt"))
            now += delta
            assertFalse(plan.due(now - 1))
            assertTrue(plan.due(now))
            plan.begin()
        }
    }

    @Test fun flappingConnectionsKeepCooldownUntilStable() {
        plan.connected(0)
        plan.failed("radio_dropped", 100, 100)
        plan.connected(20000)
        plan.failed("radio_dropped", 21000, 21000)
        assertFalse(plan.due(50999))
        plan.connected(52000)
        val active = plan.describe(53000, 60000)
        assertEquals(59000L, active.getLong("onlineSince"))
        assertEquals(2, active.getInt("drops"))
        assertEquals(0, active.getInt("failures"))
        assertEquals("radio_dropped", active.getString("lastIssue"))
        plan.failed("radio_dropped", 112000, 112000)
        assertTrue(plan.due(127000))
    }

    @Test fun disabledBluetoothAndOccupiedRadioWaitFiveMinutes() {
        for (problem in listOf("ble_permission", "bluetooth_off", "radio_busy")) {
            plan.reset()
            plan.failed(problem, 0, 1000)
            assertFalse(plan.due(299999))
            assertTrue(plan.due(300000))
        }
    }

    @Test fun retryTicketIsSingleUseAndPreservesBackoff() {
        plan.failed("radio_not_found", 0, 0)
        val key = ticket()
        assertTrue(plan.expedite(key))
        assertTrue(plan.due(1))
        assertFalse(plan.expedite(key))
        plan.failed("radio_not_found", 10, 1000)
        assertFalse(plan.expedite(key))
        assertFalse(plan.due(30009))
    }

    @Test fun changingRadioInvalidatesOldTasksAndDiagnostics() {
        val generation = plan.generation
        plan.failed("radio_connect_failed", 1, 2000)
        val key = ticket()
        plan.reset()
        assertNotEquals(generation, plan.generation)
        assertTrue(plan.due(1))
        assertEquals("", plan.describe(1, 2000).getString("lastIssue"))
        plan.failed("radio_not_found", 1, 2000)
        assertFalse(plan.expedite(key))
        assertTrue(plan.due(15001))
    }

    @Test fun automaticLanSearchIsBoundedButManualScansRemainAvailable() {
        val budget = RadioSearchBudget()
        assertTrue(budget.allow(0, false))
        for (now in listOf(15000L, 45000L, 105000L, 225000L)) assertFalse(budget.allow(now, false))
        assertTrue(budget.allow(300000, false))
        assertTrue(budget.allow(315000, true))
        assertFalse(budget.allow(600000, false))
        assertTrue(budget.allow(615000, false))
    }

    private var ready = 0
    private var closes = 0
    private val radio = object : LoraRadio {
        override val id = "usb:test"
        override val link = "usb"
        override val name = "Test"
        override fun write(message: ByteArray) { assertArrayEquals(LoraProto.wantConfig(123), message) }
        override fun close() { closes++ }
    }
    private fun boot() = LoraSession(true, { ready++ }, {}, {}, configId = 123).apply { attach(radio, radio.id) }

    @Test fun requireMatchingCompletionAndNodeIdOnlyOnce() {
        val s = boot()
        try {
            s.onFromRadio(byteArrayOf(56, 123))
            assertFalse(s.ready)
            s.onFromRadio(byteArrayOf(26, 2, 8, 42))
            s.onFromRadio(byteArrayOf(56, 122))
            assertFalse(s.ready)
            repeat(2) { s.onFromRadio(byteArrayOf(56, 123)) }
            s.expireHandshake()
            assertTrue(s.ready)
            assertEquals(1, ready)
            assertFalse(s.timedOut)
        } finally { s.end() }
    }

    @Test fun timeoutClosesOnceAndRejectsLateCompletion() {
        val s = boot()
        s.onFromRadio(byteArrayOf(26, 2, 8, 42))
        s.expireHandshake()
        s.onFromRadio(byteArrayOf(56, 123))
        s.onClosed()
        assertTrue(s.timedOut)
        assertFalse(s.ready)
        assertEquals(0, ready)
        assertEquals(1, closes)
    }
}
