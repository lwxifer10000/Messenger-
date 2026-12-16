package io.github.nahida4479.ripplo.transport.lora

import org.json.JSONObject

/** Called under the transport's recovery lock. Deadlines use elapsed time, including sleep. */
internal class RadioRecovery {
    private val intervals = longArrayOf(15, 30, 60, 120, 300)
    private var streak = 0
    private var connectedAt: Long? = null
    private var lastProblem = ""
    private var interrupted = 0
    private var lastProblemAt = 0L
    private var retryAt = 0L
    private var revision = 0L
    var generation = 0L
        private set

    fun reset() {
        generation++
        revision++
        retryAt = 0L
        connectedAt = null
        lastProblem = ""
        lastProblemAt = 0L
        streak = 0
        interrupted = 0
    }

    fun due(now: Long) = now >= retryAt
    fun begin() {
        retryAt = 0L
        revision++
    }

    fun expedite(ticket: Long): Boolean {
        if (ticket != revision || retryAt == 0L) return false
        begin()
        return true
    }

    fun connected(now: Long) {
        begin()
        connectedAt = now
    }

    fun failed(reason: String, now: Long, wall: Long) {
        connectedAt?.let {
            interrupted++
            // A flapping station should not get the shortest delay indefinitely.
            if (now - it >= 60_000L) streak = 0
        }
        connectedAt = null
        lastProblem = reason
        lastProblemAt = wall
        val delay = when (reason) {
            "radio_busy", "ble_permission", "bluetooth_off" -> 300L
            else -> intervals[streak.coerceAtMost(intervals.lastIndex)]
        }
        if (streak < Int.MAX_VALUE) streak++
        retryAt = now + delay * 1000L
        revision++
    }

    fun describe(now: Long, wall: Long): JSONObject = JSONObject()
        .put("failures", if (connectedAt == null) streak else 0)
        .put("drops", interrupted)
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
