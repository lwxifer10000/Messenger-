package io.github.nahida4479.ripplo.sms

import org.junit.Assert.*
import org.junit.Test

class SmsFoldersTest {
    private val sender = "+40700000000"
    private val lure = "Ai câștigat! https://example.invalid"
    private val key = SmsFolders.key(sender)

    @Test fun searchMatchesDiacriticsAndPhonePunctuation() {
        assertTrue(SmsFolders.matches("brasov", sender, "Sunt în Braşov."))
        assertTrue(SmsFolders.matches("700 000", sender, ""))
        assertTrue(SmsFolders.matches("0700", "0700-00", ""))
        assertTrue(SmsFolders.matches("%_", sender, "literal %_"))
        assertFalse(SmsFolders.matches("%_", sender, "literal"))
    }

    @Test fun blockUsesExactIdentityAndTakesPriority() {
        val rules = SmsFolders(mapOf(key to "blocked", "archive:9" to true))
        assertEquals("blocked", rules.folder(9, "+40 700-000-000", lure, true))
        assertEquals("archive", rules.folder(9, "0700000000", lure, true))
        assertEquals("inbox", rules.folder(10, "0700000000", lure, true))
        assertNotEquals(key, SmsFolders.key("+40700000001"))
    }

    @Test fun filterIsOptInAndIncomingOnly() {
        assertEquals("inbox", SmsFolders(emptyMap<String, Any>()).folder(1,sender,lure,true))
        val rules = SmsFolders(mapOf("filter" to true))
        assertEquals("spam", rules.folder(1,sender,lure,true))
        assertEquals("inbox", rules.folder(1,sender,lure,false))
        assertEquals("inbox", rules.folder(1,sender,"Ai câștigat!",true))
        assertEquals("inbox", rules.folder(1,sender,"Întâlnire la https://example.invalid",true))
    }

    @Test fun manualExceptionAllowsSuspectTextAndRestoresArchive() {
        val rules = SmsFolders(mapOf("filter" to true, key to "allow", "archive:7" to true))
        assertEquals("archive", rules.folder(7, sender, lure, true))
        assertEquals("inbox", rules.folder(8, sender, lure, true))
    }

    @Test fun manualSpamAppliesToNamedSendersWithoutFilter() {
        val rules = SmsFolders(mapOf(SmsFolders.key("PONT") to "spam"))
        assertEquals("spam", rules.folder(7, "Pont", "Salut", true))
        assertEquals("inbox", rules.folder(7, "PONT2", "Salut", true))
    }

    @Test fun englishAndRomanianPhrasesNeedALink() {
        assertTrue(SmsFolders.suspicious("VERIFY YOUR ACCOUNT www.example.invalid"))
        assertTrue(SmsFolders.suspicious("Plătește taxa de livrare http://example.invalid"))
        assertFalse(SmsFolders.suspicious("Cod de verificare 367001"))
    }
}
