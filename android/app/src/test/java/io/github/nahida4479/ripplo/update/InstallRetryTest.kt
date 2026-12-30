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
