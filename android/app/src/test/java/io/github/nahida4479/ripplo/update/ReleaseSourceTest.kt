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

    @Test fun signedArm64AssetsMustMatchTheTagAndRepository() {
        val asset = "https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.69/Messenger-v0.66.69-arm64-v8a.apk"
        assertEquals(asset, ReleaseSource.resolve("v0.66.69", asset, "", "-arm64-v8a"))
        ReleaseSource.validate(asset)
        for (u in listOf(asset.replace("download/v0.66.69", "download/v0.66.70"),
            asset.replace("github.com", "example.org"), asset + "?redirect=yes",
            asset.replace("arm64-v8a", "arm64"), asset.replace("v0.66.69", "dev-11"))) {
            assertNull(ReleaseSource.resolve("v0.66.69", u, "", "-arm64-v8a"))
            assertTrue(runCatching { ReleaseSource.validate(u) }.isFailure)
        }
    }

    @Test fun bindDownloadedManifestToSelectedVersionAndChannel() {
        val url = "$raw-arm64-v8a.apk"
        ReleaseSource.checkVersion(url, false, "0.66.58", 6658)
        val dev = "https://github.com/lwxifer10000/Messenger-/releases/download/dev-123/Messenger-dev-123.apk"
        ReleaseSource.checkVersion(dev, true, null, 123)
        for (version in listOf("0.66.57", "0.66.59", null)) {
            assertThrows(IllegalArgumentException::class.java) {
                ReleaseSource.checkVersion(url, false, version, 6658)
            }
        }
        assertThrows(IllegalArgumentException::class.java) { ReleaseSource.checkVersion(dev, true, null, 124) }
        assertThrows(IllegalArgumentException::class.java) { ReleaseSource.checkVersion(url, true, "0.66.58", 6658) }
    }

    @Test fun inspectEachRedirectBeforeFollowingIt() {
        val host = "release-assets.githubusercontent.com"
        ReleaseSource.checkRedirect(java.net.URI("https://$host/asset?token=test").toURL())
        for (prefix in listOf("http://$host", "https://$host.example.org", "https://$host:4430", "https://other@$host")) {
            assertThrows(IllegalArgumentException::class.java) {
                ReleaseSource.checkRedirect(java.net.URI("$prefix/file").toURL())
            }
        }
    }

    @Test fun unrelatedPathsAndArbitrarySuffixesAreRejected() {
        for (url in listOf("$raw-armeabi-v7a.apk", "$raw-arm.apk", "$raw-x86_64.apk?x", "$raw-../../a.apk",
            raw.replace("lwxifer10000", "other") + "-arm64-v8a.apk")) {
            assertTrue(runCatching { ReleaseSource.validate(url) }.exceptionOrNull() is IllegalArgumentException)
        }
    }
}
