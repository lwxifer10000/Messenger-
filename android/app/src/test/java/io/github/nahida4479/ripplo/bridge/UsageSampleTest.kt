package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.*
import org.junit.Test

class UsageSampleTest {
    private val base = UsageSample(7, 1000, 100, 220, 100, 200, 80)

    @Test fun sampledBatteryRangesExpireAndNeverBecomeAnAppDrainEstimate() {
        val buckets = mutableMapOf<Long, Int>()
        val now = 500L
        assertFalse(UsageHistory.add(buckets, now, -1))
        assertNull(UsageHistory.range(buckets, now, UsageHistory.DAY))
        for (i in 0..500) UsageHistory.add(buckets, i.toLong(), if (i <= 452) 2 else 50)
        assertEquals(UsageHistory.WEEK, buckets.size)
        assertTrue(UsageHistory.add(buckets, now, 89))
        assertTrue(UsageHistory.add(buckets, now, 40))
        assertFalse(UsageHistory.add(buckets, now, 70))
        assertArrayEquals(intArrayOf(40, 89, 48), UsageHistory.range(buckets, now, UsageHistory.DAY))
        assertArrayEquals(intArrayOf(2, 89, 336), UsageHistory.range(buckets, now, UsageHistory.WEEK))
        assertNull(UsageHistory.range(buckets, now + 336, UsageHistory.WEEK))
        UsageHistory.add(buckets, 1, 21)
        assertEquals(setOf(1L), buckets.keys)
    }

    @Test fun batteryAndProcessUsageAreIndependent() {
        val sample = base.copy(elapsed = 61000, rx = 125, tx = 300, cpu = 720, level = 85)
        val data = sample.report(base)
        assertEquals(60L, data.getLong("seconds"))
        assertEquals(25L, data.getLong("rx"))
        assertEquals(100L, data.getLong("tx"))
        assertEquals(500L, data.getLong("cpuMs"))
        assertEquals(80, data.getInt("initial"))
        assertEquals(85, data.getInt("level"))
        assertFalse(sample.copy(start = 5000).report(base).has("cpuMs"))
        assertFalse(sample.copy(rx = -1).report(base).has("rx"))
        assertFalse(sample.copy(level = -1).report(base).has("level"))
    }

    @Test fun countersCannotCrossBootOrResetBoundaries() {
        assertFalse(base.copy(boot = 8).validAfter(base))
        assertFalse(base.copy(elapsed = 1).validAfter(base))
        assertFalse(base.copy(tx = 1).validAfter(base))
        assertFalse(base.copy(boot = -1, start = 200).validAfter(base.copy(boot = -1)))
        assertEquals(0L, base.report(base).getLong("seconds"))
    }
}
