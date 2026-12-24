package io.github.nahida4479.ripplo.bridge

import java.io.IOException
import org.junit.Assert.*
import org.junit.Test

class DocumentIOTest {
    @Test fun recentMediaUsesOnlyTheApplicablePermissions() {
        assertArrayEquals(arrayOf("android.permission.READ_EXTERNAL_STORAGE"), ComposerMedia.permissions(31))
        assertArrayEquals(ComposerMedia.permissions(31), ComposerMedia.permissions(32))
        val media = arrayOf("android.permission.READ_MEDIA_IMAGES", "android.permission.READ_MEDIA_VIDEO")
        assertArrayEquals(media, ComposerMedia.permissions(33))
        for (sdk in 34..36) {
            assertArrayEquals(media + "android.permission.READ_MEDIA_VISUAL_USER_SELECTED", ComposerMedia.permissions(sdk))
        }
    }

    @Test fun playersUseOfficialControlsAndOnlyTrustedMessages() {
        val tt = VideoProvider.embed("tiktok", "7331234567890123456")!!
        assertTrue(tt.contains("autoplay=0"))
        assertTrue(tt.contains("loop=1"))
        assertTrue(tt.contains("force_muted=0"))
        assertTrue(tt.contains("controls=0"))
        val yt = VideoProvider.embed("youtube", "jNQXAC9IVRw")!!
        for (parameter in listOf("autoplay=0", "controls=0", "enablejsapi=1", "hl=ro", "cc_lang_pref=ro", "rel=0"))
            assertTrue(yt.contains(parameter))
        val page = PlayerPage.render(true, yt, "https://org.meshchat.messenger", true)
        assertTrue(page.contains("origin=https://org.meshchat.messenger"))
        assertTrue(page.contains("onPlaybackQualityChange"))
        assertFalse(page.contains("setPlaybackQuality"))
        assertTrue(page.contains("e.origin!==tt || e.source!==frame.contentWindow"))
        assertTrue(page.contains("send('unMute')"))
    }

    @Test fun cleanPlaybackUsesDeviceMediaVolumeAndRequestsFacebookAutoplay() {
        val tt = VideoProvider.embed("tiktok", "1234567890123456")!!
        for (flag in listOf("progress_bar", "play_button", "volume_control", "fullscreen_button", "timestamp"))
            assertTrue(tt.contains("&$flag=0"))
        val yt = VideoProvider.embed("youtube", "qxX-9_ghdEr")!!
        assertFalse(yt.contains("cc_load_policy=1"))
        assertTrue(PlayerPage.render(true, yt, "https://org.meshchat.messenger", false)
            .contains("player.setVolume(100);player.unMute()"))
        val fb = VideoProvider.embed("facebook", "123456789")!!
        assertTrue(fb.contains("show_text=false&autoplay=true"))
        val ig = VideoProvider.embed("instagram", "Abc-123_x")!!
        assertEquals("https://www.instagram.com/reel/Abc-123_x/embed/", ig)
        assertFalse(PlayerPage.providerFrame(ig, "Instagram").contains("<button"))
        assertEquals("https://www.instagram.com/reel/Abc-123_x/", VideoProvider.publicPage("instagram", "Abc-123_x"))
        assertEquals("https://www.youtube.com/watch?v=qxX-9_ghdEr", VideoProvider.publicPage("youtube","qxX-9_ghdEr"))
        assertNull(VideoProvider.publicPage("facebook","12345&redirect=other"))
        assertNull(VideoProvider.embed("instagram", "../reel/1234"))
        assertNull(VideoProvider.embed("facebook", "123456&example"))
        assertFalse(VideoProvider.sameSite("facebook", "www.facebook.com.example.org"))
        assertFalse(VideoProvider.sameSite("instagram", "www.facebook.com"))
    }

    @Test fun videoPlayerUsesOnlyKnownHostsAndIdentifiers() {
        assertTrue(VideoProvider.embed("youtube", "qxX-9_ghdEr")!!.startsWith("https://www.youtube-nocookie.com/embed/"))
        assertTrue(VideoProvider.embed("tiktok", "1234567890123456789")!!.startsWith("https://www.tiktok.com/player/v1/"))
        assertNull(VideoProvider.embed("youtube", "javascript:alert(1)"))
        assertNull(VideoProvider.embed("youtube", "../bad?x=15"))
        assertNull(VideoProvider.embed("tiktok", "12"))
        assertFalse(VideoProvider.sameSite("tiktok", "www.tiktok.com.example.org"))
        assertFalse(VideoProvider.sameSite("youtube", "youtube.invalid"))
    }

    @Test fun galleryBoundariesAreIndependentOfTheWifiDocumentLimit() {
        assertFalse(DocumentIO.galleryStream(DocumentIO.LIMIT.toLong()))
        assertTrue(DocumentIO.galleryStream(DocumentIO.LIMIT + 1L))
        assertTrue(DocumentIO.galleryStream(1_999_999_999L))
        assertTrue(DocumentIO.galleryStream(2_000_000_000L))
        assertThrows(DocumentIO.TooLarge::class.java) { DocumentIO.galleryStream(2_000_000_001L) }
        assertThrows(DocumentIO.TooLarge::class.java) { DocumentIO.galleryStream(Long.MAX_VALUE) }
    }

    @Test fun galleryCacheRejectsTruncationAndUnboundedProviders() {
        val bytes = ByteArray(DocumentIO.LIMIT + 1)
        val out = java.io.OutputStream.nullOutputStream()
        assertEquals(7L, DocumentIO.cacheInline(bytes.inputStream(0, 7), out, -1))
        assertThrows(IOException::class.java) { DocumentIO.cacheInline(bytes.inputStream(0, 7), out, 8) }
        assertThrows(IOException::class.java) { DocumentIO.cacheInline(bytes.inputStream(), out, -1) }
    }

    @Test fun unknownSizeAndZeroLengthAreValid() {
        val bytes = ByteArray(65537) { it.toByte() }
        assertArrayEquals(bytes, DocumentIO.read(bytes.inputStream(), null))
        assertEquals(0, DocumentIO.read(byteArrayOf().inputStream(), 0).size)
    }
    @Test fun exactlyTwentyMiBAndOneByteTooMany() {
        val bytes = ByteArray(DocumentIO.LIMIT + 1)
        assertEquals(DocumentIO.LIMIT, DocumentIO.read(bytes.inputStream(0,DocumentIO.LIMIT), null).size)
        assertThrows(DocumentIO.TooLarge::class.java) { DocumentIO.read(bytes.inputStream(), 1) }
    }
    @Test fun rejectsOversizeMetadataAndTruncatedStreams() {
        assertThrows(DocumentIO.TooLarge::class.java) {
            DocumentIO.read(byteArrayOf().inputStream(), DocumentIO.LIMIT + 1L)
        }
        assertThrows(IOException::class.java) { DocumentIO.read(byteArrayOf(1).inputStream(), 5) }
    }
}
