package io.github.nahida4479.ripplo.mesh

internal object PersistentInboxPolicy {
    // Two fast repairs, then back off without an alarm or wake lock.
    fun watchDelay(attempt: Int) = when {
        attempt < 2 -> 90000L
        attempt == 2 -> 300000L
        else -> 900000L
    }

    // Only the current service request can schedule another attempt.
    fun retryDelay(attempt: Int, enabled: Boolean, transient: Boolean): Long? =
        if (enabled && transient && attempt in 0..3) 2000L shl (attempt * 2) else null

    // Bound delayed cold retries, including a final ten-minute grace period. Saturating at 4 would
    // accidentally keep the foreground service alive indefinitely on failure.
    fun nextAttempt(attempt: Int) = minOf(6, attempt + 1)

    // A running mesh alone does not mean that the Flutter inbox is running.
    // No alarm or wake lock. Opt-out and a superseding request cancel this check.
    fun inboxRetry(attempt: Int, enabled: Boolean, transient: Boolean, running: Boolean): Long? =
        retryDelay(attempt, enabled, transient)
            ?: when {
                !enabled || !transient -> null
                attempt == 4 || (running && attempt > 4) -> 300_000L
                attempt == 5 -> 600_000L
                else -> null
            }

    // Authentication is still required by resumeFromPrefs. Nearby discovery
    // is a separate opt-in and is never enabled by an inbox restart.
    fun keepPrevious(enabled: Boolean, authenticated: ByteArray?, current: ByteArray) =
        enabled && current.contentEquals(authenticated)

    // Bind a pending revalidation to both the existing ciphertext and
    // requested identity. The comparison never replaces Keystore.open.
    fun binding(saved: String, current: ByteArray): String {
        val digest = java.security.MessageDigest.getInstance("SHA-256")
        digest.update(saved.toByteArray(Charsets.UTF_8))
        return java.util.Base64.getEncoder().encodeToString(digest.digest(current))
    }

    fun matches(saved: String, pending: String?, opened: ByteArray) =
        opened.size == 16 && (pending == null || pending == binding(saved, opened))

    fun resume(enabled: Boolean, sealedTag: String?) =
        enabled && !sealedTag.isNullOrBlank()

    // This authorizes startup of the existing inbox only. Android permissions
    // and the application's screen lock are evaluated independently.
    fun canBootstrap(serviceEngine: Boolean, attached: Boolean, active: Boolean,
                     running: Boolean, enabled: Boolean, authenticated: ByteArray?, current: ByteArray?) =
        serviceEngine && !attached && active && running && enabled &&
            current?.size == 16 && current.contentEquals(authenticated)

    fun retain(enabled: Boolean, serviceActive: Boolean, running: Boolean, initialized: Boolean) =
        enabled && serviceActive && running && initialized
}
