package io.github.nahida4479.ripplo.bridge

import android.content.Context
import android.content.Intent
import android.net.Uri
import java.security.MessageDigest

/** Only Android keeps the URI. The local lease identifies our exact grant
 * by hash and grant time. Never adopt or release another feature's grant. */
internal object XftpSources {
    private const val READ = Intent.FLAG_GRANT_READ_URI_PERMISSION
    private const val TTL = 7L * 24 * 3600000
    private val valid = Regex("[a-f0-9]{32}")
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("xf231", Context.MODE_PRIVATE)
    private fun code(uri: Uri, time: Long) =
        android.util.Base64.encodeToString(MessageDigest.getInstance("SHA-256")
            .digest("$time/$uri".toByteArray()), android.util.Base64.NO_WRAP)

    @Synchronized fun retain(ctx: Context, id: String, uri: Uri): Boolean {
        if (!valid.matches(id) || uri.scheme != "content" || prefs(ctx).contains(id)) return false
        val resolver = ctx.contentResolver
        if (resolver.persistedUriPermissions.any { it.uri == uri }) return false
        resolver.takePersistableUriPermission(uri, READ)
        try {
            val grant = resolver.persistedUriPermissions.single { it.uri == uri && it.isReadPermission }
            val value = code(uri, grant.persistedTime)
            if (prefs(ctx).edit().putString(id, value).commit()) return true
        } catch (_: Exception) { /* revoke an untracked grant below */ }
        resolver.releasePersistableUriPermission(uri, READ)
        return false
    }

    // A paused lease is still valid. Do not expose the URI or clear the pause
    // until the user actually chooses to resume this series.
    internal enum class Status { MISSING, PAUSED, READY }
    internal fun status(hasGrant: Boolean, age: Long, paused: Boolean, explicit: Boolean): Status =
        when {
            !hasGrant || age !in 0L until TTL -> Status.MISSING
            paused && !explicit -> Status.PAUSED
            else -> Status.READY
        }

    @Synchronized fun reopen(ctx: Context, id: String, explicit: Boolean): Pair<Status, Uri?> {
        val grant = lookup(ctx, id) ?: return Status.MISSING to null
        val decision = status(grant.isReadPermission, System.currentTimeMillis() - grant.persistedTime,
            prefs(ctx).getBoolean("pause/$id", false), explicit)
        return decision to grant.uri.takeIf { decision == Status.READY }
    }

    private fun lookup(ctx: Context, id: String): android.content.UriPermission? {
        if (!valid.matches(id)) return null
        val hash = prefs(ctx).getString(id, null) ?: return null
        if (active && prefs(ctx).getBoolean("pause/$id", false)) return null
        return ctx.contentResolver.persistedUriPermissions.firstOrNull {
            it.isReadPermission && code(it.uri, it.persistedTime) == hash
        }
    }

    @Synchronized fun pause(ctx: Context, id: String, paused: Boolean) {
        if (valid.matches(id) && prefs(ctx).contains(id)) {
            if (!prefs(ctx).edit().putBoolean("pause/$id", paused).commit()) forget(ctx, id)
        }
    }

    @Synchronized fun forget(ctx: Context, id: String) {
        if (!valid.matches(id) || !prefs(ctx).contains(id)) return
        lookup(ctx, id)?.let { ctx.contentResolver.releasePersistableUriPermission(it.uri, READ) }
        prefs(ctx).edit().remove(id).remove("pause/$id").commit()
    }

    @Synchronized fun expire(ctx: Context) {
        for (id in prefs(ctx).all.keys.filter { valid.matches(it) }) {
            if (reopen(ctx, id, false).first == Status.MISSING) forget(ctx, id)
        }
    }
}
