package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.*
import org.junit.Test

class WindowPrivacyTest {
    @Test fun manualShieldSurvivesLockAndRecoveryChanges() {
        val flags = WindowPrivacy()
        flags.shield = true
        flags.lock = true
        flags.applyRecovery(true) { assertTrue(it) }
        flags.lock = false
        flags.applyRecovery(false) { assertTrue(it) }
        assertTrue(flags.secure)
        flags.shield = false
        assertFalse(flags.secure)
    }

    @Test fun overlappingWindowProtectionsAreIndependent() {
        val state = WindowPrivacy()
        assertFalse(state.secure)
        state.recovery = true
        assertTrue(state.secure)
        state.lock = true
        state.recovery = false
        assertTrue(state.secure)
        state.recovery = true
        state.lock = false
        assertTrue(state.secure)
        state.recovery = false
        assertFalse(state.secure)
    }

    @Test fun recoveryRequiresSuccessfulWindowUpdate() {
        val state = WindowPrivacy()
        assertThrows(IllegalStateException::class.java) {
            state.applyRecovery(true) { error("window detached") }
        }
        assertFalse(state.recovery)
        state.applyRecovery(true) {
            assertTrue(it)
            assertFalse(state.recovery)
        }
        assertTrue(state.recovery)
        state.lock = true
        state.applyRecovery(false) { assertTrue(it) }
        assertFalse(state.recovery)
        assertTrue(state.secure)
    }

    @Test fun noClipboardRemovalBeforeExpiryOrAfterReplacement() {
        val state = WindowPrivacy()
        assertFalse(state.expired(900000))
        state.copied("one", 0)
        assertFalse(state.expired(59999))
        state.copied("two", 40000)
        assertFalse(state.expired(60000))
        assertTrue(state.expired(100000))
        assertTrue(state.owns("two"))
        assertFalse(state.owns("other-copy"))
        state.forget()
        assertFalse(state.expired(120000))
    }
}
