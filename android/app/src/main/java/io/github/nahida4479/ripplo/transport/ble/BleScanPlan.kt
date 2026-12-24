package io.github.nahida4479.ripplo.transport.ble

/** All times are elapsed milliseconds. The scanner stays on between refreshes. */
internal class BleScanPlan {
    companion object {
        fun advertisingChangeDue(age: Long, saver: Boolean) =
            age >= (if (saver) 15_000L else 5_000L)
    }

    private var started = 0L
    private var lastHit = 0L
    private var lowPower = false
    private var retryAt = 0L
    private var failures = 0
    private var failed = false

    @Synchronized fun start(now: Long, low: Boolean) {
        started = now
        lowPower = low
        lastHit = now
        retryAt = 0L
        failed = false
    }

    @Synchronized fun hit(now: Long) {
        lastHit = now
        if (!failed) failures = 0
    }

    // One restart per scan cycle, even when both 1M and Coded report an error.
    @Synchronized fun failure(now: Long, throttled: Boolean) {
        if (!failed) {
            if (now - started >= 60_000L) failures = 0
            failures = (failures + 1).coerceAtMost(4)
            failed = true
            retryAt = now + minOf(60_000L, 8_000L shl (failures - 1))
        }
        if (throttled) retryAt = maxOf(retryAt, now + 30_000L)
    }

    @Synchronized fun delay(now: Long) = (maxOf(started + 2500L, retryAt) - now).coerceAtLeast(0L)

    @Synchronized fun canRescan(now: Long) = now - started >= 10_000L && now >= retryAt

    @Synchronized fun refresh(now: Long, low: Boolean, saver: Boolean): Boolean {
        if (failed) return now >= retryAt
        // Keep scanning during rapid foreground changes in battery saver.
        if (lowPower != low) return !saver || now - started >= 15_000L
        val idle = when {
            saver -> 180_000L
            low -> 90_000L
            else -> 45_000L
        }
        return now - started >= 300_000L || now - lastHit >= idle
    }
}
