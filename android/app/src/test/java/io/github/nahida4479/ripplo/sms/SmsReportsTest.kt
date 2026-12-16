package io.github.nahida4479.ripplo.sms

import org.junit.Assert.*
import org.junit.Test

class SmsReportsTest {
    @Test fun onlyConfirmedReceiptCounts() {
        assertEquals(true, SmsReports.outcome("3gpp", 0, true))
        assertNull(SmsReports.outcome("3gpp", 0, false))
        for (code in 1..63) assertNull(SmsReports.outcome("3gpp", code, true))
    }

    @Test fun deliveryFailureIsDistinctFromMissingOrTemporaryReports() {
        for (code in 64..127) assertEquals(false, SmsReports.outcome("3gpp", code, true))
        for (code in listOf(-1, 128, 255, 256)) assertNull(SmsReports.outcome("3gpp", code, true))
    }

    @Test fun cdmaUsesBearerDataStatusInsteadOfGsmMask() {
        assertEquals(true, SmsReports.outcome("3gpp2", 2 shl 16, true))
        assertEquals(false, SmsReports.outcome("3gpp2", 0x304 shl 16, true))
        assertNull(SmsReports.outcome("3gpp2", 0x204 shl 16, true))
        assertNull(SmsReports.outcome("3gpp2", 0, true))
        assertNull(SmsReports.outcome("3gpp2", 2 shl 16, false))
    }

    @Test fun unknownFormatsNeverConfirm() {
        for (format in listOf(null, "", "unsupported")) {
            assertNull(SmsReports.outcome(format, 0, true))
        }
    }

    @Test fun staleReportsCannotCompleteNewMessages() {
        val window = 7L * 24 * 60 * 60 * 1000
        assertTrue(SmsReports.current(100, 100 + window))
        assertFalse(SmsReports.current(100, 101 + window))
        assertFalse(SmsReports.current(100, 99))
        assertFalse(SmsReports.current(0, 1))
    }

    @Test fun partialAndDuplicateReceiptsDoNotCompleteMultipartSms() {
        val sent = SmsRules.progress("00", 0, true)
        val delivered = SmsRules.progress("00", 1, true)
        assertEquals("10", sent)
        assertEquals("01", SmsRules.progress(delivered, 1, true))
        assertEquals("11", SmsRules.progress(delivered, 0, true))
        assertEquals("failed", SmsRules.progress(delivered, 0, false))
    }
}
