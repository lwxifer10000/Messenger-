package io.github.nahida4479.ripplo.mesh

internal enum class IdleProfile {
    NORMAL, BALANCED, SAVER;

    companion object {
        fun choose(mode: String, screenOn: Boolean, charging: Boolean): IdleProfile = when {
            screenOn || charging || mode == PowerPolicy.ALWAYS -> NORMAL
            mode == PowerPolicy.SAVER -> SAVER
            else -> BALANCED
        }
    }

    // One tick is five seconds. Stay below the 12s stale threshold on fast links.
    fun pingDue(medium: String, tick: Int): Boolean = when (medium) {
        "lora" -> false // LoraLink is local. LoraSession maintains the real radio.
        "ble" -> tick % 3 == 0
        else -> this == NORMAL || tick % 2 == 0
    }
}

/** Share elapsed-realtime deadlines between periodic probes and transport recovery. */
internal class WifiDiscovery {
    private var last: Long? = null

    @Synchronized fun mark(now: Long) {
        last = now
    }

    @Synchronized fun reserve(now: Long, profile: IdleProfile, probe: Boolean): Boolean {
        val gap = when (profile) {
            IdleProfile.NORMAL -> if (probe) 8_000L else 95_000L
            IdleProfile.BALANCED -> 180_000L
            IdleProfile.SAVER -> 600_000L
        }
        val previous = last
        if (previous != null && now - previous < gap) return false
        last = now
        return true
    }
}
