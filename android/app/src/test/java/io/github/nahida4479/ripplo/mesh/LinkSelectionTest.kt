package io.github.nahida4479.ripplo.mesh

import org.junit.Assert.*
import org.junit.Test

class LinkSelectionTest {
    private class Path(override val medium: String, override var kbps: Long) : LocalPath {
        override var lastRx = 0L
        fun heard(seconds: Long) { lastRx = seconds * 1_000_000_000L }
    }

    private val choice = LinkSelection()
    private val wifi = Path("lan", 20000)
    private val ble = Path("ble", 50)

    private fun best(seconds: Long, vararg paths: Path): Path {
        val list = paths.toMutableList()
        choice.order(list, seconds * 1_000_000_000L)
        return list.first()
    }

    @Test fun silentWifiYieldsEvenBetweenBlePings() {
        assertSame(wifi, best(0, ble, wifi))
        assertSame(wifi, best(12, ble, wifi))
        assertSame(ble, best(13, wifi, ble))
        ble.heard(15)
        assertSame(ble, best(30, wifi, ble))
    }

    @Test fun recoveryNeedsTimeAndNewTraffic() {
        assertSame(ble, best(0, ble))
        wifi.heard(1)
        assertSame(ble, best(1, wifi, ble))
        assertSame(ble, best(7, wifi, ble))
        wifi.heard(8)
        assertSame(wifi, best(8, wifi, ble))
        assertSame(ble, best(9, ble))
    }

    @Test fun lostPrimaryNeverWaitsForPromotion() {
        assertSame(ble, best(0, ble))
        assertSame(ble, best(1, wifi, ble))
        assertSame(wifi, best(2, wifi))
    }

    @Test fun similarBandwidthDoesNotOscillate() {
        val direct = Path("wifi-direct", 21000)
        assertSame(wifi, best(0, wifi))
        for (t in 1L..20L) {
            direct.heard(t)
            wifi.heard(t)
            assertSame(wifi, best(t, direct, wifi))
        }
        direct.kbps = 30000
        assertSame(wifi, best(21, direct, wifi))
        direct.heard(26)
        assertSame(direct, best(26, direct, wifi))
    }

    @Test fun replacementCannotInheritPromotionTime() {
        assertSame(ble, best(0, ble))
        assertSame(ble, best(1, ble, wifi))
        val replacement = Path("lan", 20000)
        replacement.heard(8)
        assertSame(ble, best(8, replacement, ble))
        replacement.heard(14)
        assertSame(replacement, best(14, replacement, ble))
    }
}
