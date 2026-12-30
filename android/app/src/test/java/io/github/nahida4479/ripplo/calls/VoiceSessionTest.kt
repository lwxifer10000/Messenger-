package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class VoiceSessionTest {
    @Test fun returningFromWebRtcRestoresTheLastWorkingMicrophoneProfile() {
        val attempts = mutableListOf<Boolean>()
        var releases = 0
        var rawRequired = true
        val input = VoiceInput({ raw ->
            attempts.add(raw)
            if (raw != rawRequired) throw IllegalStateException("profile unavailable")
        }, { releases++ })
        input.start(raw = false)
        assertEquals(listOf(false, true), attempts)
        attempts.clear()
        input.start()
        assertEquals(listOf(true), attempts)
        // A USB or Bluetooth device change can reverse the preferred source.
        rawRequired = false
        attempts.clear()
        input.start()
        input.start()
        assertEquals(listOf(true, false, false), attempts)
        assertEquals(2, releases)
    }

    @Test fun microphoneDenialAndAnExplicitSourceNeverTriggerAnAlternate() {
        val attempts = mutableListOf<Boolean>()
        val input = VoiceInput({ raw ->
            attempts.add(raw)
            if (raw) throw IllegalStateException()
            throw SecurityException()
        }, { fail("unexpected retry") })
        try {
            input.start(raw = false)
            fail("permission failure was swallowed")
        } catch (_: SecurityException) {}
        try {
            input.start(raw = true, allowAlternate = false)
            fail("input failure was swallowed")
        } catch (_: IllegalStateException) {}
        assertEquals(listOf(false, true), attempts)
    }

    @Test fun failedHandoverTriesEachSourceAtMostOnce() {
        val attempts = mutableListOf<Boolean>()
        var releases = 0
        val input = VoiceInput({ raw ->
            attempts.add(raw)
            throw IllegalStateException()
        }, { releases++ })
        try {
            input.start()
            fail("input failure was swallowed")
        } catch (_: IllegalStateException) {}
        assertEquals(listOf(false, true), attempts)
        assertEquals(1, releases)
    }

    @Test fun cameraConsentNeverTransfersToAnotherCall() {
        val session = VoiceSession()
        session.register("first") {}
        assertFalse(session.keepsCamera())
        assertFalse(session.allowCamera("unknown", true))
        assertTrue(session.allowCamera("first", true))
        assertTrue(session.keepsCamera())
        session.hangUp("first")
        session.register("second") {}
        assertFalse(session.keepsCamera())
        assertFalse(session.allowCamera("first", true))
        assertTrue(session.allowCamera("second", true))
        assertTrue(session.allowCamera("second", false))
        assertFalse(session.keepsCamera())
    }

    @Test fun pipCloseKeepsOnlyExistingVoiceAndCleansUpOnce() {
        val session = VoiceSession()
        var released = 0
        var ended = 0
        session.pictureInPicture()
        assertFalse(session.keepsVoice())
        session.register("live") { ended++ }
        assertFalse(session.retainHost { released++ })
        session.pictureInPicture()
        assertTrue(session.keepsVoice())
        assertTrue(session.retainHost { released++ })
        assertFalse(session.retainHost { released++ })
        session.hangUp("old")
        assertTrue(session.keepsVoice())
        assertEquals(0, ended)
        session.hangUp("live")
        session.hangUp("live")
        assertEquals(1, ended)
        assertEquals(1, released)
        session.register("next") {}
        assertFalse(session.keepsVoice())
    }

    @Test fun returningFromPipGivesOwnershipBackToActivity() {
        val session = VoiceSession()
        session.register("live") {}
        session.pictureInPicture()
        assertTrue(session.retainHost { fail("activity already owns engine") })
        session.returned()
        assertFalse(session.keepsVoice())
        assertTrue(session.owns("live"))
        assertTrue(session.release("live"))
    }

    @Test fun oldNotificationCannotEndAnotherCall() {
        val session = VoiceSession()
        var ended = 0
        session.register("first") { ended++ }
        assertTrue(session.release("first"))
        session.register("second") { ended++ }
        session.hangUp("first")
        session.hangUp(null)
        assertFalse(session.release("first"))
        assertTrue(session.owns("second"))
        assertEquals(0, ended)
        session.hangUp("second")
        session.hangUp("second")
        assertFalse(session.owns("second"))
        assertEquals(1, ended)
    }

    @Test fun normalCloseDoesNotSendHangupTwice() {
        val session = VoiceSession()
        session.register("token") { fail("unexpected end") }
        assertTrue(session.release("token"))
        session.hangUp("token")
        assertFalse(session.release("token"))
    }

    @Test fun startupUsesOneFastBatchThenRebuffersAfterUnderrun() {
        val audio = VoicePlayout()
        assertEquals(1920, audio.primeFrames)
        assertFalse(audio.ready(960))
        assertTrue(audio.ready(960))
        assertTrue(VoicePlayout().ready(2880))
        audio.underrun()
        assertFalse(audio.ready(3840))
        assertTrue(audio.ready(960))
    }

    @Test fun mixerRoundingCannotPreventTheFirstSound() {
        for (start in listOf(1920, 2880, 5760, 11520, 11521, 12288, 16384)) {
            val cap = VoicePlayout.limit(start)
            var waiting = 0L
            while (waiting < start) {
                assertTrue(VoicePlayout.fits(waiting, 960, cap))
                waiting += 960
            }
            assertFalse(VoicePlayout.fits(cap.toLong(), 960, cap))
        }
        assertTrue(VoicePlayout.BUFFER_FRAMES >= 4800)
    }

    @Test fun latencyLimitIncludesTheNextFrame() {
        assertTrue(VoicePlayout.fits(11 * 960L, 960))
        assertFalse(VoicePlayout.fits(12 * 960L, 960))
        assertFalse(VoicePlayout.fits(0L, 48000))
        assertFalse(VoicePlayout.fits(0L, 0))
    }
}
