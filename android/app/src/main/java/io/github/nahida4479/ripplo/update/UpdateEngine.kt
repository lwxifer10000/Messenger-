package io.github.nahida4479.ripplo.update

import androidx.core.content.edit
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import io.github.nahida4479.ripplo.bridge.Call
import io.github.nahida4479.ripplo.bridge.RipploMeshPlugin
import io.github.nahida4479.ripplo.crypto.SignalCore
import io.github.nahida4479.ripplo.platform.Notifier
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import java.util.regex.Pattern
import org.json.JSONObject

internal object UpdateEngine {
    const val ACTION_INSTALL = "io.github.nahida4479.ripplo.INSTALL_RESULT"
    const val PREFS = "ripplo_update"
    // A scheduled job may wake before Flutter first runs after upgrading.
    const val AUTO_OPT_IN = "githubUpdateOptIn"
    val busy = AtomicBoolean()
    private const val RELEASES = "https://api.github.com/repos/lwxifer10000/Messenger-/releases"
    private const val LATEST = "$RELEASES/latest"
    private const val RELEASE_LIST = "$RELEASES?per_page=30"
    const val AUTO_SESSION = "ripplo.autoSession"
    const val MANUAL_SESSION = "ripplo.manualSession"
    private const val MANUAL_START = "ripplo.manualStart"

    @Synchronized
    fun automaticResult(ctx: Context, id: Int, status: Int) {
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val before = InstallRetry.read(prefs)
        val after = before.result(id, status, System.currentTimeMillis())
        if (after != before) after.save(prefs)
    }

    @Synchronized
    fun discardConfirmation(ctx: Context, id: Int) {
        // With no visible action Android would keep a live session that
        // nobody can approve. Leave the normal manual update path available.
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val state = InstallRetry.read(prefs)
        if (id < 0 || state.session != id || !state.awaitingUser) return
        // Preserve the session guard until Android confirms its release.
        state.copy(stopped = true).save(prefs)
        Notifier.cancelAutoConfirm(ctx)
        if (releaseInvisible(ctx, id)) {
            automaticResult(ctx, id, PackageInstaller.STATUS_FAILURE_BLOCKED)
        }
    }

    private const val MAX_APK = 300L * 1024 * 1024
    private val TAG: Pattern = Pattern.compile("^v(\\d+)\\.(\\d+)\\.(\\d+)")
    private val DEV_TAG: Pattern = Pattern.compile("^dev-(\\d+)$")
    private val SHA256 = Regex("[0-9a-f]{64}")
    private val SHA256_ANY_CASE = Regex("[0-9a-fA-F]{64}")
    private val WHITESPACE = Regex("\\s+")

    fun interface Progress {
        fun on(fraction: Double)
    }

    class Release(val tag: String, val apkUrl: String, val sha: String, val build: Long = 0L, val preview: Boolean = false)

    fun autoEnabled(ctx: Context): Boolean =
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(AUTO_OPT_IN, false)

    fun canInstall(ctx: Context): Boolean =
        ctx.packageManager.canRequestPackageInstalls()

    fun installedVersion(ctx: Context): String? =
        ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName

    fun newer(a: String, b: String): Boolean {
        val x = nums(a)
        val y = nums(b)
        for (i in 0 until 3) if (x[i] != y[i]) return x[i] > y[i]
        return false
    }

    private fun nums(v: String): IntArray {
        val m = TAG.matcher(if (v.startsWith("v")) v else "v$v")
        if (!m.find()) return intArrayOf(0, 0, 0)
        return intArrayOf(m.group(1)?.toIntOrNull() ?: 0, m.group(2)?.toIntOrNull() ?: 0, m.group(3)?.toIntOrNull() ?: 0)
    }

    fun isDev(ctx: Context): Boolean = ctx.packageName.endsWith(".dev")

    @Suppress("DEPRECATION")
    fun installedBuild(ctx: Context): Long {
        val pi = ctx.packageManager.getPackageInfo(ctx.packageName, 0)
        return pi.longVersionCode
    }

    private fun fetch(url: String): String? {
        val c = URL(url).openConnection() as HttpURLConnection
        c.connectTimeout = 15000
        c.readTimeout = 30000
        c.instanceFollowRedirects = false
        c.setRequestProperty("User-Agent", "Messenger-Android-Updater")
        c.setRequestProperty("Accept", "application/vnd.github+json")
        try {
            if (c.responseCode != 200) return null
            val bo = ByteArrayOutputStream()
            c.inputStream.use { input ->
                val buf = ByteArray(8192)
                var n: Int
                while (input.read(buf).also { n = it } > 0) {
                    bo.write(buf, 0, n)
                    if (bo.size() > 4 * 1024 * 1024) return null
                }
            }
            return bo.toString("UTF-8")
        } finally {
            c.disconnect()
        }
    }

    fun latest(ctx: Context): Release? {
        if (!isDev(ctx)) {
            val current = installedVersion(ctx) ?: return null
            val installed = "v$current"
            val feed = fetch(RELEASE_LIST)?.let { org.json.JSONArray(it) }
            val entries = (0 until (feed?.length() ?: 0)).mapNotNull { feed?.optJSONObject(it) }
                .filterNot { it.optBoolean("draft", false) }
            // Stable builds do not subscribe to the preview channel. An
            // older installed release may have fallen off the first page.
            val own = entries.firstOrNull { it.optString("tag_name") == installed }
                ?: if (entries.isNotEmpty() && TAG.matcher(installed).matches()) runCatching {
                    fetch("$RELEASES/tags/$installed")?.let { JSONObject(it) }
                }.getOrNull() else null
            val testing = own?.optString("tag_name") == installed &&
                own.optBoolean("prerelease", false) && !own.optBoolean("draft", false)
            var found: Release? = null
            for (entry in entries) {
                if (entry.optBoolean("prerelease", false) && !testing) continue
                val r = runCatching { parse(entry, null) }.getOrNull() ?: continue
                if (newer(r.tag, found?.tag ?: current)) found = r
            }
            if (found != null || entries.any { !it.optBoolean("prerelease", false) }) return found
            return fetch(LATEST)?.let { parse(JSONObject(it), null) }?.takeUnless { it.preview }
        }
        val body = fetch(RELEASE_LIST) ?: return null
        val list = org.json.JSONArray(body)
        var best: JSONObject? = null
        var top = -1L
        for (i in 0 until list.length()) {
            val r = list.getJSONObject(i)
            if (!r.optBoolean("prerelease", false)) continue
            val m = DEV_TAG.matcher(r.optString("tag_name"))
            if (!m.matches()) continue
            val n = m.group(1)!!.toLongOrNull() ?: continue
            if (n > top) {
                top = n
                best = r
            }
        }
        return best?.let { parse(it, top) }
    }

    private fun parse(j: JSONObject, build: Long?): Release? {
        val tag = j.getString("tag_name")
        if (j.optBoolean("draft", false) || build == null && !TAG.matcher(tag).matches()) return null
        val notes = j.optString("body", "")
        val suffix = if (build == null && notes.contains("<!-- messenger-abi -->")) {
            val abi = Build.SUPPORTED_ABIS.firstOrNull {
                it == "arm64-v8a"
            } ?: return null
            "-$abi"
        } else ""
        val name = "Messenger-$tag$suffix.apk"
        val assets = j.getJSONArray("assets")
        var apkUrl: String? = null
        var digest: String? = null
        for (i in 0 until assets.length()) {
            val a = assets.getJSONObject(i)
            if (name == a.optString("name")) {
                apkUrl = a.opt("browser_download_url") as? String
                digest = a.opt("digest") as? String
            }
        }
        apkUrl = ReleaseSource.resolve(tag, apkUrl, notes, suffix)
        val sha = if (digest != null && digest.startsWith("sha256:")) {
            digest.substring(7).lowercase(Locale.getDefault())
        } else {
            fromNotes(notes, name)
        }
        if (apkUrl == null || !apkUrl.startsWith("https://") || sha == null || !sha.matches(SHA256)) return null
        return Release(tag, apkUrl, sha, build ?: 0L, build == null && j.optBoolean("prerelease", false))
    }

    private fun fromNotes(body: String, name: String): String? {
        for (line in body.split("\n")) {
            val p = line.trim { it <= ' ' }.split(WHITESPACE)
            if (p.size == 2 && p[1] == name && p[0].matches(SHA256_ANY_CASE)) return p[0].lowercase(Locale.getDefault())
        }
        return null
    }

    private class Deferred : Exception()

    private fun requireIdle(ctx: Context) {
        if (!autoEnabled(ctx) || !RipploMeshPlugin.idleForUpdate()) throw Deferred()
    }

    fun apply(ctx: Context, url: String?, sha: String?, progress: Progress?, call: Call?, autoTag: String? = null) {
        ReleaseSource.validate(url)
        if (sha == null || !sha.matches(SHA256)) throw IllegalArgumentException("invalid_update")
        // The shared busy flag protects the whole download. Reconcile first
        // so an unacknowledged system prompt cannot cost another APK download.
        if (call != null && (!reconcile(ctx, true) || !reconcile(ctx, false))) throw Exception("busy")
        val source = requireNotNull(url)
        val apk = ReleaseDownload.target(ctx.cacheDir, sha)
        ReleaseDownload.fetch(apk, sha, MAX_APK, { offset -> openApk(source, offset) }) {
            progress?.on(it)
        }
        var deferred = false
        try {
            verifyCerts(ctx, apk, source)
            progress?.on(1.0)
            if (call == null) requireIdle(ctx)
            install(ctx, apk, call, autoTag)
        } catch (e: Deferred) {
            deferred = true
            throw e
        } finally {
            if (!deferred) apk.delete()
        }
    }

    private fun openApk(url: String, offset: Long): HttpURLConnection {
        var next = URL(url)
        for (hop in 0..3) {
            val c = next.openConnection() as HttpURLConnection
            c.connectTimeout = 15000
            c.readTimeout = 30000
            c.instanceFollowRedirects = false
            c.setRequestProperty("Accept-Encoding", "identity")
            if (offset > 0) c.setRequestProperty("Range", "bytes=$offset-")
            var accepted = false
            try {
                when (c.responseCode) {
                    200, 206, 416 -> {
                        accepted = true
                        return c
                    }
                    301, 302, 303, 307, 308 -> {
                        val target = c.getHeaderField("Location") ?: throw Exception("download failed")
                        next = URL(next, target)
                        ReleaseSource.checkRedirect(next)
                    }
                    else -> throw Exception("download failed")
                }
            } finally {
                if (!accepted) c.disconnect()
            }
        }
        throw Exception("download failed")
    }

    @Suppress("DEPRECATION")
    private fun certs(pi: PackageInfo): Set<String> {
        val sigs = (pi.signingInfo ?: throw Exception("no signature")).apkContentsSigners
        if (sigs == null || sigs.isEmpty()) throw Exception("no signature")
        return sigs.mapTo(HashSet()) { SignalCore.hex(MessageDigest.getInstance("SHA-256").digest(it.toByteArray())) }
    }

    @Suppress("DEPRECATION")
    private fun verifyCerts(ctx: Context, apk: File, url: String) {
        val pm = ctx.packageManager
        val flags = PackageManager.GET_SIGNING_CERTIFICATES
        val archive = pm.getPackageArchiveInfo(apk.absolutePath, flags)
        if (archive == null || ctx.packageName != archive.packageName) throw Exception("wrong package")
        val installed = pm.getPackageInfo(ctx.packageName, flags)
        if (certs(archive) != certs(installed)) throw Exception("signature mismatch")
        if (archive.longVersionCode <= installed.longVersionCode) throw Exception("old_update")
        ReleaseSource.checkVersion(url, isDev(ctx), archive.versionName, archive.longVersionCode)
    }

    @Synchronized
    fun finishManual(ctx: Context, id: Int, ok: Boolean, status: Int, message: String?) {
        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (id < 0 || p.getInt(MANUAL_SESSION, -1) != id) return
        p.edit { remove(MANUAL_SESSION).remove(MANUAL_START) }
        runCatching { Notifier.cancelManualConfirm(ctx) }
        RipploMeshPlugin.installResult(ok, status, message)
    }

    @Synchronized
    fun manualPromptFailed(ctx: Context, id: Int, message: String) {
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (id < 0 || prefs.getInt(MANUAL_SESSION, -1) != id) return
        // The confirmation could not be displayed. If Android still owns
        // a live or non-abandonable session, keep tracking it for reconcile.
        if (releaseInvisible(ctx, id)) finishManual(ctx, id, false, -1, message)
        else RipploMeshPlugin.installResult(false, -1, message)
    }

    private fun releaseInvisible(ctx: Context, id: Int): Boolean =
        runCatching {
            val pi = ctx.packageManager.packageInstaller
            val info = pi.getSessionInfo(id) ?: return@runCatching pi.mySessions.none { it.sessionId == id }
            if (info.installerPackageName != ctx.packageName || info.appPackageName != ctx.packageName ||
                info.isActive || info.isStaged) return@runCatching false
            pi.abandonSession(id)
            pi.getSessionInfo(id) == null && pi.mySessions.none { it.sessionId == id }
        }.getOrDefault(false)

    @Synchronized
    private fun reconcile(ctx: Context, manual: Boolean): Boolean {
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val pi = ctx.packageManager.packageInstaller
        val now = System.currentTimeMillis()
        val state = if (manual) {
            InstallRetry(session = prefs.getInt(MANUAL_SESSION, -1),
                changed = prefs.getLong(MANUAL_START, 0), awaitingUser = true)
        } else InstallRetry.read(prefs)
        if (state.session < 0) return true
        val info = pi.getSessionInfo(state.session)
        val listed = info == null && pi.mySessions.any { it.sessionId == state.session }
        if (listed) return false
        if (manual && state.missingManual(now, info == null, listed)) {
            finishManual(ctx, state.session, false, -1, "installer timed out")
            return true
        }
        val action = state.recovery(now, info != null,
            info != null && info.installerPackageName == ctx.packageName && info.appPackageName == ctx.packageName,
            info?.isActive == true, info?.isStaged == true, info?.isSealed == true)
        if (action == InstallRetry.Recovery.WAIT) return false
        if (info != null) {
            // Operate on our recorded session only. A refusal to abandon or
            // an asynchronous release must never start a parallel install.
            if (!releaseInvisible(ctx, state.session)) return false
        }
        if (manual) {
            finishManual(ctx, state.session, false, -1, "installer timed out")
        } else {
            val result = if (action == InstallRetry.Recovery.MANUAL)
                PackageInstaller.STATUS_FAILURE_ABORTED else PackageInstaller.STATUS_FAILURE_TIMEOUT
            automaticResult(ctx, state.session, result)
            Notifier.cancelAutoConfirm(ctx)
        }
        return true
    }

    private fun install(ctx: Context, apk: File, call: Call?, autoTag: String?) {
        val pi = ctx.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(ctx.packageName)
        params.setRequireUserAction(
            if (call == null) PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED
            else PackageInstaller.SessionParams.USER_ACTION_REQUIRED
        )
        val id = pi.createSession(params)
        try {
            pi.openSession(id).use { session ->
                FileInputStream(apk).use { input ->
                    session.openWrite("base.apk", 0, apk.length()).use { os ->
                        val buf = ByteArray(65536)
                        var n: Int
                        while (input.read(buf).also { n = it } > 0) os.write(buf, 0, n)
                        session.fsync(os)
                    }
                }
                val i = Intent(ctx, InstallReceiver::class.java).setAction(ACTION_INSTALL)
                if (call == null) {
                    i.putExtra(AUTO_SESSION, id)
                } else {
                    val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                    check(p.edit().putInt(MANUAL_SESSION, id)
                        .putLong(MANUAL_START, System.currentTimeMillis()).commit())
                    RipploMeshPlugin.installCall = call
                    i.putExtra(MANUAL_SESSION, id)
                }
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                val pending = PendingIntent.getBroadcast(ctx, id, i, flags)
                // A call may have started while copying the APK into the session.
                if (call == null) {
                    requireIdle(ctx)
                    val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                    synchronized(this) {
                        InstallRetry.read(prefs)
                            .submitted(requireNotNull(autoTag), id, System.currentTimeMillis())
                            .save(prefs, durable = true)
                    }
                    // If the app became active during the durable write, undo
                    // the uncommitted reservation without counting a failure.
                    try {
                        requireIdle(ctx)
                    } catch (e: Deferred) {
                        val state = InstallRetry.read(prefs)
                        if (state.session == id) state.copy(session = -1, changed = 0).save(prefs)
                        throw e
                    }
                }
                session.commit(pending.intentSender)
                if (call != null) {
                    // Release an orphaned Flutter waiter, not a live system
                    // session. The persisted id still guards future attempts.
                    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                        if (p.getInt(MANUAL_SESSION, -1) == id && RipploMeshPlugin.installCall === call) {
                            RipploMeshPlugin.installResult(false, -1, "installer timed out")
                        }
                    }, InstallRetry.MANUAL_WAIT)
                }
            }
        } catch (e: Exception) {
            if (call != null) {
                RipploMeshPlugin.installCall = null
                val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                if (p.getInt(MANUAL_SESSION, -1) == id) {
                    p.edit { remove(MANUAL_SESSION).remove(MANUAL_START) }
                }
            }
            runCatching { pi.abandonSession(id) }
            throw e
        }
    }

    fun background(ctx: Context) {
        if (!autoEnabled(ctx) || RipploMeshPlugin.foreground || RipploMeshPlugin.installCall != null || !busy.compareAndSet(false, true)) return
        val sp = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        var tag: String? = null
        try {
            requireIdle(ctx)
            if (!reconcile(ctx, true) || !reconcile(ctx, false)) return
            val r = latest(ctx)
            val fresh = r != null && (if (isDev(ctx)) r.build > installedBuild(ctx) else newer(r.tag, installedVersion(ctx)!!))
            if (r == null || !fresh || r.tag == sp.getString("attempted", "")) return
            val state = InstallRetry.read(sp)
            if (!state.eligible(r.tag, System.currentTimeMillis(), false)) return
            tag = r.tag
            // Preview updates must be selected by the user in Messenger.
            if (r.preview || !canInstall(ctx)) {
                if (r.tag != sp.getString("notified", "")) {
                    sp.edit { putString("notified", r.tag) }
                    Notifier.updateAvailable(ctx, r.tag)
                }
                return
            }
            requireIdle(ctx)
            apply(ctx, r.apkUrl, r.sha, null, null, r.tag)
        } catch (e: Exception) {
            if (tag != null && e !is Deferred) {
                InstallRetry.read(sp).failed(tag, System.currentTimeMillis()).save(sp)
            }
        } finally {
            busy.set(false)
        }
    }
}
