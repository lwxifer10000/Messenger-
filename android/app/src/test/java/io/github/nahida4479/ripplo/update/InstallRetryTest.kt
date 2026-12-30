package io.github.nahida4479.ripplo.update

import android.content.pm.PackageInstaller
import org.junit.Assert.*
import org.junit.Test

class InstallRetryTest {
    private val now = 1_800_000_000_000L
    private val tag = "v0.66.228"
    private val hour = InstallRetry.HOUR

    @Test fun installationIsPendingUntilTheMatchingFinalResultArrives() {
        val pending = InstallRetry().submitted(tag, 81, now)
        assertFalse(pending.eligible(tag, now + 30 * hour, true))
        assertFalse(pending.eligible("v0.66.229", now + hour, true))
        assertSame(pending, pending.result(82, PackageInstaller.STATUS_FAILURE, now))
        assertFalse(pending.eligible(tag, now + 23 * hour, false))
        assertTrue(pending.eligible(tag, now + 24 * hour, false))
        val success = pending.result(81, PackageInstaller.STATUS_SUCCESS, now)
        assertFalse(success.eligible(tag, now + 500 * hour, false))
        assertTrue(success.eligible("v0.66.229", now, false))
    }

    @Test fun onlyOldWritableReservationsAreAbandoned() {
        val pending = InstallRetry().submitted(tag, 81, now)
        assertFalse(pending.staleReservation(now + 23 * hour, false))
        assertTrue(pending.staleReservation(now + 24 * hour, false))
        assertFalse(pending.staleReservation(now + 48 * hour, true))
        val prompt = pending.result(81, PackageInstaller.STATUS_PENDING_USER_ACTION, now)
        assertFalse(prompt.staleReservation(now + 48 * hour, false))
        val unavailable = prompt.result(81, PackageInstaller.STATUS_FAILURE_BLOCKED, now)
        assertEquals(-1, unavailable.session)
        assertFalse(unavailable.eligible(tag, now + 500 * hour, false))
        assertTrue(unavailable.eligible("v0.66.229", now, false))
    }

    @Test fun recoverOnlyExpiredInactiveOwnedInstallsAndRespectUserChoice() {
        val pending = InstallRetry().submitted(tag, 81, now)
        val prompt = pending.result(81, PackageInstaller.STATUS_PENDING_USER_ACTION, now)
        fun check(s: InstallRetry, hours: Int, present: Boolean = true, active: Boolean = false,
                  ours: Boolean = true, staged: Boolean = false, committed: Boolean = true) =
            s.recovery(now + hours * hour, present, ours, active, staged, committed)
        assertEquals(InstallRetry.Recovery.WAIT, check(pending, 47))
        assertEquals(InstallRetry.Recovery.RETRY, check(pending, 48))
        assertEquals(InstallRetry.Recovery.WAIT, check(pending, 100, active = true))
        assertEquals(InstallRetry.Recovery.WAIT, check(pending, 100, ours = false))
        assertEquals(InstallRetry.Recovery.WAIT, check(pending, 100, staged = true))
        assertEquals(InstallRetry.Recovery.RETRY, check(pending, 24, committed = false))
        assertEquals(InstallRetry.Recovery.RETRY, check(pending, 24, present = false))
        assertEquals(InstallRetry.Recovery.MANUAL, check(prompt, 48))
        assertEquals(InstallRetry.Recovery.MANUAL, check(prompt, 24, present = false))
        assertEquals(InstallRetry.Recovery.FREE, check(InstallRetry(), 0))
    }

    @Test fun lostManualResultRequiresBothAndroidViewsToAgree() {
        val pending = InstallRetry(session = 77, changed = now, awaitingUser = true)
        val expiry = now + InstallRetry.MANUAL_WAIT
        assertFalse(pending.missingManual(expiry - 1, absent = true, listed = false))
        assertFalse(pending.missingManual(expiry, absent = true, listed = true))
        assertFalse(pending.missingManual(expiry, absent = false, listed = false))
        assertTrue(pending.missingManual(expiry, absent = true, listed = false))
    }

    @Test fun aBlockedPromptKeepsItsGuardAndNeverRevivesAutomaticInstallation() {
        val blocked = InstallRetry().submitted(tag, 81, now).copy(stopped = true, awaitingUser = true)
        assertSame(blocked, blocked.result(81, PackageInstaller.STATUS_PENDING_USER_ACTION, now))
        assertSame(blocked, blocked.result(82, PackageInstaller.STATUS_FAILURE, now))
        assertEquals(InstallRetry.Recovery.WAIT, blocked.recovery(now, true, true, true, false, true))
        assertEquals(InstallRetry.Recovery.MANUAL, blocked.recovery(now, false, false, false, false, false))
        val finished = blocked.result(81, PackageInstaller.STATUS_FAILURE, now)
        assertEquals(-1, finished.session)
        assertFalse(finished.eligible(tag, now + 500 * hour, false))
        assertTrue(finished.eligible("v0.66.230", now, false))
    }

    @Test fun rejectionOrWaitingForConfirmationNeverRepeatsThePrompt() {
        val pending = InstallRetry().submitted(tag, 12, now)
            .result(12, PackageInstaller.STATUS_PENDING_USER_ACTION, now)
        assertFalse(pending.eligible(tag, now + 500 * hour, false))
        for (status in listOf(PackageInstaller.STATUS_FAILURE_ABORTED,
            PackageInstaller.STATUS_FAILURE_INVALID, PackageInstaller.STATUS_FAILURE_BLOCKED)) {
            val rejected = pending.result(12, status, now)
            assertFalse(rejected.eligible(tag, now + 500 * hour, false))
            assertTrue(rejected.eligible("v0.66.229", now, false))
        }
    }

    @Test fun transientFailuresHaveABoundedRateAndRecoverAfterCooldown() {
        var state = InstallRetry()
        for (delay in listOf(6, 24, 168, 6)) {
            state = state.submitted(tag, 10, now).result(10, PackageInstaller.STATUS_FAILURE_STORAGE, now)
            assertFalse(state.eligible(tag, now + delay * hour - 1, false))
            assertTrue(state.eligible(tag, now + delay * hour, false))
            assertTrue(state.eligible("v0.66.229", now, false))
        }
        assertEquals(1, state.failed("v0.66.229", now).failures)
    }
}
