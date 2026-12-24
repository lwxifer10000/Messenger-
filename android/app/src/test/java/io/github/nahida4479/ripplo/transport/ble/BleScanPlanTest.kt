package io.github.nahida4479.ripplo.transport.ble

import org.junit.Assert.*
import org.junit.Test

class BleScanPlanTest {
    private val plan = BleScanPlan()

    @Test fun anOldHitDoesNotRestartEveryNewScanAfterTwentySeconds() {
        plan.start(0, false)
        plan.hit(20000)
        assertFalse(plan.refresh(64999, false, false))
        assertTrue(plan.refresh(65000, false, false))
        plan.start(65000, false)
        assertFalse(plan.refresh(90000, false, false))
        assertTrue(plan.refresh(110000, false, false))
    }

    @Test fun fiveMinuteIdleWindowWithOneInitialHit() {
        fun refreshes(low: Boolean, saver: Boolean): Int {
            plan.start(0, low)
            plan.hit(1000)
            var starts = 0
            for (now in 5000L..300000L step 5000L) {
                if (plan.refresh(now, low, saver)) {
                    starts++
                    plan.start(now, low)
                }
            }
            return starts
        }
        assertEquals(6, refreshes(false, false))
        assertEquals(3, refreshes(true, false))
        assertEquals(1, refreshes(true, true))
    }

    @Test fun powerChangesTakeEffectWithoutWaitingForIdleRefresh() {
        plan.start(0, false)
        assertTrue(plan.refresh(5000, true, false))
        plan.start(5000, true)
        assertTrue(plan.refresh(10000, false, false))
        assertTrue(plan.canRescan(15000))
    }

    @Test fun saverLimitsRestartsWhileVisibilityFlaps() {
        plan.start(0, true)
        val starts = mutableListOf(0L)
        for (i in 1..11) {
            val low = i % 2 == 0
            val now = i * 5000L
            if (plan.refresh(now, low, true)) {
                starts.add(now)
                plan.start(now, low)
            }
        }
        assertEquals(listOf(0L, 15000L, 30000L, 45000L), starts)
    }

    @Test fun saverAlsoLimitsAdvertisingProfileChanges() {
        var last = 0L
        val starts = mutableListOf(0L)
        for (now in 5000L..55000L step 5000L) {
            if (BleScanPlan.advertisingChangeDue(now - last, true)) {
                starts.add(now)
                last = now
            }
        }
        assertEquals(listOf(0L, 15000L, 30000L, 45000L), starts)
        assertTrue(BleScanPlan.advertisingChangeDue(5000, false))
    }

    @Test fun repeatedFailuresBackOffAndAWorkingScanResetsTheDelay() {
        var now = 0L
        for (delay in listOf(8000L, 16000L, 32000L, 60000L, 60000L)) {
            plan.start(now, false)
            plan.failure(now, false)
            plan.failure(now, false)
            assertEquals(delay, plan.delay(now))
            assertFalse(plan.refresh(now + delay - 1, false, false))
            assertTrue(plan.refresh(now + delay, false, false))
            now += delay
        }
        plan.start(now, false)
        plan.hit(now + 100)
        plan.failure(now + 200, false)
        assertEquals(8000L, plan.delay(now + 200))
    }

    @Test fun throttleExtendsAPendingRestartEvenOnScreenChange() {
        plan.start(0, false)
        plan.failure(0, false)
        plan.failure(500, true)
        assertEquals(22500L, plan.delay(8000))
        assertFalse(plan.canRescan(30000))
        assertFalse(plan.refresh(30000, true, true))
        assertTrue(plan.refresh(30500, true, true))
    }

    @Test fun successfulScansStillRefreshAfterFiveMinutesOfHits() {
        plan.start(0, true)
        plan.hit(295000)
        assertFalse(plan.refresh(299999, true, true))
        assertTrue(plan.refresh(300000, true, true))
    }
}
