package io.github.nahida4479.ripplo.mesh

/** Reuse the normal ping cadence while this link is sending Wi-Fi video.
 * A short probe is dominated by round-trip latency on a fast connection.
 * Grow only after measuring spare capacity, never beyond a video frame. */
internal object VideoProbe {
    fun filler(now: Long, lastVideo: Long, kbps: Long, regularProbe: Boolean): Int {
        if (lastVideo == 0L || now - lastVideo !in 0L..5_000_000_000L) {
            return if (regularProbe) 16384 else 0
        }
        return when {
            kbps >= 4000 -> 49152
            kbps >= 2000 -> 32768
            else -> 16384
        }
    }
}
