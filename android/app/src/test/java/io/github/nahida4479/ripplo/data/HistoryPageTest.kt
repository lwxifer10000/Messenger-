package io.github.nahida4479.ripplo.data

import org.junit.Assert.*
import org.junit.Test

class HistoryPageTest {
    private fun token(i: Int) = i.toString().padStart(43, '0')

    @Test fun countLimitResumesBeforeFirstExcludedRow() {
        val page = HistoryPage(null)
        repeat(128) { assertTrue(page.add(token(it), 75)) }
        assertFalse(page.add(token(128), 75))
        assertEquals(token(127), page.last)
        assertTrue(HistoryPage(page.last).add(token(128), 75))
    }

    @Test fun byteBudgetAndLargeLegacyRecord() {
        val page = HistoryPage(null)
        assertTrue(page.add(token(1), HistoryPage.BYTES - 1L))
        assertTrue(page.add(token(2), 1))
        assertFalse(page.add(token(3), 1))
        val next = HistoryPage(page.last)
        assertTrue(next.add(token(3), 2L * HistoryPage.BYTES))
        assertFalse(next.add(token(4), 1))
        assertEquals(token(3), next.last)
    }

    @Test fun invalidCursorAndSizesFailClosed() {
        assertThrows(IllegalArgumentException::class.java) { HistoryPage("bad") }
        val page = HistoryPage(token(8))
        for (i in 7..8) assertThrows(IllegalArgumentException::class.java) { page.add(token(i), 1) }
        assertThrows(IllegalArgumentException::class.java) { page.add(token(9), -1) }
        assertThrows(IllegalArgumentException::class.java) { page.add(token(9), Long.MAX_VALUE) }
        assertEquals(token(8), page.last)
    }
}
