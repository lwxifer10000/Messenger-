package io.github.nahida4479.ripplo.mesh

internal object PersistentInboxPolicy {
    // Only the current service request can schedule another attempt.
    fun retryDelay(attempt: Int, enabled: Boolean, transient: Boolean): Long? =
        if (enabled && transient && attempt in 0..3) 2000L shl (attempt * 2) else null

    // Authentication is still required by resumeFromPrefs. Nearby discovery
    // is a separate opt-in and is never enabled by an inbox restart.
    fun keepPrevious(enabled: Boolean, authenticated: ByteArray?, current: ByteArray) =
        enabled && current.contentEquals(authenticated)

    fun resume(enabled: Boolean, sealedTag: String?) =
        enabled && !sealedTag.isNullOrBlank()

    fun retain(enabled: Boolean, serviceActive: Boolean, running: Boolean, initialized: Boolean) =
        enabled && serviceActive && running && initialized
}
