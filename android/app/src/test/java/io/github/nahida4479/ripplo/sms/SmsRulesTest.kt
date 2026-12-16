package io.github.nahida4479.ripplo.sms

import org.junit.Assert.*
import org.junit.Test

class SmsRulesTest {
    @Test fun activeSimIsRequired() {
        assertTrue(SmsRules.allowedSim(12, listOf(7, 12), 7))
        assertFalse(SmsRules.allowedSim(12, listOf(7), 12))
        assertFalse(SmsRules.allowedSim(7, emptyList(), 7))
        assertFalse(SmsRules.allowedSim(-1, null, -1))
    }

    @Test fun noPhonePermissionAllowsOnlyCurrentDefault() {
        assertTrue(SmsRules.allowedSim(5, null, 5))
        assertFalse(SmsRules.allowedSim(6, null, 5))
        assertFalse(SmsRules.allowedSim(5, null, -1))
    }

    @Test fun multipartReassemblesOnlyOneOrigin() {
        assertEquals("Ana" to "Salut, țară!", SmsRules.join(listOf("Ana" to "Salut, ", "Ana" to "țară!")))
        assertNull(SmsRules.join(listOf("1" to "a", "2" to "b")))
        assertNull(SmsRules.join(emptyList()))
    }

    @Test fun callbacksMayRepeatAndArriveInAnyOrder() {
        var state = "000"
        for (index in listOf(2, 0, 0, 2)) state = SmsRules.progress(state, index, true)
        assertEquals("101", state)
        assertEquals("111", SmsRules.progress(state, 1, true))
        assertEquals("101", SmsRules.progress(state, 3, true))
        assertEquals("101", SmsRules.progress(state, -1, false))
    }

    @Test fun failedSegmentCannotBeReportedAsASuccess() {
        val state = SmsRules.progress("010", 2, false)
        assertEquals("failed", state)
        assertEquals("failed", SmsRules.progress(state, 0, true))
    }

    @Test fun textIsBoundedAndPreservesUnicode() {
        assertTrue(SmsRules.validText("Îți scriu\n+ &? 🚌"))
        assertTrue(SmsRules.validText("a".repeat(1000)))
        assertFalse(SmsRules.validText("a".repeat(1001)))
        assertFalse(SmsRules.validText(" \n "))
        assertFalse(SmsRules.validText("x\u0000y"))
    }
}
