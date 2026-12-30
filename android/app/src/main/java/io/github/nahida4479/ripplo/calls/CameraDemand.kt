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

        // Android JPEG decoders support power-of-two subsampling. Leave any
        // remaining resize to createScaledBitmap, without upscaling.
        fun sampleSize(sourceHeight: Int, targetHeight: Int): Int =
            Integer.highestOneBit(maxOf(1, sourceHeight / targetHeight))
    }
}
