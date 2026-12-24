package io.github.nahida4479.ripplo.platform

import io.github.nahida4479.ripplo.data.PrivateIndex
import org.junit.Assert.*
import org.junit.Test

class MessageAlertsTest {
    @Test fun suppressOnlyReactionWithdrawals() {
        assertTrue(MessageAlerts.withdrawal(true, "✖️"))
        assertFalse(MessageAlerts.withdrawal(false, "✖️"))
        assertFalse(MessageAlerts.withdrawal(true, "❌"))
        assertFalse(MessageAlerts.withdrawal(true, "👍"))
    }

    @Test fun mentionsRequireWholeNames() {
        for (text in listOf("@Bobby", "contact@alliance.ro", "x@Bob", "@Bob_2", "@BobȘ"))
            assertFalse(MessageAlerts.allowed("mentions", text) { "Bob" })
        assertTrue(MessageAlerts.allowed("mentions", "(@Ana Maria!)") { "Ana Maria" })
    }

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
        val index = PrivateIndex(ByteArray(32))
        val a = "AaAaAa"
        val b = "BBBBBB"
        assertEquals(a.hashCode(), b.hashCode())
        assertNotEquals(index.alertTag(a), index.alertTag(b))
        assertEquals(index.alertTag(a), index.alertTag(a))
        assertFalse(index.alertTag(a).contains(a))
        assertEquals(index.alertTag(a), PrivateIndex(ByteArray(32)).alertTag(a))
        assertNotEquals(index.alertTag(a), PrivateIndex(ByteArray(32) { 1 }).alertTag(a))
        assertFalse(index.alertTag(a).contains(index.key("chats", a)))
    }

    @Test fun failedOrInvalidPrivacyReadHidesDetails() {
        val locked = MessageAlerts.Privacy(true, true)
        assertEquals(locked, MessageAlerts.privacy { throw java.io.IOException() })
        assertEquals(locked, MessageAlerts.privacy { throw javax.crypto.AEADBadTagException() })
        assertEquals(locked, MessageAlerts.privacy { "false" to null })
        assertEquals(locked, MessageAlerts.privacy { false to 0 })
        assertEquals(MessageAlerts.Privacy(false, false), MessageAlerts.privacy { null to null })
        assertEquals(MessageAlerts.Privacy(true, false), MessageAlerts.privacy { true to false })
        assertEquals(MessageAlerts.Privacy(false, true), MessageAlerts.privacy { false to true })
    }
}
