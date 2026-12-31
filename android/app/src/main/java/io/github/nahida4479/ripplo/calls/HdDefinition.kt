package io.github.nahida4479.ripplo.calls

/** The normal 720p path remains available without any capabilities exchange.
 * The two-byte extension is ignored by legacy camera-control receivers. */
internal class HdDefinition {
    companion object {
        const val WIDTH = 1920
        const val HEIGHT = 1080
        const val CONTROL: Byte = 108
        const val VP8 = 1
        const val AVC = 2

        fun sensor60(durationNs: Long, milliFps: Int) =
            durationNs in 1L..16_666_667L && HdProfile.captureRate(milliFps, 60) == 60

        fun supported(names: List<String>): Int {
            val vp8 = if (names.any { it.equals("VP8", true) }) VP8 else 0
            val avc = if (names.any { it.equals("H264", true) }) AVC else 0
            return vp8 or avc
        }

        // A hardware codec in the registry may have fallen back to software
        // in this call. Accept only affirmative evidence from the active sender.
        fun hardware(efficient: Any?, implementation: Any?): Boolean {
            val name = implementation as? String ?: ""
            if (efficient == false || name.contains("libvpx", true) ||
                name.contains("openh264", true) || name.contains("software", true)) return false
            return efficient == true || name.contains("HardwareVideoEncoder", true) ||
                name.contains("MediaCodec", true)
        }

        // AVC needs level 4.2 for 1080p60. A missing profile-level-id cannot
        // establish this. Do not rewrite SDP or override the negotiated level.
        fun codec(mime: String?, fmtp: String?): Int = when {
            mime.equals("video/VP8", true) -> VP8
            mime.equals("video/H264", true) -> {
                val id = fmtp?.split(';')?.map { it.trim() }
                    ?.firstOrNull { it.startsWith("profile-level-id=", true) }
                    ?.substringAfter('=')?.takeIf { it.length == 6 && it.toIntOrNull(16) != null }
                if ((id?.takeLast(2)?.toIntOrNull(16) ?: 0) >= 42) AVC else 0
            }
            else -> 0
        }
    }

    data class Output(val full: Boolean, val fps: Int) {
        val width get() = if (full) WIDTH else HdProfile.WIDTH
        val height get() = if (full) HEIGHT else HdProfile.HEIGHT
    }

    private val cadence = HdCadence()
    private var cap = HdProfile.FPS
    private var full = false
    private var stable = 0
    private var slow = 0
    private var hold = 0
    private var downscaled = 0
    private var retryAfter = 0L
    private var previous = 0L
    private var codec = 0

    // No fresh promotion after a pause or lens switch. Preserve outstanding
    // audio, CPU and network constraints until new reports justify relaxing them.
    fun reset(conserve: Boolean): Output {
        full = false
        stable = 0
        slow = 0
        downscaled = 0
        previous = 0L
        codec = 0
        return Output(false, if (conserve || hold > 0) HdProfile.BASE_FPS else cap)
    }

    fun sample(now: Long, supportedCodec: Int, reason: String?, bps: Long?,
               conserve: Boolean, encodedFps: Int?, shortSide: Int?): Output {
        cadence.sample(reason, bps, conserve)?.let { cap = it }
        val fresh = now - previous in 1L..5000L
        previous = now
        val compatible = supportedCodec != 0 && !conserve && cap == HdProfile.FPS &&
            reason == "none" && bps != null && bps >= 6_000_000L
        if (!fresh || codec != supportedCodec) stable = 0
        slow = if (full && (encodedFps ?: 0) < 40) slow + 1 else 0
        // The first outbound report may still describe the old Camera2
        // session. If the sender keeps scaling, save sensor work and wait
        // before retrying, even when the link easily sustains 720p60.
        downscaled = if (full && (shortSide ?: 0) < HEIGHT) downscaled + 1 else 0
        if (downscaled >= 2) retryAfter = now + 60_000L
        if (full && (!fresh || codec != supportedCodec || !compatible || slow >= 2 || downscaled >= 2)) {
            full = false
            stable = 0
            hold = 4
        }
        codec = supportedCodec
        if (hold > 0) {
            hold--
            return Output(false, HdProfile.BASE_FPS)
        }
        if (!full) {
            stable = if (compatible && now >= retryAfter && (shortSide ?: 0) >= HdProfile.HEIGHT &&
                (bps ?: 0L) >= 7_000_000L && (encodedFps ?: 0) >= 50)
                stable + 1 else 0
            full = stable >= 3
        }
        return Output(full, if (conserve) HdProfile.BASE_FPS else cap)
    }
}
