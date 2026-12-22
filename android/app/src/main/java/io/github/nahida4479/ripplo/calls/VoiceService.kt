package io.github.nahida4479.ripplo.calls

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.github.nahida4479.ripplo.platform.Notifier

/** Owns the system notification and CPU lease, never the microphone itself.
 * A service restart cannot create a call or turn on capture. */
class VoiceService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var running: String? = null
    private var wake: PowerManager.WakeLock? = null

    private val renew = object : Runnable {
        override fun run() {
            if (!session.owns(running)) return
            try {
                wake?.acquire(120000L)
                handler.postDelayed(this, 60000L)
            } catch (_: SecurityException) {
                // Voice can continue even if the device denies a CPU lock.
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val token = intent?.getStringExtra(TOKEN)
        if (token == null || !session.owns(token)) {
            if (!session.owns(running)) stopSelf(startId)
            return START_NOT_STICKY
        }
        try {
            val type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            ServiceCompat.startForeground(this, Notifier.ID_VOICE, Notifier.voice(this, token), type)
        } catch (_: RuntimeException) {
            session.release(token)
            stopSelf(startId)
            return START_NOT_STICKY
        }
        running = token
        active = this
        val power = getSystemService(PowerManager::class.java)
        if (wake == null) {
            wake = power?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Messenger:voice")?.apply {
                setReferenceCounted(false)
            }
        }
        handler.removeCallbacks(renew)
        renew.run()
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Keep the notification and explicit hangup action for a closed PiP.
        // Ordinary task removal still terminates the voice service.
        if (!session.keepsVoice()) stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        if (active === this) active = null
        handler.removeCallbacks(renew)
        wake?.let { if (it.isHeld) it.release() }
        wake = null
        session.hangUp(running)
        running = null
        super.onDestroy()
    }

    companion object {
        const val TOKEN = "voiceToken"
        const val END = "org.meshchat.messenger.END_VOICE"
        private val session = VoiceSession()
        private var active: VoiceService? = null
        internal fun keepsCamera() = session.keepsCamera()
        internal fun camera(token: String, label: String?): Boolean {
            val service = active ?: return false
            if (service.running != token || !session.owns(token)) return false
            if (label == null) session.allowCamera(token, false)
            return try {
                var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                if (label != null) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                ServiceCompat.startForeground(service, Notifier.ID_VOICE,
                    Notifier.voice(service, token, label), type)
                session.allowCamera(token, label != null)
            } catch (e: RuntimeException) {
                android.util.Log.w("VoiceService", e.javaClass.simpleName)
                false
            }
        }
        internal fun pictureInPicture() = session.pictureInPicture()
        internal fun returned() = session.returned()
        internal fun retainHost(release: () -> Unit) = session.retainHost(release)

        internal fun start(ctx: Context, token: String, end: () -> Unit) {
            session.register(token, end)
            try {
                ContextCompat.startForegroundService(ctx,
                    Intent(ctx, VoiceService::class.java).putExtra(TOKEN, token))
            } catch (_: RuntimeException) {
                // Some Android versions restrict starts when the caller
                // leaves the app before the other person answers.
                session.release(token)
            }
        }

        internal fun stop(ctx: Context, token: String) {
            if (session.release(token)) ctx.stopService(Intent(ctx, VoiceService::class.java))
        }

        internal fun hangUp(ctx: Context, token: String?) {
            if (!session.owns(token)) return
            ctx.stopService(Intent(ctx, VoiceService::class.java))
            session.hangUp(token)
        }
    }
}
