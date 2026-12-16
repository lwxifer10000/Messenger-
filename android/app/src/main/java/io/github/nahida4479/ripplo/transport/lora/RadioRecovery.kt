package io.github.nahida4479.ripplo.transport.lora

import org.json.JSONObject
import io.github.nahida4479.ripplo.mesh.PowerPolicy

// Limit discovery only. Connected radios keep the normal protocol timers.
internal enum class RadioSearch(val key: String, val floorSeconds: Long) {
    NORMAL("normal", 15), QUIET("quiet", 45), SAVER("saver", 90);

    companion object {
        fun choose(mode: String, screen: Boolean, charging: Boolean) = when {
            mode == PowerPolicy.ALWAYS -> NORMAL
            mode == PowerPolicy.SAVER -> SAVER
            !screen && !charging -> QUIET
            else -> NORMAL
        }
    }
}

/** Called under the transport's recovery lock. Deadlines use elapsed time, including sleep. */
internal class RadioRecovery {
    companion object {
        // A delayed UI action must not affect a replacement transport in this process.
        private val tickets = java.util.concurrent.atomic.AtomicLong()
    }
    private val intervals = longArrayOf(15, 30, 60, 120, 300)
    private var streak = 0
    private var delayIndex = 0
    private var connectedAt: Long? = null
    private var lastProblem = ""
    private var interrupted = 0
    private var lastProblemAt = 0L
    private var retryAt = 0L
    private var revision = 0L
    private var failureTime = 0L
    private var baseSeconds = 0L
    private var checkAfter = 0L
    private var paused = false
    private var reconnects = 0
    private var lostLink = false
    var search = RadioSearch.NORMAL
        private set

    private fun deadline() = failureTime + maxOf(search.floorSeconds, baseSeconds) * 1000L

    fun adapt(profile: RadioSearch): Boolean {
        if (profile == search) return false
        search = profile
        if (!paused && retryAt > 0) retryAt = deadline()
        return true
    }

    fun pause(ticket: Long, now: Long): Boolean {
        if (ticket != revision || paused || retryAt == 0L || due(now)) return false
        paused = true
        retryAt = now + 30L * 60L * 1000L
        revision = tickets.incrementAndGet()
        return true
    }

    // Reuse the engine tick. No alarm, discovery or new wake lock. A foreground
    // permission change can be checked immediately without bypassing other delays.
    fun bluetoothRestored(now: Long, foreground: Boolean, available: () -> Boolean): Boolean {
        if (paused || due(now) || (lastProblem != "bluetooth_off" && lastProblem != "ble_permission")) return false
        if (!foreground && now < checkAfter) return false
        checkAfter = now + 15_000L
        if (!available()) return false
        begin()
        return true
    }

    var generation = 0L
        private set

    fun reset() {
        generation++
        revision = tickets.incrementAndGet()
        retryAt = 0L
        connectedAt = null
        lastProblem = ""
        lastProblemAt = 0L
        streak = 0
        delayIndex = 0
        interrupted = 0
        reconnects = 0
        lostLink = false
        paused = false
        checkAfter = 0L
    }

    fun due(now: Long) = now >= retryAt
    fun begin() {
        paused = false
        retryAt = 0L
        revision = tickets.incrementAndGet()
    }

    fun expedite(ticket: Long): Boolean {
        if (ticket != revision || retryAt == 0L) return false
        begin()
        return true
    }

    fun connected(now: Long) {
        begin()
        if (lostLink) reconnects++
        lostLink = false
        connectedAt = now
    }

    fun failed(reason: String, now: Long, wall: Long) {
        connectedAt?.let {
            interrupted++
            lostLink = true
            // A flapping station should not get the shortest delay indefinitely.
            if (now - it >= 60_000L) {
                streak = 0
                delayIndex = 0
            }
        }
        connectedAt = null
        lastProblem = reason
        lastProblemAt = wall
        paused = false
        failureTime = now
        checkAfter = now + 5000L
        baseSeconds = when (reason) {
            "radio_busy", "ble_permission", "bluetooth_off" -> 300L
            else -> intervals[delayIndex]
        }
        // Waiting for the phone adapter is not a failed attempt at the station.
        // On restoration, start at the current power profile's minimum delay.
        delayIndex = if (reason == "bluetooth_off" || reason == "ble_permission") 0
            else (delayIndex + 1).coerceAtMost(intervals.lastIndex)
        if (streak < Int.MAX_VALUE) streak++
        retryAt = deadline()
        revision = tickets.incrementAndGet()
    }

    fun describe(now: Long, wall: Long): JSONObject = JSONObject()
        .put("failures", if (connectedAt == null) streak else 0)
        .put("drops", interrupted)
        .put("reconnects", reconnects)
        .put("searchProfile", search.key)
        .put("paused", paused)
        .put("lastIssue", lastProblem)
        .put("issueAt", lastProblemAt)
        .put("onlineSince", connectedAt?.let { wall - (now - it) } ?: 0L)
        .put("retryAt", if (retryAt > 0) wall + (retryAt - now).coerceAtLeast(0L) else 0L)
        .put("ticket", if (retryAt > 0) revision.toString() else "")
}

/** The LAN discovery lock serializes access. Short retries still use mDNS and remembered radios. */
internal class RadioSearchBudget {
    private var next = 0L
    fun allow(now: Long, manual: Boolean): Boolean {
        if (!manual && now < next) return false
        next = now + 300_000L
        return true
    }
}
