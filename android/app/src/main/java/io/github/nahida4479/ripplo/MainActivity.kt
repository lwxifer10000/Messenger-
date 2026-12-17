package io.github.nahida4479.ripplo

import android.app.KeyguardManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.net.Uri
import android.util.Rational
import io.flutter.plugin.common.MethodChannel
import io.github.nahida4479.ripplo.calls.CallActionReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.github.nahida4479.ripplo.bridge.RipploMeshPlugin
import java.lang.ref.WeakReference

class MainActivity : FlutterFragmentActivity() {
    private val mesh = RipploMeshPlugin()
    private var resumed = false
    private var pip: MethodChannel? = null
    private var pipId: String? = null

    private fun supportsPip() = Build.VERSION.SDK_INT >= 26 &&
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    @android.annotation.TargetApi(26)
    private fun params(id: String, muted: Boolean, mic: String, end: String): PictureInPictureParams {
        fun action(name: String, label: String, icon: Int): RemoteAction {
            val intent = Intent(this, CallActionReceiver::class.java).apply {
                action = PIP_ACTION
                data = Uri.Builder().scheme("messenger").authority("pip")
                    .appendPath(id).appendPath(name).build()
            }
            val pending = PendingIntent.getBroadcast(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
            return RemoteAction(Icon.createWithResource(this, icon), label, label, pending)
        }
        return PictureInPictureParams.Builder().setAspectRatio(Rational(1, 1))
            .setActions(listOf(
                action(if (muted) "unmute" else "mute", mic,
                    if (muted) android.R.drawable.ic_btn_speak_now else android.R.drawable.ic_lock_silent_mode),
                action("end", end, android.R.drawable.ic_menu_close_clear_cancel)
            )).build()
    }

    private fun bindPip(engine: FlutterEngine) {
        pip = MethodChannel(engine.dartExecutor.binaryMessenger, "messenger/callPip").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (!supportsPip() || Build.VERSION.SDK_INT < 26) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                val id = call.argument<String>("id")
                val ok = runCatching {
                    when (call.method) {
                        "supported" -> true
                        "finish" -> {
                            if (id == pipId && pipId != null && isInPictureInPictureMode) {
                                moveTaskToBack(true)
                            }
                            true
                        }
                        "enter", "update" -> {
                            if (id.isNullOrBlank()) return@runCatching false
                            val config = params(id, call.argument<Boolean>("muted") == true,
                                requireNotNull(call.argument<String>("mic")), requireNotNull(call.argument<String>("end")))
                            if (call.method == "update") {
                                if (pipId != id || !isInPictureInPictureMode) return@runCatching false
                                setPictureInPictureParams(config)
                                true
                            } else {
                                val locked = getSystemService(KeyguardManager::class.java)?.isKeyguardLocked == true
                                if (locked || !resumed || isFinishing || isInPictureInPictureMode) return@runCatching false
                                pipId = id
                                enterPictureInPictureMode(config)
                            }
                        }
                        else -> false
                    }
                }.getOrDefault(false)
                if (call.method == "enter" && !ok && !isInPictureInPictureMode) pipId = null
                result.success(ok)
            }
        }
    }

    override fun onPictureInPictureModeChanged(inPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPictureInPictureMode, newConfig)
        if (!inPictureInPictureMode && resumed) leavePip()
    }

    private fun leavePip() {
        val id = pipId ?: return
        pipId = null
        pip?.invokeMethod("exit", id)
    }

    companion object {
        private var current: WeakReference<MainActivity>? = null
        const val PIP_ACTION = "org.meshchat.messenger.PIP_ACTION"
        internal fun pipAction(uri: Uri?) {
            val host = current?.get() ?: return
            val path = uri?.pathSegments ?: return
            if (Build.VERSION.SDK_INT < 26 || !host.isInPictureInPictureMode ||
                path.size != 2 || path.first() != host.pipId) return
            if (path.last() in setOf("mute", "unmute", "end")) {
                host.pip?.invokeMethod(path.last(), host.pipId)
            }
        }

        private val ui = Handler(Looper.getMainLooper())

        @JvmStatic
        fun armOverLock(ctx: Context, ms: Long) {
            val km = ctx.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager?
            if (km == null || !km.isKeyguardLocked) return
            ui.post { current?.get()?.overLock(true) }
            ui.postDelayed({ current?.get()?.let { if (!it.resumed) it.overLock(false) } }, ms)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        current = WeakReference(this)
        showOverLock(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        bindPip(flutterEngine)
        flutterEngine.plugins.add(mesh)
        flutterEngine.plugins.add(io.github.nahida4479.ripplo.calls.RtcBridge())
        flutterEngine.plugins.add(io.github.nahida4479.ripplo.sms.SmsBridge())
        flutterEngine.plugins.add(ChatLocationPlugin())
        flutterEngine.plugins.add(io.github.nahida4479.ripplo.bridge.ChatDocuments())
        flutterEngine.plugins.add(io.github.nahida4479.ripplo.bridge.VideoPreviewPlugin())
        flutterEngine.plugins.add(io.github.nahida4479.ripplo.bridge.SimActions())
    }

    override fun onPause() {
        super.onPause()
        resumed = false
        mesh.onHostPause(pipId != null)
    }

    override fun onStop() {
        // A visible PiP is paused but not stopped. Screen lock and dismissal
        // must always release capture of local video.
        mesh.stopPipVideo()
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        if (Build.VERSION.SDK_INT >= 26 && !isInPictureInPictureMode) leavePip()
        val km = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager?
        if (km != null && !km.isKeyguardLocked) overLock(false)
        mesh.onHostResume()
    }

    override fun onNewIntent(intent: Intent) {
        showOverLock(intent)
        super.onNewIntent(intent)
    }

    private fun showOverLock(intent: Intent?) {
        if (intent == null || !RipploMeshPlugin.callTokenValid(intent.getStringExtra("ripplo.answer"))) return
        overLock(true)
    }

    private fun overLock(on: Boolean) {
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(on)
            setTurnScreenOn(on)
        } else if (on) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
    }

    override fun onDestroy() {
        if (current?.get() === this) current = null
        pip?.setMethodCallHandler(null)
        pip = null
        super.onDestroy()
    }
}
