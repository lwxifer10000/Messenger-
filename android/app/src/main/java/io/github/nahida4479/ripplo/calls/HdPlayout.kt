package io.github.nahida4479.ripplo.calls

internal object HdProfile {
    const val WIDTH = 1280
    const val HEIGHT = 720
    const val FPS = 60
    const val BASE_FPS = 30
    const val VIDEO_BPS = 8_000_000
    const val VOICE_BPS = 64_000

    // WebRTC reports thousandths of a frame per second. Camera2 may report
    // sensor speeds that require a special high-speed capture session.
    fun captureRate(milliFps: Int, normalMax: Int): Int {
        val cameraMax = if (milliFps <= 0) BASE_FPS else (milliFps + 500) / 1000
        return minOf(cameraMax, normalMax, FPS).coerceAtLeast(1)
    }

    // Camera2 range values may be expressed in fps or milli-fps by the HAL.
    fun normalRate(raw: Int) = if (raw >= 1000) raw / 1000 else raw

    fun fastRange(maxFps: Int, ranges: List<Pair<Int, Int>>): Pair<Int, Int>? {
        if (maxFps < FPS) return null
        return ranges.filter { (lo, hi) ->
            normalRate(hi) == FPS && lo in 1..hi && (lo >= 1000) == (hi >= 1000)
        }.maxByOrNull { normalRate(it.first) }
    }

    // Keep the HAL's units. A 15–60 range cannot cap the sensor at 30.
    // Only use values reported for the current lens, preferring fixed 30.
    fun reducedRange(fast: Pair<Int, Int>, ranges: List<Pair<Int, Int>>): Pair<Int, Int>? {
        val scale = if (fast.second >= 1000) 1000 else 1
        return ranges.filter { (lo, hi) ->
            hi in (15 * scale)..(BASE_FPS * scale) && lo in 1..hi &&
                (lo >= 1000) == (scale == 1000)
        }.maxWithOrNull(compareBy<Pair<Int, Int>> { it.second }.thenBy { it.first })
    }

    fun orientation(sensor: Int, rotation: Int, front: Boolean) =
        (sensor + (if (front) 90 else -90) * rotation + 360) % 360

    // Advertise the receive ceiling to the peer. Keep WebRTC's packet time,
    // FEC and negotiated codec list. Only touch our own Opus audio section.
    fun voiceOffer(sdp: String): String {
        val lines = sdp.split("\r\n").toMutableList()
        val start = lines.indexOfFirst { it.startsWith("m=audio ") }
        if (start < 0) return sdp
        val section = (start + 1 until lines.size).takeWhile { !lines[it].startsWith("m=") }
        val opus = section.firstOrNull {
            lines[it].startsWith("a=rtpmap:") && lines[it].endsWith(" opus/48000/2", true)
        } ?: return sdp
        val id = lines[opus].substringAfter(':').substringBefore(' ').toIntOrNull() ?: return sdp
        val fmt = section.firstOrNull { lines[it].startsWith("a=fmtp:$id ") } ?: return sdp
        if ("maxaveragebitrate=" in lines[fmt]) return sdp
        lines[fmt] += ";maxaveragebitrate=$VOICE_BPS"
        return lines.joinToString("\r\n").takeIf { it.length <= 16384 } ?: sdp
    }

    // Prefer a supported hardware path to software VP8 on constrained phones.
    fun videoCodec(hardware: List<String>) = when {
        hardware.any { it.equals("VP8", true) } -> "VP8"
        hardware.any { it.equals("H264", true) } -> "H264"
        else -> "VP8"
    }

    fun startRate(local: Boolean) = if (local) 3_800_000 else 1_800_000

    fun supports(width: Int, height: Int) = width == WIDTH && height == HEIGHT
}

/** Only count fresh Android power readings, spaced at least five seconds
 * apart. Network bandwidth alone must not change the sensor. Recovery
 * requires a longer stable period to avoid churning the camera pipeline. */
internal class HdCapturePressure {
    var reduced = false
        private set
    private var last: Long? = null
    private var streak = 0

    fun pause() {
        last = null
        streak = 0
    }

    fun sample(now: Long, limited: Boolean): Boolean {
        val prior = last
        if (prior != null) {
            val delta = now - prior
            if (delta in 0L until 5000L) return false
            if (delta !in 5000L..15000L) streak = 0
        }
        last = now
        if (limited == reduced) {
            streak = 0
            return false
        }
        if (++streak < (if (limited) 2 else 4)) return false
        reduced = limited
        streak = 0
        return true
    }
}

// Avoid locking calls at 30 when a stable intermediate uplink can
// support 45. Hold each change across multiple independent RTCP reports.
internal class HdCadence {
    private var target = HdProfile.FPS
    private var pending = 0
    private var count = 0

    fun sample(reason: String?, availableBps: Long?, conserve: Boolean = false): Int? {
        // Missing network samples cannot justify a quality increase.
        if (!conserve && reason == null && availableBps == null) return null
        val bw = availableBps?.takeIf { it > 0 }
        val goal = when {
            conserve || reason == "cpu" || (bw != null && bw <= 2_800_000L) -> 30
            reason == "bandwidth" -> when {
                bw == null || bw < 3_300_000L -> 30
                bw >= 5_000_000L -> target
                else -> minOf(45, target)
            }
            reason != null && reason != "none" -> target
            bw == null || bw >= 4_000_000L -> 60
            bw >= 3_300_000L -> maxOf(45, target)
            else -> target
        }
        if (goal != pending || goal == target) count = 0
        pending = goal
        if (goal == target || ++count < (if (goal < target) 2 else 5)) return null
        count = 0
        target = goal
        return goal
    }
}

/**
 * For the remote surface, leave the last drawn picture in EGL's back buffer
 * until Flutter samples the front buffer. The keyed swap in WebRTC replaces
 * earlier pending swaps. We never keep a decoder buffer or copy pixels here.
 * The callbacks below only enqueue work on the EGL handler.
 */
internal class HdSwapGate(
    private val hold: () -> Unit,
    private val release: () -> Unit,
    private val schedule: (Runnable, Long) -> Unit,
    private val cancel: (Runnable) -> Unit,
) {
    companion object {
        const val WAIT_MS = (1000L + HdProfile.FPS - 1) / HdProfile.FPS
    }

    private var ready = false
    private var pending: Runnable? = null

    @Synchronized fun consumed() {
        ready = true
        open()
    }

    @Synchronized fun swapped() {
        // No callback on some Flutter engines, or while the view is hidden.
        // Start pacing only after seeing a real consumption on this surface.
        if (!ready || pending != null) return
        ready = false
        hold()
        val timeout = object : Runnable {
            override fun run() = expire(this)
        }
        pending = timeout
        schedule(timeout, WAIT_MS)
    }

    @Synchronized private fun expire(task: Runnable) {
        if (task === pending) {
            pending = null
            release()
        }
    }

    @Synchronized fun reset() {
        ready = false
        open()
    }

    private fun open() {
        val task = pending ?: return
        pending = null
        cancel(task)
        release()
    }
}

/** Independent per sink. No frame references, copying, or waits on the camera
 * or decoder thread. EGL keeps its own latest-frame slot. */
internal class HdPlayout {
    private var lastConsumed = -1L
    private var submitted = 0
    private var portrait: Boolean? = null

    // Only throttle when this Flutter engine actually signals consumption.
    // A hidden texture or a missed callback must never wedge the next frame.
    @Synchronized fun consumed(now: Long) {
        lastConsumed = now
        submitted = 0
    }

    @Synchronized fun submitPreview(now: Long, vertical: Boolean): Boolean {
        if (portrait != vertical) {
            portrait = vertical
            submitted = 0
        }
        if (lastConsumed < 0 || now - lastConsumed !in 0L..100L) {
            lastConsumed = -1L
            submitted = 0
            return true
        }
        // Leave space for the frame being drawn and the next frame only.
        if (submitted >= 2) return false
        submitted++
        return true
    }

    private var start = -1L
    private var previous = -1L
    private var rendered = 0
    private var lastPortrait: Boolean? = null
    private var fps = 0

    // A quick camera restart can reuse the same texture and orientation.
    // Report its first rendered frame without waiting another sampling window.
    @Synchronized fun restart() {
        previous = -1L
        lastConsumed = -1L
        submitted = 0
    }

    /** Returns -1 between reports. Use the actual elapsed time so Flutter's
     * independent call timer cannot turn a steady 30 fps into 15/45 spikes. */
    @Synchronized fun rendered(now: Long, vertical: Boolean): Int {
        val changed = lastPortrait != vertical
        lastPortrait = vertical
        val restart = previous < 0 || now - previous !in 0L..1500L
        previous = now
        if (restart) {
            start = now
            rendered = 0
            fps = 0
            return fps
        }
        rendered++
        val elapsed = now - start
        if (elapsed < 950) return if (changed) fps else -1
        fps = ((rendered * 1000L + elapsed / 2) / elapsed).toInt()
        start = now
        rendered = 0
        return fps
    }
}

// RTP counters measure what actually left the encoder, independently of
// the EGL preview. Reset on a new SSRC, counter rollback or long gap.
internal class HdMeter {
    private var time = -1L
    private var bytes = 0L
    private var frames = 0L
    private var stream: Any? = null

    fun reset() { time = -1L }

    fun sample(now: Long, values: Map<String, Any>): Pair<Int, Int>? {
        val n = (values["framesSent"] as? Number ?: values["framesEncoded"] as? Number)?.toLong()
            ?: return null
        val b = (values["bytesSent"] as? Number)?.toLong() ?: return null
        val elapsed = now - time
        val valid = time >= 0 && elapsed in 500..6000 && stream == values["ssrc"] &&
            n >= frames && b >= bytes
        val result = if (valid) {
            val fps = ((n - frames) * 1000 + elapsed / 2) / elapsed
            val kbps = (b - bytes) * 8 / elapsed
            fps.toInt() to kbps.toInt()
        } else null
        stream = values["ssrc"]
        time = now
        frames = n
        bytes = b
        return result
    }
}
