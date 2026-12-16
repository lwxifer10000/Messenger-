package io.github.nahida4479.ripplo.platform

import org.junit.Assert.*
import org.junit.Test

class MessageAlertsTest {
    @Test fun mutedEvenOnBroadcast() {
        assertFalse(MessageAlerts.allowed("off", "@all") { error("profile") })
        assertTrue(MessageAlerts.allowed("all", "") { error("profile") })
    }

    @Test fun mentionsIncludeCaptionBeyondPreview() {
        assertTrue(MessageAlerts.allowed("mentions", "x".repeat(300) + " @ȘTEFAN") { "Ștefan" })
        assertTrue(MessageAlerts.allowed("mentions", "@TOȚI") { error("profile") })
        assertTrue(MessageAlerts.allowed("mentions", "@All") { error("profile") })
        assertFalse(MessageAlerts.allowed("mentions", "@altcineva") { "Ana" })
        assertFalse(MessageAlerts.allowed("mentions", "@nume") { "" })
        assertFalse(MessageAlerts.allowed("mentions", "") { error("profile") })
    }

    @Test fun collidingRequestCodesDoNotShareIntentsOrAlerts() {
        val a = "AaAaAa"
        val b = "BBBBBB"
        assertEquals(a.hashCode(), b.hashCode())
        assertNotEquals(MessageAlerts.tag(a), MessageAlerts.tag(b))
        assertEquals(MessageAlerts.tag(a), MessageAlerts.tag(a))
        assertFalse(MessageAlerts.tag(a).contains(a))
    }
}
