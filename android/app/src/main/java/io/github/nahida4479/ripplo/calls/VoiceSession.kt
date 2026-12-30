package io.github.nahida4479.ripplo.calls

/** All actions run on the Android main thread. A token belongs to one
 * audio start, so an old notification cannot stop a later conversation. */
internal class VoiceSession {
    private var current: String? = null
    private var onEnd: (() -> Unit)? = null

    // Android may remove the PiP task on close. This exception is limited
    // to the current voice token and expires on return or hangup.
    private var pipToken: String? = null
    private var releaseHost: (() -> Unit)? = null

    fun pictureInPicture() { pipToken = current }
    fun keepsVoice() = owns(pipToken)
    fun retainHost(release: () -> Unit): Boolean {
        if (!keepsVoice() || releaseHost != null) return false
        releaseHost = release
        return true
    }

    fun returned() {
        pipToken = null
        releaseHost = null
    }

    fun register(token: String, end: () -> Unit) {
        require(token.isNotBlank())
        check(current == null)
        current = token
        onEnd = end
    }

    private var cameraToken: String? = null
    fun allowCamera(token: String, enabled: Boolean): Boolean {
        if (!owns(token)) return false
        cameraToken = if (enabled) token else null
        return true
    }
    fun keepsCamera() = owns(cameraToken)

    fun owns(token: String?) = token != null && current == token

    fun release(token: String?): Boolean {
        if (!owns(token)) return false
        cameraToken = null
        current = null
        onEnd = null
        val cleanup = releaseHost
        returned()
        cleanup?.invoke()
        return true
    }

    fun hangUp(token: String?) {
        val action = onEnd
        if (release(token)) action?.invoke()
    }
}

/** Remember only the most recent working input in this call. Android can
 * reject VOICE_COMMUNICATION while still accepting MIC (or the reverse
 * after a device change). A denied permission always stops the attempt. */
internal class VoiceInput(
    private val open: (Boolean) -> Unit,
    private val release: () -> Unit,
) {
    private var lastRaw = false

    fun start(raw: Boolean = lastRaw, allowAlternate: Boolean = true) {
        try {
            open(raw)
            lastRaw = raw
        } catch (e: RuntimeException) {
            if (!allowAlternate || e is SecurityException) throw e
            release()
            open(!raw)
            lastRaw = !raw
        }
    }
}

/** Mono, 48 kHz, 20 ms frames. Two frames are a complete fast Opus
 * batch. Waiting for three would require a second network packet.
 * Keep the full 100 ms rebuffer after an underrun. */
internal class VoicePlayout {
    private var batches = 0
    private var buffered = 0
    val primeFrames get() = if (batches == 0) 1920 else 4800

    fun ready(written: Int): Boolean {
        buffered += written
        return buffered >= primeFrames
    }

    fun underrun() {
        batches = 1
        buffered = 0
    }

    companion object {
        const val MAX_FRAMES = 11520 // 240 ms
        const val BUFFER_FRAMES = 5760 // 120 ms, above both priming thresholds

        // Some Android mixers round the requested buffer up. Before API 31
        // playback may wait for the full buffer. Allow the last whole frame
        // through even if filling it would cross the usual backlog cap.
        fun limit(startFrames: Int) = maxOf(MAX_FRAMES, startFrames + 959)
        fun fits(backlog: Long, incoming: Int, limit: Int = MAX_FRAMES) =
            incoming in 1..MAX_FRAMES && backlog.coerceAtLeast(0) <= limit - incoming
    }
}
