package io.github.nahida4479.ripplo.update

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import io.github.nahida4479.ripplo.bridge.RipploMeshPlugin
import io.github.nahida4479.ripplo.platform.Notifier

class InstallReceiver : BroadcastReceiver() {
    @Suppress("deprecation")
    override fun onReceive(ctx: Context?, intent: Intent?) {
        if (ctx == null || intent?.action != UpdateEngine.ACTION_INSTALL) return
        val auto = intent.getIntExtra(UpdateEngine.AUTO_SESSION, -1)
        val manual = intent.getIntExtra(UpdateEngine.MANUAL_SESSION, -1)
        val expected = if (auto >= 0) auto else manual
        if (expected < 0 || intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, expected) != expected) return
        if (manual >= 0 && (auto >= 0 || ctx.getSharedPreferences(UpdateEngine.PREFS, Context.MODE_PRIVATE)
                .getInt(UpdateEngine.MANUAL_SESSION, -1) != manual)) return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (auto >= 0) {
            val prefs = ctx.getSharedPreferences(UpdateEngine.PREFS, Context.MODE_PRIVATE)
            val retry = InstallRetry.read(prefs)
            if (retry.session != auto || (retry.stopped && status == PackageInstaller.STATUS_PENDING_USER_ACTION)) return
            UpdateEngine.automaticResult(ctx, auto, status)
            if (status != PackageInstaller.STATUS_PENDING_USER_ACTION) {
                Notifier.cancelAutoConfirm(ctx)
                return
            }
        }
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            val confirm: Intent? = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
            } else {
                intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            }
            if (confirm != null) {
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (auto >= 0 || RipploMeshPlugin.installCall == null || !RipploMeshPlugin.foreground) {
                    val posted = runCatching { Notifier.updateReady(ctx, confirm, expected, auto >= 0) }.getOrDefault(false)
                    if (!posted) {
                        if (auto >= 0) {
                            UpdateEngine.discardConfirmation(ctx, auto)
                        } else {
                            UpdateEngine.manualPromptFailed(ctx, manual, "cannot show installer")
                        }
                    }
                } else {
                    try {
                        ctx.startActivity(confirm)
                    } catch (e: RuntimeException) {
                        UpdateEngine.manualPromptFailed(ctx, manual, "cannot open installer")
                    }
                }
            } else if (auto >= 0) {
                UpdateEngine.discardConfirmation(ctx, auto)
            } else {
                UpdateEngine.manualPromptFailed(ctx, manual, "cannot open installer")
            }
            return
        }
        UpdateEngine.finishManual(ctx, manual, status == PackageInstaller.STATUS_SUCCESS, status, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE))
    }
}
