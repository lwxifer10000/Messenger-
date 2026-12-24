package io.github.nahida4479.ripplo.mesh

import org.junit.Assert.*
import org.junit.Test

class IdleProfileTest {
    @Test fun saverDoesNotEquateAnotherVisibleAppWithMessenger() {
        val mode = PowerPolicy.SAVER
        assertFalse(PowerPolicy.interactive(mode, true, false, false, false))
        assertTrue(PowerPolicy.interactive(mode, true, true, false, false))
        assertTrue(PowerPolicy.interactive(mode, true, false, true, false))
        assertTrue(PowerPolicy.interactive(mode, true, false, false, true))
        assertTrue(PowerPolicy.interactive(PowerPolicy.ALWAYS, true, false, false, false))
    }

    @Test fun balancedReleasesIdleLocksButKeepsForegroundAndTransfersActive() {
        val mode = PowerPolicy.BALANCED
        assertFalse(PowerPolicy.interactive(mode, true, false, false, false))
        assertTrue(PowerPolicy.interactive(mode, true, true, false, false))
        assertTrue(PowerPolicy.interactive(mode, true, false, true, false))
        assertTrue(PowerPolicy.interactive(mode, true, false, false, true))
    }

    @Test fun onlyKeepAuthenticatedResumeForSameIdentity() {
        val tag = ByteArray(16)
        assertTrue(PersistentInboxPolicy.keepPrevious(true, tag, tag.copyOf()))
        assertFalse(PersistentInboxPolicy.keepPrevious(false, tag, tag))
        assertFalse(PersistentInboxPolicy.keepPrevious(true, null, tag))
        assertFalse(PersistentInboxPolicy.keepPrevious(true, tag, ByteArray(16) { 1 }))
    }

    @Test fun onlyIdleOnBatteryUsesReducedRates() {
        assertEquals(IdleProfile.NORMAL, IdleProfile.choose(PowerPolicy.ALWAYS, false, false))
        assertEquals(IdleProfile.NORMAL, IdleProfile.choose(PowerPolicy.SAVER, false, true))
        assertEquals(IdleProfile.NORMAL, IdleProfile.choose(PowerPolicy.BALANCED, true, false))
        assertEquals(IdleProfile.BALANCED, IdleProfile.choose(PowerPolicy.BALANCED, false, false))
        assertEquals(IdleProfile.SAVER, IdleProfile.choose(PowerPolicy.SAVER, false, false))
    }

    @Test fun responsiveLinksOverOneHour() {
        for (profile in IdleProfile.values()) {
            fun count(medium: String) = (1..720).count { profile.pingDue(medium, it) }
            assertEquals(if (profile == IdleProfile.NORMAL) 720 else 360, count("lan"))
            assertEquals(count("lan"), count("wifi-direct"))
            assertEquals(240, count("ble"))
            assertEquals(0, count("lora"))
        }
    }

    @Test fun discoverySharesOneDeadlineAcrossTickAndProbe() {
        fun scans(profile: IdleProfile): Int {
            val gate = WifiDiscovery()
            gate.mark(0)
            var total = 0
            for (tick in 1..720) {
                if (gate.reserve(tick * 5000L, profile, false)) total++
                if (tick % 24 == 0 && gate.reserve(tick * 5000L, profile, true)) total++
            }
            return total
        }
        assertEquals(20, scans(IdleProfile.BALANCED))
        assertEquals(6, scans(IdleProfile.SAVER))
    }

    @Test fun manualScanResetsDeadlineAndWakeUsesNormalGap() {
        val gate = WifiDiscovery()
        assertTrue(gate.reserve(0, IdleProfile.SAVER, false))
        gate.mark(599000)
        assertFalse(gate.reserve(600000, IdleProfile.SAVER, false))
        assertFalse(gate.reserve(600000, IdleProfile.NORMAL, true))
        assertTrue(gate.reserve(607000, IdleProfile.NORMAL, true))
        assertFalse(gate.reserve(607001, IdleProfile.NORMAL, false))
    }
}
