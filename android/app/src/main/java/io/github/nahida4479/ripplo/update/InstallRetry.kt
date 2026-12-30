package io.github.nahida4479.ripplo.update

import android.content.SharedPreferences
import android.content.pm.PackageInstaller

/** One automatic install at a time. Never interpret a submitted session as success. */
internal data class InstallRetry(
    val tag: String = "",
    val session: Int = -1,
    val changed: Long = 0,
    val failures: Int = 0,
    val awaitingUser: Boolean = false,
    val stopped: Boolean = false,
) {
    companion object {
        const val HOUR = 3_600_000L
        const val MANUAL_WAIT = 15 * 60_000L

        fun read(p: SharedPreferences) = InstallRetry(
            tag = p.getString("retryRelease", null) ?: p.getString("failTag", "").orEmpty(),
            session = p.getInt("retrySession", -1),
            changed = p.getLong("retryChanged", 0L),
            failures = p.getInt("fails", 0).coerceIn(0, 3),
            awaitingUser = p.getBoolean("retryAwaiting", false),
            stopped = p.getBoolean("retryStopped", false),
        )
    }

    fun save(p: SharedPreferences, durable: Boolean = false) {
        val edit = p.edit().putString("retryRelease", tag).putInt("retrySession", session)
            .putLong("retryChanged", changed).putInt("fails", failures)
            .putBoolean("retryAwaiting", awaitingUser).putBoolean("retryStopped", stopped)
            .remove("failTag")
        if (durable) check(edit.commit()) else edit.apply()
    }

    // When the OS has dropped a manual request there is no confirmation
    // left to display. A user retry can proceed after the waiter expires.
    fun missingManual(now: Long, absent: Boolean, listed: Boolean) =
        session >= 0 && absent && !listed && now - changed >= MANUAL_WAIT

    fun staleReservation(now: Long, isSealed: Boolean): Boolean =
        session >= 0 && !isSealed && !awaitingUser && now - changed >= 24 * HOUR

    // A terminal result can be lost when Android kills the process.
    // Never disturb an active/staged install or silently accept a prompt.
    fun recovery(now: Long, present: Boolean, ours: Boolean, active: Boolean,
                 staged: Boolean, isSealed: Boolean): Recovery {
        if (session < 0) return Recovery.FREE
        val age = now - changed
        if (present && (!ours || active || staged)) return Recovery.WAIT
        if (stopped && !present) return Recovery.MANUAL
        val timeout = if (present && isSealed) 48 * HOUR else 24 * HOUR
        if (age in 0L until timeout || age in (-24 * HOUR) until 0L) return Recovery.WAIT
        return if (awaitingUser) Recovery.MANUAL else Recovery.RETRY
    }

    enum class Recovery { FREE, WAIT, RETRY, MANUAL }

    fun eligible(candidate: String, now: Long, sessionLive: Boolean): Boolean {
        // Never start a second session over a pending Android confirmation.
        if (session >= 0 && sessionLive) return false
        if (candidate != tag) return true
        if (stopped || awaitingUser) return false
        // Recover if the process died without a terminal intent. Ignore clock
        // rollback beyond a day instead of suppressing updates indefinitely.
        val elapsed = now - changed
        if (elapsed < -24 * HOUR) return true
        val hours = when {
            session >= 0 -> 24
            failures >= 3 -> 168
            failures == 2 -> 24
            failures == 1 -> 6
            else -> 0
        }
        return elapsed >= hours * HOUR
    }

    fun failed(candidate: String, now: Long): InstallRetry {
        val count = if (candidate == tag && failures < 3) failures + 1 else 1
        return InstallRetry(candidate, changed = now, failures = count)
    }

    fun submitted(candidate: String, id: Int, now: Long) =
        InstallRetry(candidate, id, now, if (candidate == tag) failures else 0)

    fun result(id: Int, status: Int, now: Long): InstallRetry {
        if (id < 0 || id != session) return this
        if (stopped) return if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) this
            else copy(session = -1, changed = now, awaitingUser = false)
        return when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> copy(awaitingUser = true, changed = now)
            PackageInstaller.STATUS_FAILURE, PackageInstaller.STATUS_FAILURE_STORAGE,
            PackageInstaller.STATUS_FAILURE_TIMEOUT -> failed(tag, now)
            // Includes success, explicit cancellation, policy blocks, invalid
            // or incompatible packages. Leave manual updates available.
            else -> InstallRetry(tag, changed = now, stopped = true)
        }
    }
}
