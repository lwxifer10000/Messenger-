package io.github.nahida4479.ripplo.mesh

/** Reuse the normal ping cadence while this link is sending Wi-Fi video.
 * A short probe is dominated by round-trip latency on a fast connection.
 * Grow only after measuring spare capacity, never beyond a video frame. */
internal object VideoProbe {
    // A user may ask for video before a single video frame has been sent.
    // Probe only existing Wi-Fi links to this peer, never slow radio links.
    fun canCheck(medium: String, now: Long, sent: Long, pending: Long): Boolean {
        if (medium != "lan" && medium != "wifi-direct" && medium != "wifi-aware") return false
        val gap = 2_000_000_000L
        return (sent == 0L || now - sent >= gap) && (pending == 0L || now - pending >= gap)
    }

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
