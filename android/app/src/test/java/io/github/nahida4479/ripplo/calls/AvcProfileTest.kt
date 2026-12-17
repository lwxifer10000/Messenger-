package io.github.nahida4479.ripplo.calls

import org.junit.Assert.*
import org.junit.Test

class AvcProfileTest {
    @Test fun neverInventIntermediateResolutions() {
        assertEquals(80, AvcProfile.mask { it.height == 1080 || it.height == 2160 })
        assertEquals(0, AvcProfile.mask { false })
        assertEquals(112, AvcProfile.mask { true })
    }
    @Test fun cameraAndCodecUseTheSameGeometry() {
        assertEquals(listOf(1920, 2560, 3840), AvcProfile.all.map { it.width })
        assertEquals(listOf(1080, 1440, 2160), AvcProfile.all.map { it.height })
        for (p in AvcProfile.all) assertTrue(p.bitrate / 24 / 8 < 56000)
    }
}
