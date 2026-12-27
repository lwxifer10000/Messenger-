package io.github.nahida4479.ripplo.data

import androidx.core.content.edit
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import io.github.nahida4479.ripplo.mesh.Shared
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean

/** Reuse the foreground encrypted export and rotation. No Flutter engine or new grants. */
class BackupJobService : JobService() {
    private var running: AtomicBoolean? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val cancelled = AtomicBoolean()
        running = cancelled
        val ctx = applicationContext
        Thread({
            var retry = false
            try {
                synchronized(BackupExport.gate) {
                    if (cancelled.get()) return@synchronized
                    if (Shared.restoring(ctx)) {
                        retry = true
                        return@synchronized
                    }
                    val engine = BackupEngine(ctx)
                    val prefs = engine.prefs()
                    val folder = prefs.getString("folder", null) ?: return@synchronized
                    val now = System.currentTimeMillis()
                    if (!engine.enabled() || !BackupExport.due(now, prefs.getLong("lastAt", 0))) return@synchronized
                    try {
                        @Suppress("DEPRECATION")
                        val version = ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName
                        val meta = JSONObject().put("created", now).put("app", version)
                        BackupExport(ctx, cancelled::get).writeToFolder(folder, meta)
                        prefs.edit { remove("jobFailures") }
                    } catch (e: Exception) {
                        if (!cancelled.get()) {
                            val failures = prefs.getInt("jobFailures", 0)
                            retry = e !is BackupFormat.BackupException && BackupRotation.retryWrite(e, failures)
                            prefs.edit { putString("lastError", if (e is SecurityException) "permission" else "storage")
                                .putInt("jobFailures", if (retry) failures + 1 else 0) }
                        }
                    }
                }
            } catch (_: Exception) {
                retry = true
            } finally {
                mainExecutor.execute {
                    if (running === cancelled) {
                        running = null
                        jobFinished(params, retry)
                    }
                }
            }
        }, "Messenger-backup").start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running?.set(true)
        running = null
        return true
    }

    companion object {
        private const val ID = 4202
        fun sync(ctx: Context) {
            try {
                val jobs = ctx.getSystemService(JobScheduler::class.java) ?: return
                val engine = BackupEngine(ctx)
                if (!engine.enabled() || engine.prefs().getString("folder", null) == null) {
                    jobs.cancel(ID)
                } else if (jobs.getPendingJob(ID) == null) {
                    val result = jobs.schedule(JobInfo.Builder(ID, ComponentName(ctx, BackupJobService::class.java))
                        .setPeriodic(6 * 3600000L)
                        .setBackoffCriteria(900000L, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                        .setRequiresBatteryNotLow(true)
                        .setRequiresStorageNotLow(true)
                        .setPersisted(true)
                        .build())
                    if (result != JobScheduler.RESULT_SUCCESS) scheduleFailed(ctx)
                }
            } catch (_: RuntimeException) {
                scheduleFailed(ctx)
            }
        }

        private fun scheduleFailed(ctx: Context) {
            android.util.Log.w("Messenger", "Automatic backup scheduling unavailable")
            runCatching {
                BackupEngine(ctx).prefs().edit { putString("lastError", "failed") }
            }
        }
    }
}
