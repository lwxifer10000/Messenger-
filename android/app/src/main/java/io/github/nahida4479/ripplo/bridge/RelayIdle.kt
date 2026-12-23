package io.github.nahida4479.ripplo.bridge

internal enum class RelayIdle {
    KEEP, RECHECK, SERVICE_ONLY, GRACE, SUSPEND;

    companion object {
        fun decide(enabled: Boolean, foreground: Boolean, running: Boolean,
                   voice: Boolean, pip: Boolean, transfer: Boolean, elapsed: Boolean) = when {
            enabled -> KEEP
            voice || pip || transfer -> RECHECK
            foreground || !running -> SERVICE_ONLY
            !elapsed -> GRACE
            else -> SUSPEND
        }
    }
}
