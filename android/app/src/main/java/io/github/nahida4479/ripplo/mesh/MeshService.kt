package io.github.nahida4479.ripplo.mesh

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.github.nahida4479.ripplo.platform.Diag
import io.github.nahida4479.ripplo.platform.Notifier

class MeshService : Service() {
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            ServiceCompat.startForeground(this, Notifier.ID_RELAY, Notifier.relay(this), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } catch (e: RuntimeException) {
            Diag.w("service foreground start refused: $e")
            stopSelf()
            return START_NOT_STICKY
        }
        active = true
        val engine = MeshEngine.get(this)
        // The radio engine may outlive the Flutter inbox after service
        // recreation. resumeFromPrefs is synchronized and reuses a live engine.
        if (!engine.isRunning() || engine.background()) {
            // Keystore access and transport startup can block after boot.
            engine.rx.execute {
                if (!active) return@execute
                val resumed = try {
                    engine.resumeFromPrefs()
                } catch (e: Exception) {
                    Diag.w("mesh resume failed " + e.javaClass.simpleName)
                    false
                }
                if (resumed) {
                    android.os.Handler(mainLooper).post {
                        if (active && engine.isRunning() && engine.background()) {
                            io.github.nahida4479.ripplo.MainActivity.resumeInbox(applicationContext)
                        }
                    }
                } else if (!engine.isRunning()) stopSelf(startId)
            }
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val engine = MeshEngine.get(this)
        if (!engine.background()) {
            engine.stop()
            stopSelf()
        }
    }

    override fun onDestroy() {
        Diag.w("service destroyed")
        active = false
        val release = onInboxStopped
        onInboxStopped = null
        release?.invoke()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        internal var onInboxStopped: (() -> Unit)? = null
        @Volatile
        var active = false
            private set

        fun launch(ctx: Context) {
            if (active) return
            try {
                ContextCompat.startForegroundService(ctx, Intent(ctx, MeshService::class.java))
            } catch (e: RuntimeException) {
                Diag.w("mesh service launch refused " + e.javaClass.simpleName)
            }
        }
    }
}
