package io.github.nahida4479.ripplo.mesh

internal object PersistentInboxPolicy {
    fun resume(enabled: Boolean, nearbyPaused: Boolean, sealedTag: String?) =
        enabled && !nearbyPaused && !sealedTag.isNullOrBlank()

    fun retain(enabled: Boolean, serviceActive: Boolean, running: Boolean, initialized: Boolean) =
        enabled && serviceActive && running && initialized
}
