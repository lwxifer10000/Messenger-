package io.github.nahida4479.ripplo.mesh

internal object PersistentInboxPolicy {
    // Authentication is still required by resumeFromPrefs. Nearby discovery
    // is a separate opt-in and is never enabled by an inbox restart.
    fun resume(enabled: Boolean, sealedTag: String?) =
        enabled && !sealedTag.isNullOrBlank()

    fun retain(enabled: Boolean, serviceActive: Boolean, running: Boolean, initialized: Boolean) =
        enabled && serviceActive && running && initialized
}
