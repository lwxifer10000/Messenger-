package io.github.nahida4479.ripplo.calls

/** Main-thread only. Uses the existing two-second WebRTC stats report. */
internal class InboundProgress {
    private class Stream(private val audioStream: Boolean = false) {
        private var id: String? = null
        private var count = 0L
        private var since = 0L
        private var last = 0L
        private var sent = 0L
        private var lastIncrease: Long? = null

        fun reset() { id = null }

        fun measure(now: Long, key: String?, value: Long?, sender: Long? = null): Long {
            if (key == null || value == null || value < 0) {
                reset()
                return 0
            }
            // Never count suspension, stream replacement or counter resets.
            val baseline = key != id || now - last !in 1..4500L || count != value ||
                (sender != null && sender < sent)
            id = key
            last = now
            count = value
            if (baseline) {
                since = now
                lastIncrease = null
            }
            // An active remote camera gets a longer grace period for its first keyframe.
            if (!audioStream) return if (value > 0 || now - since >= 12000L) now - since else 0
            // Audio requires continuing remote transmission. A missing or
            // unchanged sender report alone cannot distinguish mute from loss.
            // Keep the receiver baseline across missing RTCP samples.
            if (sender == null) return 0
            val increased = sender > sent
            sent = sender
            if (baseline || !increased) return 0
            // Remote RTCP reports may arrive only every 8–12 s. Still
            // require two distinct increases while reception is frozen.
            val previous = lastIncrease
            if (previous == null || now - previous > 12000L) since = now
            lastIncrease = now
            return now - since
        }
    }

    private val audio = Stream(audioStream = true)
    private val video = Stream()
    fun resetVideo() = video.reset()
    fun reset() { audio.reset(); video.reset() }

    fun sample(now: Long, audioId: String?, packets: Long?, sent: Long?,
               videoId: String?, frames: Long?): Long {
        val duration = maxOf(audio.measure(now, audioId, packets, sent),
            video.measure(now, videoId, frames))
        return if (duration >= 6000L) duration else 0
    }
}

/** Uses deltas from consecutive reports for the same incoming audio stream.
 * Only aggregate millisecond and percent measurements cross the IPC boundary. */
internal class VoiceQuality {
    private var stream: String? = null
    private var previousAt = 0L
    private var received = 0L
    private var lost = 0L

    fun sample(now: Long, id: String?, packets: Long?, missing: Long?,
               jitterSeconds: Double?, roundTripSeconds: Double?): Map<String, Int> {
        val result = mutableMapOf<String, Int>()
        fun milliseconds(seconds: Double?) = seconds?.takeIf { it in 0.0..30.0 }
            ?.let { Math.round(it * 1000).toInt() }
        milliseconds(jitterSeconds)?.let { result["voiceJitterMs"] = it }
        milliseconds(roundTripSeconds)?.let { result["roundTripMs"] = it }
        if (id == null || packets == null || packets < 0 || missing == null || missing < 0) {
            stream = null
            return result
        }
        if (id == stream && now - previousAt in 1..4500L && packets >= received && missing >= lost) {
            val gaps = missing - lost
            val total = packets - received + gaps
            if (total > 0) result["lossPercent"] = Math.round(100.0 * gaps / total).toInt()
        }
        previousAt = now
        stream = id
        received = packets
        lost = missing
        return result
    }
}
