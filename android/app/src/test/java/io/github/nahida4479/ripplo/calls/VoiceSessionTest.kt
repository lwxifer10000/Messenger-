package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class VoiceSessionTest {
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

    @Test fun startupUsesOneBatchThenRebuffersAfterUnderrun() {
        val audio = VoicePlayout()
        assertFalse(audio.ready(960))
        assertFalse(audio.ready(960))
        assertTrue(audio.ready(960))
        audio.underrun()
        assertFalse(audio.ready(3840))
        assertTrue(audio.ready(960))
    }

    @Test fun mixerRoundingCannotPreventTheFirstSound() {
        for (start in listOf(2880, 5760, 11520, 11521, 12288, 16384)) {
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
