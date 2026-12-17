package io.github.nahida4479.ripplo.bridge

import android.graphics.Bitmap
import android.media.MediaDataSource
import android.media.MediaMetadataRetriever
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayOutputStream

/** No shared file, URI or network access. The decoder only sees the supplied attachment. */
internal class PreviewSource(private val bytes: ByteArray) : MediaDataSource() {
    override fun getSize() = bytes.size.toLong()
    override fun close() = Unit

    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (position < 0 || position >= getSize()) return -1
        val start = position.toInt()
        val count = minOf(size, bytes.size - start)
        bytes.copyInto(buffer, offset, start, start + count)
        return count
    }
}

internal object PreviewFrame {
    private const val EDGE = 480

    // Before Android 8.1 the retriever can only decode the original size.
    fun canDecode(width: Int, height: Int, scaled: Boolean): Boolean {
        if (width !in 1..8192 || height !in 1..8192) return false
        return scaled || width * height <= 1920 * 1080
    }

    private fun sample(reader: MediaMetadataRetriever): Bitmap? {
        val width = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: return null
        val height = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: return null
        if (!canDecode(width, height, Build.VERSION.SDK_INT >= 27)) return null
        val sync = MediaMetadataRetriever.OPTION_CLOSEST_SYNC
        if (Build.VERSION.SDK_INT >= 27) {
            return reader.getScaledFrameAtTime(-1L, sync, EDGE, EDGE)
        }
        val bitmap = reader.getFrameAtTime(-1L, sync) ?: return null
        val longest = maxOf(bitmap.width, bitmap.height)
        if (longest <= EDGE) return bitmap
        return try {
            Bitmap.createScaledBitmap(bitmap, maxOf(1, bitmap.width * EDGE / longest),
                maxOf(1, bitmap.height * EDGE / longest), true)
        } finally {
            bitmap.recycle()
        }
    }

    fun extract(bytes: ByteArray): Map<String, Any>? {
        if (bytes.isEmpty() || bytes.size > DocumentIO.LIMIT) return null
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(PreviewSource(bytes))
            return extract(reader)
        } finally {
            reader.release()
        }
    }

    fun extract(context: android.content.Context, uri: android.net.Uri): Map<String, Any>? {
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(context, uri)
            return extract(reader)
        } finally {
            reader.release()
        }
    }

    private fun extract(reader: MediaMetadataRetriever): Map<String, Any>? {
        val duration = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            ?.toLongOrNull() ?: 0L
        val bitmap = sample(reader) ?: return null
        try {
            val out = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 78, out)) return null
            return mapOf("frame" to out.toByteArray(), "durationMs" to duration)
        } finally {
            bitmap.recycle()
        }
    }
}

internal class VideoPreviewPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        channel = MethodChannel(messenger, "messenger/videoPreview",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()).also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "extract") {
                    result.notImplemented()
                } else {
                    val bytes = call.arguments as? ByteArray
                    val frame = try {
                        bytes?.let { data -> PreviewFrame.extract(data) }
                    } catch (_: Exception) {
                        null // Unsupported or damaged video. Playback is independent.
                    }
                    result.success(frame)
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
