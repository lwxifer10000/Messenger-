package io.github.nahida4479.ripplo.data

import android.util.Base64
import androidx.test.platform.app.InstrumentationRegistry
import java.security.MessageDigest
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Test

class GalleryIndexDeviceTest {
    @Test fun galleryOverflowIsExactAcrossPagesAndIndependentBetweenScans() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        GallerySeen(ctx).use { seen ->
            repeat(150) { page ->
                val ids = List(192) { n -> "blob-$page-$n" }
                assertEquals(List(192) { false }, seen.mark(ids))
            }
            val mixed = listOf("blob-0-0", "new", "new", "blob-149-191")
            assertEquals(listOf(true, false, true, true), seen.mark(mixed))
            GallerySeen(ctx).use { other ->
                assertEquals(listOf(false, false, true, false), other.mark(mixed))
            }
            assertEquals(List(4) { true }, seen.mark(mixed))
        }
    }

    @Test fun sqliteProbesPreserveOrderAndOwnerAndBackupsOmitDerivedData() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val name = "test-gallery-" + UUID.randomUUID().toString()
        val native = NativeStore(ctx, name)
        try {
            val value = ByteArray(72) { 1 }
            fun digest() = Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(value), Base64.NO_WRAP)
            native.put("messages", "a", "group", value)
            native.put("messages", "b", "other", value)
            native.put("gallery231", "page", null, value)
            val ids = listOf("b", "a", "unknown")
            assertEquals(listOf("", digest(), ""), native.fileVersions("group", ids))
            value[36] = 2
            native.put("messages", "a", "group", value)
            assertEquals(listOf("", digest(), ""), native.fileVersions("group", ids))
            native.del("messages", "a")
            assertEquals(listOf("", "", ""), native.fileVersions("group", ids))
            val stores = mutableListOf<String>()
            native.forEachRow(backup = true) { store, _, _, _ -> stores.add(store) }
            assertEquals(listOf("messages"), stores)
            val key = "fileRefs220/group"
            native.put("kv", key, null, ByteArray(131073))
            assertEquals(null, native.get("kv", key, galleryHeader = true))
            assertEquals(131073, Base64.decode(native.get("kv", key)!!, Base64.NO_WRAP).size)
        } finally {
            native.close()
            ctx.deleteDatabase(name)
        }
    }
}
