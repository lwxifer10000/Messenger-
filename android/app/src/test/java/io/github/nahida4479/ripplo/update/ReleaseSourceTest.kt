package io.github.nahida4479.ripplo.update

import org.junit.Assert.*
import org.junit.Test

class ReleaseSourceTest {
    private val raw = "https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.58/Messenger-v0.66.58"

    @Test fun splitPackagesArePinnedToTheRepositoryAndVersion() {
        for (abi in listOf("arm64-v8a")) {
            val url = "$raw-$abi.apk"
            val notes = "[APK]($url)"
            assertEquals(url, ReleaseSource.resolve("v0.66.58", null, notes, "-$abi"))
            assertNull(ReleaseSource.resolve("v0.66.58", null, notes))
            assertNull(ReleaseSource.resolve("v0.66.59", null, notes, "-$abi"))
            ReleaseSource.validate(url)
        }
        ReleaseSource.validate("$raw.apk")
    }

    @Test fun unrelatedPathsAndArbitrarySuffixesAreRejected() {
        for (url in listOf("$raw-armeabi-v7a.apk", "$raw-arm.apk", "$raw-x86_64.apk?x", "$raw-../../a.apk",
            raw.replace("lwxifer10000", "other") + "-arm64-v8a.apk")) {
            assertTrue(runCatching { ReleaseSource.validate(url) }.exceptionOrNull() is IllegalArgumentException)
        }
    }
}
