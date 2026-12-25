package io.github.nahida4479.ripplo.mesh

import org.junit.Assert.*
import org.junit.Test

class PersistentInboxPolicyTest {
    @Test fun stalledServiceBacksOffAfterTwoRepairs() {
        assertEquals(listOf(90000L, 90000L, 300000L, 900000L, 900000L),
            (0..4).map { PersistentInboxPolicy.watchDelay(it) })
    }

    @Test fun onlyDetachedAuthenticatedServiceCanBootstrap() {
        val identity = ByteArray(16) { 5 }
        for (flags in 0 until 32) {
            assertEquals(flags == 29, PersistentInboxPolicy.canBootstrap(
                flags and 1 != 0, flags and 2 != 0, flags and 4 != 0,
                flags and 8 != 0, flags and 16 != 0, identity, identity.copyOf()))
        }
        for (invalid in listOf(null, ByteArray(0), ByteArray(16))) {
            assertFalse(PersistentInboxPolicy.canBootstrap(true, false, true, true, true, invalid, identity))
            assertFalse(PersistentInboxPolicy.canBootstrap(true, false, true, true, true, identity, invalid))
        }
    }

    @Test fun liveMeshRetriesFailedInboxAfterFastBudget() {
        assertEquals(300000L, PersistentInboxPolicy.inboxRetry(4, true, true, true))
        assertEquals(128000L, PersistentInboxPolicy.inboxRetry(3, true, true, true))
        assertNull(PersistentInboxPolicy.inboxRetry(4, false, true, true))
        assertNull(PersistentInboxPolicy.inboxRetry(4, true, false, true))
        assertEquals(300000L, PersistentInboxPolicy.inboxRetry(4, true, true, false))
    }

    @Test fun coldStartupGetsBoundedDelayedRetries() {
        var attempt = 0
        for (delay in listOf(2000L, 8000L, 32000L, 128000L, 300000L, 600000L)) {
            assertEquals(delay, PersistentInboxPolicy.inboxRetry(attempt, true, true, false))
            assertNull(PersistentInboxPolicy.inboxRetry(attempt, false, true, false))
            assertNull(PersistentInboxPolicy.inboxRetry(attempt, true, false, false))
            attempt = PersistentInboxPolicy.nextAttempt(attempt)
        }
        assertNull(PersistentInboxPolicy.inboxRetry(attempt, true, true, false))
        assertEquals(300000L, PersistentInboxPolicy.inboxRetry(attempt, true, true, true))
    }

    @Test fun coldResumeRequiresOriginalCiphertextAndAuthenticatedIdentity() {
        val id = ByteArray(16) { 7 }
        val pending = PersistentInboxPolicy.binding("previous", id)
        check(PersistentInboxPolicy.matches("previous", pending, id.copyOf()))
        check(!PersistentInboxPolicy.matches("previous", pending, ByteArray(16)))
        check(!PersistentInboxPolicy.matches("different", pending, id))
        check(!PersistentInboxPolicy.matches("previous", null, ByteArray(0)))
        check(PersistentInboxPolicy.matches("previous", null, id))
    }

    @Test fun transientStartupFailuresHaveABoundedRetryBudget() {
        assertEquals(listOf(2000L, 8000L, 32000L, 128000L, null),
            (0..4).map { PersistentInboxPolicy.retryDelay(it, true, true) })
        assertNull(PersistentInboxPolicy.retryDelay(0, false, true))
        assertNull(PersistentInboxPolicy.retryDelay(0, true, false))
    }

    @Test fun bootRequiresSavedIdentityAndBackgroundOptIn() {
        for (tag in listOf(null,""," ","sealed")) {
            for (enabled in listOf(true,false)) {
                assertEquals(enabled && tag == "sealed",
                    PersistentInboxPolicy.resume(enabled,tag))
            }
        }
    }

    @Test fun noEngineRetentionAfterOptOutOrWithoutServiceAndSession() {
        for (mask in 0..15) {
            assertEquals(mask == 15, PersistentInboxPolicy.retain(
                mask and 1 != 0, mask and 2 != 0, mask and 4 != 0, mask and 8 != 0))
        }
    }
}
