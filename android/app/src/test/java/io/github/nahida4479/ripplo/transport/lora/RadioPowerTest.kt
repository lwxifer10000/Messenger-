package io.github.nahida4479.ripplo.transport.lora

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class RadioPowerTest {
    private val plan = RadioRecovery()
    private fun ticket() = plan.describe(0,0).getString("ticket").toLong()

    @Test fun followsExistingPowerPolicy() {
        for (screen in listOf(false, true)) for (charging in listOf(false, true)) {
            assertEquals(RadioSearch.NORMAL, RadioSearch.choose("always",screen,charging))
            assertEquals(RadioSearch.SAVER, RadioSearch.choose("saver",screen,charging))
            assertEquals(if (screen || charging) RadioSearch.NORMAL else RadioSearch.QUIET,
                RadioSearch.choose("balanced",screen,charging))
        }
    }

    @Test fun backoffRecalculatesFromTheOriginalFailureAndDoesNotDrift() {
        plan.failed("radio_dropped", 100, 500)
        val key = ticket()
        assertTrue(plan.adapt(RadioSearch.QUIET))
        assertFalse(plan.adapt(RadioSearch.QUIET))
        assertFalse(plan.due(45099))
        assertTrue(plan.due(45100))
        plan.adapt(RadioSearch.SAVER)
        assertFalse(plan.due(90099))
        assertEquals(90100L, plan.describe(5000,5000).getLong("retryAt"))
        plan.adapt(RadioSearch.NORMAL)
        assertTrue(plan.due(15100))
        assertEquals(key,ticket())
    }

    @Test fun saverDoesNotOverrideLongerDelays() {
        plan.adapt(RadioSearch.SAVER)
        for (delay in listOf(90,90,90,120,300,300)) {
            plan.failed("radio_not_found",0,0)
            assertFalse(plan.due(delay * 1000L - 1))
            assertTrue(plan.due(delay * 1000L))
            plan.begin()
        }
        plan.adapt(RadioSearch.NORMAL)
        assertTrue(plan.due(0))
    }

    @Test fun bluetoothChecksAreThrottledAndOnlyBypassBluetoothFailures() {
        var checks = 0
        plan.failed("bluetooth_off",0,0)
        val old = ticket()
        assertFalse(plan.bluetoothRestored(4999,false) { fail(); true })
        assertFalse(plan.bluetoothRestored(5000,false) { checks++; false })
        assertFalse(plan.bluetoothRestored(19999,false) { checks++; true })
        assertTrue(plan.bluetoothRestored(20000,false) { checks++; true })
        assertTrue(plan.due(20000))
        assertFalse(plan.expedite(old))
        assertEquals(2,checks)
        plan.failed("radio_busy",30000,30000)
        assertFalse(plan.bluetoothRestored(40000,true) { fail(); true })
        assertFalse(plan.due(40000))
    }

    @Test fun permissionReturnCanWakeImmediatelyInForeground() {
        plan.failed("ble_permission", 100, 100)
        assertTrue(plan.bluetoothRestored(101,true) { true })
        assertFalse(plan.bluetoothRestored(102,true) { fail(); true })
    }

    @Test fun thirtyMinutePauseIgnoresScreenChangesAndRestoredBluetooth() {
        plan.failed("bluetooth_off", 0, 0)
        val key = ticket()
        assertTrue(plan.pause(key,500))
        assertFalse(plan.expedite(key))
        assertFalse(plan.pause(ticket(),600))
        plan.adapt(RadioSearch.SAVER)
        assertTrue(plan.describe(1000,0).getBoolean("paused"))
        assertFalse(plan.bluetoothRestored(20000,true) { fail(); true })
        assertFalse(plan.due(1800499))
        assertTrue(plan.due(1800500))
        plan.begin()
        assertFalse(plan.describe(1800500,0).getBoolean("paused"))
    }

    @Test fun resumeOnceAndRejectOldTicketsEvenAfterTransportRestart() {
        plan.failed("radio_not_found",0,0)
        assertTrue(plan.pause(ticket(),1))
        val key = ticket()
        assertTrue(plan.expedite(key))
        assertFalse(plan.expedite(key))
        val other = RadioRecovery()
        other.failed("radio_not_found",0,0)
        assertFalse(other.pause(key,1))
        assertFalse(other.expedite(key))
        assertFalse(other.due(100))
    }

    @Test fun reconnectCountsOnlyRecoveredLinksAndResetsOnSelection() {
        plan.failed("radio_not_found",0,0)
        plan.connected(30000)
        assertEquals(0, plan.describe(30000,0).getInt("reconnects"))
        plan.failed("radio_dropped",40000,0)
        plan.failed("radio_not_found",50000,0)
        plan.connected(120000)
        assertEquals(1, plan.describe(120001,0).getInt("reconnects"))
        plan.reset()
        assertEquals(0, plan.describe(0,0).getInt("reconnects"))
    }

    @Test fun revokedPermissionEndsTheSessionAndClosesTheRadioOnce() {
        val closed = CountDownLatch(1)
        var calls = 0
        val radio = object : LoraRadio {
            override val id = "ble:test"
            override val name = "Test"
            override val link = "ble"
            override fun write(message: ByteArray) {
                if (!message.contentEquals(LoraProto.wantConfig(77))) throw SecurityException()
            }
            override fun close() { calls++ }
        }
        val s = LoraSession(true, {}, {}, { closed.countDown() }, configId = 77)
        try {
            s.attach(radio, radio.id)
            s.onFromRadio(byteArrayOf(26,2,8,42))
            s.onFromRadio(byteArrayOf(56,77))
            assertTrue(s.ready)
            assertTrue(s.send(byteArrayOf(1,2,3)))
            assertTrue(closed.await(3,TimeUnit.SECONDS))
            s.onClosed()
            assertFalse(s.ready)
            assertEquals(1,calls)
        } finally { s.end() }
    }

    // Model an unavailable unpaired BLE device with a 6 s search and no
    // Wi-Fi fallback. Count starts on the existing five-second engine tick.
    @Test fun threeMinuteSearchBudget() {
        fun starts(profile: RadioSearch): List<Int> {
            val recovery = RadioRecovery()
            recovery.adapt(profile)
            val attempts = mutableListOf<Int>()
            for (second in 0 until 180 step 5) {
                val now = second * 1000L
                if (!recovery.due(now)) continue
                attempts.add(second)
                recovery.begin()
                recovery.failed("radio_not_found", now + 6000, now + 6000)
            }
            return attempts
        }
        assertEquals(listOf(0,25,65,135), starts(RadioSearch.NORMAL))
        assertEquals(listOf(0,55,110), starts(RadioSearch.QUIET))
        assertEquals(listOf(0,100), starts(RadioSearch.SAVER))
    }
}
