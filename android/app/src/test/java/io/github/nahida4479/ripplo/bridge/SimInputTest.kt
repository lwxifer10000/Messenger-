package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.*
import org.junit.Test

class SimInputTest {
    @Test fun oneRecipientOnly() {
        assertEquals("+40722000123", SimInput.number("+40 (722) 000-123"))
        assertEquals("0012345", SimInput.number("0012345"))
        for (bad in listOf(null, "1234,555", "12", "*111#", "tel:1234", "123;456", "1234?body=x",
            "1234\n", "+12+34", "1234\u202e", "1".repeat(16))) assertNull(SimInput.number(bad))
    }

    @Test fun textIsBoundedAndNeverAnAddress() {
        assertTrue(SimInput.body("Salut! & #% +\nRomânia"))
        assertTrue(SimInput.body("a".repeat(1000)))
        assertFalse(SimInput.body("a".repeat(1001)))
        assertFalse(SimInput.body("a\u0000b"))
        assertFalse(SimInput.body(null))
    }

    @Test fun pickerOnlyAcceptsIndividualAndroidRows() {
        val contacts = "com.android.contacts"
        assertTrue(SimInput.selectedRow("content", contacts, "12"))
        assertFalse(SimInput.selectedRow("file", contacts, "12"))
        assertFalse(SimInput.selectedRow("content", "org.meshchat.messenger", "12"))
        for (row in listOf(null, "", "data", "-2", "0", "12/3")) {
            assertFalse(SimInput.selectedRow("content", contacts, row))
        }
    }
}
