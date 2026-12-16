package io.github.nahida4479.ripplo.sms

import org.junit.Assert.*
import org.junit.Test

class SmsPreferencesTest {
    private val address = "+40700000000"
    private val key = SmsFolders.key(address)

    @Test fun muteIsPerNumberAndDoesNotHideHistory() {
        val rules = SmsFolders(mapOf("mute:$key" to true))
        assertFalse(rules.alerts("+40 700 000 000", "SMS"))
        assertTrue(rules.alerts("+40700000001", "SMS"))
        assertEquals("inbox", rules.folder(1, address, "SMS", true))
    }

    @Test fun pinDoesNotOverrideBlockingOrSpam() {
        for (folder in listOf("blocked", "spam")) {
            val rules = SmsFolders(mapOf("pin:23" to true, key to folder))
            assertTrue(23L in rules.pins)
            assertFalse(rules.alerts(address, "SMS"))
            assertEquals(folder, rules.folder(23, address, "SMS", true))
        }
    }

    @Test fun mutedTrustedNumbersStaySilent() {
        val rules = SmsFolders(mapOf("filter" to true, key to "allow", "mute:$key" to true))
        assertFalse(rules.alerts(address, "ai castigat https://example.invalid"))
    }

    @Test fun archiveAndPinRemainIndependent() {
        val rules = SmsFolders(mapOf("archive:8" to true, "pin:8" to true, "pin:9" to true))
        assertEquals(setOf(8L, 9L), rules.pins)
        assertEquals("archive", rules.folder(8, address, "test", true))
        assertTrue(rules.alerts(address, "test"))
    }

    @Test fun invalidPinKeysIgnored() {
        val rules = SmsFolders(mapOf("pin:0" to true, "pin:abc" to true, "pin:-4" to true))
        assertTrue(rules.pins.isEmpty())
    }

    @Test fun automaticSpamDoesNotTriggerAlerts() {
        val rules = SmsFolders(mapOf("filter" to true, "pin:7" to true))
        assertFalse(rules.alerts(address, "Claim your prize https://example.invalid"))
        assertTrue(rules.alerts(address, "Message"))
    }
}
