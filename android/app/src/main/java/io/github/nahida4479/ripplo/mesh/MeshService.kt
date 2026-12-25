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
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    @Volatile private var request = -1

    private fun resume(engine: MeshEngine, id: Int, attempt: Int) {
        engine.rx.execute {
            if (request != id || !active) return@execute
            var transient = false
            val resumed = try {
                engine.resumeFromPrefs()
            } catch (e: Exception) {
                Diag.w("mesh resume failed " + e.javaClass.simpleName)
                transient = true
                false
            }
            handler.post {
                if (request != id || !active) return@post
                if (resumed && engine.isRunning() && engine.background()) {
                    if (io.github.nahida4479.ripplo.MainActivity.resumeInbox(applicationContext)) return@post
                    transient = true
                }
                val delay = PersistentInboxPolicy.inboxRetry(attempt, engine.background(), transient, engine.isRunning())
                if (delay != null) {
                    val retry = Runnable {
                        waiting = null
                        if (request == id && active && engine.background()) resume(engine, id, PersistentInboxPolicy.nextAttempt(attempt))
                        else if (request == id && !engine.isRunning()) stopSelf(id)
                    }
                    if (delay >= 30000L) {
                        if (!registered) registered = runCatching {
                            ContextCompat.registerReceiver(this, unlock, android.content.IntentFilter(Intent.ACTION_USER_PRESENT),
                                ContextCompat.RECEIVER_NOT_EXPORTED)
                            true
                        }.getOrDefault(false)
                        waiting = retry
                    }
                    handler.postDelayed(retry, delay)
                } else if (!engine.isRunning()) stopSelf(id)
            }
        }
    }

    // Only during an existing user-enabled foreground service. No alarm,
    // extra service start, or authentication bypass on unlock.
    private var waiting: Runnable? = null
    private var registered = false
    private val unlock = object : android.content.BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != Intent.ACTION_USER_PRESENT) return
            val task = waiting ?: return
            handler.removeCallbacks(task)
            task.run()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            ServiceCompat.startForeground(this, Notifier.ID_RELAY, Notifier.relay(this), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } catch (e: RuntimeException) {
            Diag.w("service foreground start refused: $e")
            stopSelf()
            return START_NOT_STICKY
        }
        active = true
        request = startId
        waiting = null
        handler.removeCallbacksAndMessages(null)
        val engine = MeshEngine.get(this)
        if (!engine.isRunning() || engine.background()) resume(engine, startId, 0)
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
        request = -1
        waiting = null
        handler.removeCallbacksAndMessages(null)
        if (registered) unregisterReceiver(unlock)
        registered = false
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
