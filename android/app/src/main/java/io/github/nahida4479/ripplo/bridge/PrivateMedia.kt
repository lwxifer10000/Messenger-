package io.github.nahida4479.ripplo.bridge

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import java.io.File
import java.nio.ByteBuffer

/** Only private, freshly encoded media can be offered as a Gallery stream.
 * Exact originals are sent separately as explicit documents. */
internal object PrivateMedia {
    private fun temp(ctx: Context, suffix: String): File {
        val dir = File(ctx.cacheDir, "att").also { it.mkdirs() }
        return File.createTempFile("filtered-", suffix, dir)
    }

    fun inline(ctx: Context, bytes: ByteArray, video: Boolean): ByteArray {
        require(bytes.size in 1..DocumentIO.LIMIT)
        val input = temp(ctx, ".source")
        try {
            input.writeBytes(bytes)
            val file = filter(ctx, Uri.fromFile(input), video, input.length())
            return try {
                require(file.length() in 1..DocumentIO.LIMIT.toLong())
                file.readBytes()
            } finally { file.delete() }
        } finally { input.delete() }
    }

    fun filter(ctx: Context, uri: Uri, video: Boolean, size: Long): File {
        require(size > 0 && size <= io.github.nahida4479.ripplo.mesh.DirectFile.OTHER_MAX)
        val file = temp(ctx, if (video) ".mp4" else ".jpg")
        try {
            if (video) {
                require(android.os.StatFs(file.path).availableBytes > size + 32L * 1024 * 1024)
                remux(ctx, uri, file)
            } else {
                val source = if (uri.scheme == "file") ImageDecoder.createSource(File(requireNotNull(uri.path)))
                    else ImageDecoder.createSource(ctx.contentResolver, uri)
                val image = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    require(!info.isAnimated)
                    val w = info.size.width
                    val h = info.size.height
                    require(w > 0 && h > 0 && w.toLong() * h <= 200_000_000L)
                    val longest = maxOf(w, h)
                    if (longest > 3072) decoder.setTargetSize(maxOf(1, w * 3072 / longest), maxOf(1, h * 3072 / longest))
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                }
                try {
                    file.outputStream().use { check(image.compress(Bitmap.CompressFormat.JPEG, 94, it)) }
                } finally { image.recycle() }
            }
            check(file.length() > 0)
            return file
        } catch (e: Throwable) {
            file.delete()
            throw e
        }
    }

    // Rebuild the MP4 container from audio/video samples. Do not copy GPS,
    // timestamps, user data or timed metadata tracks. No transcoding.
    private fun remux(ctx: Context, uri: Uri, file: File) {
        val input = MediaExtractor()
        try {
            if (uri.scheme == "file") input.setDataSource(requireNotNull(uri.path))
            else input.setDataSource(ctx, uri, null)
            val mux = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            try {
                val tracks = mutableMapOf<Int, Int>()
                val videos = mutableSetOf<Int>()
                for (i in 0 until input.trackCount) {
                    val fmt = input.getTrackFormat(i)
                    val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                    if (mime.startsWith("video/")) {
                        videos.add(i)
                        if (fmt.containsKey(MediaFormat.KEY_ROTATION))
                            mux.setOrientationHint(fmt.getInteger(MediaFormat.KEY_ROTATION))
                    } else if (!mime.startsWith("audio/")) continue
                    tracks[i] = mux.addTrack(fmt)
                    input.selectTrack(i)
                }
                require(videos.isNotEmpty())
                mux.start()
                var buffer = ByteBuffer.allocateDirect(1024 * 1024)
                val info = MediaCodec.BufferInfo()
                var sawVideo = false
                var total = 0L
                while (input.sampleTrackIndex >= 0) {
                    check(!Thread.currentThread().isInterrupted)
                    val index = input.sampleTrackIndex
                    val size = input.sampleSize
                    require(size in 1..32L * 1024 * 1024)
                    total += size
                    require(total <= io.github.nahida4479.ripplo.mesh.DirectFile.OTHER_MAX)
                    if (size > buffer.capacity()) buffer = ByteBuffer.allocateDirect(size.toInt())
                    buffer.clear()
                    val n = input.readSampleData(buffer, 0)
                    check(n.toLong() == size)
                    val flags = input.sampleFlags
                    require(flags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED == 0)
                    info.set(0, n, input.sampleTime, if (flags and MediaExtractor.SAMPLE_FLAG_SYNC != 0)
                        MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    mux.writeSampleData(tracks.getValue(index), buffer, info)
                    if (index in videos) sawVideo = true
                    if (!input.advance()) break
                }
                mux.stop()
                check(sawVideo)
            } finally { mux.release() }
        } finally { input.release() }
    }
}
