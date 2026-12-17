package io.github.nahida4479.ripplo.calls

/** All actions run on the Android main thread. A token belongs to one
 * audio start, so an old notification cannot stop a later conversation. */
internal class VoiceSession {
    private var current: String? = null
    private var onEnd: (() -> Unit)? = null

    fun register(token: String, end: () -> Unit) {
        require(token.isNotBlank())
        check(current == null)
        current = token
        onEnd = end
    }

    fun owns(token: String?) = token != null && current == token

    fun release(token: String?): Boolean {
        if (!owns(token)) return false
        current = null
        onEnd = null
        return true
    }

    fun hangUp(token: String?) {
        val action = onEnd
        if (release(token)) action?.invoke()
    }
}

/** Mono, 48 kHz, 20 ms frames. Start with one Opus batch, and keep extra
 * headroom only after a real underrun. */
internal class VoicePlayout {
    private var batches = 0
    private var buffered = 0
    val primeFrames get() = if (batches == 0) 2880 else 4800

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
        fun fits(backlog: Long, incoming: Int) =
            incoming in 1..MAX_FRAMES && backlog.coerceAtLeast(0) <= MAX_FRAMES - incoming
    }
}
