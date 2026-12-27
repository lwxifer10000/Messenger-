package io.github.nahida4479.ripplo.bridge

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import java.io.File

/** Private receiver staging, followed by a bounded display copy in the vault. */
internal object ChatPhoto {
    fun temporary(context: Context, size: Long): File {
        val dir = File(context.cacheDir, "chat-photos").apply { mkdirs() }
        val cutoff = System.currentTimeMillis() - 24 * 3600000L
        dir.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
        check(android.os.StatFs(dir.path).availableBytes > size + 48L * 1024 * 1024)
        return File.createTempFile("in-", ".img", dir)
    }

    fun prepare(context: Context, uri: Uri, source: File?, size: Long, copy: File): String {
        if (source != null) check(source.length() == size)
        val input = if (source == null) ImageDecoder.createSource(context.contentResolver, uri)
            else ImageDecoder.createSource(source)
        var original: String? = null
        val bitmap = ImageDecoder.decodeBitmap(input) { decoder, info, _ ->
            val w = info.size.width
            val h = info.size.height
            require(w > 0 && h > 0 && w.toLong() * h <= 200_000_000L)
            val mime = info.mimeType
            // Preserve supported small originals. For large photos, apply
            // EXIF orientation while generating a bounded chat rendition.
            if (size <= DocumentIO.LIMIT && maxOf(w, h) <= 5000 && w.toLong() * h <= 16_000_000L &&
                mime in setOf("image/jpeg", "image/png", "image/webp", "image/gif")) original = mime
            val side = if (original == null) 2560 else 128
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val max = maxOf(w,h)
            if (max > side) decoder.setTargetSize(maxOf(1, (w.toLong()*side/max).toInt()),
                maxOf(1, (h.toLong()*side/max).toInt()))
        }
        try {
            copy.outputStream().use { out ->
                if (original != null) {
                    val raw = if (source != null) source.inputStream()
                        else requireNotNull(context.contentResolver.openInputStream(uri))
                    raw.use { check(DocumentIO.cacheInline(it, out, size) == size) }
                } else {
                    check(bitmap.compress(Bitmap.CompressFormat.JPEG, 92, out))
                }
            }
            check(copy.length() in 1..DocumentIO.LIMIT.toLong())
            return original ?: "image/jpeg"
        } finally {
            bitmap.recycle()
        }
    }
}
