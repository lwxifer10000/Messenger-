package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.assertEquals
import org.junit.Test

class XftpSourcesTest {
    @Test fun pausedGrantSurvivesAColdStartAndRequiresExplicitResume() {
        val ttl = 7L * 24 * 3600000
        assertEquals(XftpSources.Status.READY, XftpSources.status(true, 0, false, false))
        assertEquals(XftpSources.Status.PAUSED, XftpSources.status(true, ttl - 1, true, false))
        assertEquals(XftpSources.Status.READY, XftpSources.status(true, ttl - 1, true, true))
        for (explicit in listOf(false, true)) {
            assertEquals(XftpSources.Status.MISSING, XftpSources.status(false, 1, true, explicit))
            assertEquals(XftpSources.Status.MISSING, XftpSources.status(true, ttl, true, explicit))
            assertEquals(XftpSources.Status.MISSING, XftpSources.status(true, -1, false, explicit))
        }
    }
}
