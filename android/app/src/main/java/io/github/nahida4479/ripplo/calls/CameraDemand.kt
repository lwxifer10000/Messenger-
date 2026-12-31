package io.github.nahida4479.ripplo.calls

import android.os.PowerManager

/** Elapsed time, shared by the camera worker and the frame consumer. */
internal class CameraDemand {
    @Volatile private var last = -1000L

    fun active(now: Long) = now - last in 0L..900L

    // On the first request after a pause discard the old buffered JPEG.
    fun request(now: Long): Boolean {
        val recent = active(now)
        last = now
        return recent
    }

    // Called on the camera worker. During congestion the Tor preview can
    // consume frames much slower than Camera2 produces them. Refresh an
    // unconsumed JPEG only when it would otherwise be stale.
    fun shouldCapture(now: Long, bufferedSince: Long?, adaptive: Boolean): Boolean =
        active(now) && (bufferedSince == null || (adaptive && now - bufferedSince >= 200L))

    companion object {
        fun heightLimit(thermal: Int, saver: Boolean) = when {
            thermal >= PowerManager.THERMAL_STATUS_CRITICAL -> 144
            thermal >= PowerManager.THERMAL_STATUS_SEVERE -> 240
            thermal >= PowerManager.THERMAL_STATUS_MODERATE || saver -> 480
            else -> 720
        }

        // Prefer negotiated HD, but retry a smaller supported output on HAL
        // failure. Never select a high-memory, full sensor JPEG stream.
        fun captureSize(sizes: List<Pair<Int, Int>>, adaptive: Boolean, smaller: Boolean): Pair<Int, Int>? {
            val bounded = sizes.filter { it.first > 0 && it.second > 0 &&
                it.first <= 1920 && it.second <= 1080 }
            val maxWidth = if (adaptive && !smaller) 1280 else 640
            val maxHeight = if (adaptive && !smaller) 720 else 480
            val preferred = bounded.filter { it.first <= maxWidth && it.second <= maxHeight }
            return preferred.maxByOrNull { it.first * it.second }
                ?: bounded.minByOrNull { it.first * it.second }.takeIf { adaptive }
        }

        // Preserve detail before adaptive JPEG downscaling/recompression.
        fun sourceQuality(adaptive: Boolean): Int = if (adaptive) 70 else 45

        // A soft network target should never produce a blocky Q12 frame.
        // Old unrestricted callers retain the original ladder. A constrained
        // frame will keep a bounded Q40+ fallback even when it misses the
        // target; the sender accounts for the actual bytes and slows down.
        fun jpegQualities(maxBytes: Int, width: Int, height: Int): List<Int> = when {
            maxBytes == 60000 -> listOf(48, 34, 22, 12)
            maxBytes * 8 >= width * height -> listOf(64, 52, 40, 22, 12)
            else -> listOf(52, 40, 22, 12)
        }

        fun keepClearFrame(maxBytes: Int, nextQuality: Int, hasBoundedFrame: Boolean): Boolean =
            maxBytes < 60000 && hasBoundedFrame && nextQuality < 40

        // Android JPEG decoders support power-of-two subsampling. Leave any
        // remaining resize to createScaledBitmap, without upscaling.
        fun sampleSize(sourceHeight: Int, targetHeight: Int): Int =
            Integer.highestOneBit(maxOf(1, sourceHeight / targetHeight))
    }
}
