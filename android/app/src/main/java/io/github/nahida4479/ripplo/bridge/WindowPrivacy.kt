package io.github.nahida4479.ripplo.bridge

/** Main-thread state. Leaving recovery must never turn off App Lock protection. */
internal class WindowPrivacy {
    var lock = false
    var recovery = false
    val secure get() = lock || recovery

    private var clip: String? = null
    private var until = 0L

    fun copied(label: String, now: Long) {
        clip = label
        until = now + LIFETIME
    }

    fun expired(now: Long) = clip != null && now >= until
    fun owns(label: String) = clip == label
    fun forget() { clip = null }

    companion object {
        const val LIFETIME = 60_000L
    }
}
