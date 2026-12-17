package io.github.nahida4479.ripplo.update

import io.github.nahida4479.ripplo.data.LegacyCleanup
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.github.nahida4479.ripplo.MainActivity
import io.github.nahida4479.ripplo.platform.Notifier

class UpdatedReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context?, intent: Intent?) {
        if (Intent.ACTION_MY_PACKAGE_REPLACED != intent!!.action) return
        if (UpdateEngine.autoEnabled(ctx!!)) UpdateJobService.schedule(ctx)
        val pending = goAsync()
        kotlin.concurrent.thread(name = "legacy-cleanup") {
            try { LegacyCleanup.retire(ctx.applicationContext) } finally { pending.finish() }
        }
        Notifier.updated(ctx)
        try {
            ctx.startActivity(Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (ignored: RuntimeException) {
        }
    }
}
