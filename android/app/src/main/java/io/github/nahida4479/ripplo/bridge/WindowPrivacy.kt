package io.github.nahida4479.ripplo.bridge

/** Main-thread state. Leaving recovery must never turn off App Lock protection. */
internal class WindowPrivacy {
    var shield = false
    var lock = false
    var recovery = false
    val secure get() = shield || lock || recovery

    // A failed enable must not authorize recovery. Revoke even if the
    // previous activity has disappeared before its flags could be cleared.
    fun applyRecovery(on: Boolean, applyFlags: (Boolean) -> Unit) {
        recovery = false
        applyFlags(shield || lock || on)
        recovery = on
    }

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
