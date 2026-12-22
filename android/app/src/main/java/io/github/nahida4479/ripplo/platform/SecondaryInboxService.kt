package io.github.nahida4479.ripplo.platform

import android.app.Service
import android.content.Intent
import android.os.IBinder
import android.util.Log

/** Keeps the existing process available. Never starts another engine or reads PINs. */
class SecondaryInboxService : Service() {
    companion object {
        @Volatile var running = false
            private set
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            startForeground(4183, Notifier.inboxStatus(this))
            running = true
        } catch (e: RuntimeException) {
            Log.w("InboxService", e.javaClass.simpleName)
            running = false
            stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        getSystemService(android.app.NotificationManager::class.java)?.cancel(4184)
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
