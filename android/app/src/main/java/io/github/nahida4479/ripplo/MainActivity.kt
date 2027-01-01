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
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.android.FlutterFragment
import io.github.nahida4479.ripplo.calls.VoiceService
import io.github.nahida4479.ripplo.mesh.MeshService
import io.github.nahida4479.ripplo.data.LegacyCleanup
import io.github.nahida4479.ripplo.data.TemporaryCache
import io.github.nahida4479.ripplo.update.UpdateEngine
import io.flutter.embedding.engine.FlutterEngine
import io.github.nahida4479.ripplo.bridge.RipploMeshPlugin
import java.lang.ref.WeakReference

// Keep one authenticated isolate for an active call, location share or foreground inbox.
// Never retain the Activity or start a competing database owner.
class CallHostFragment : FlutterFragment() {
    override fun shouldDestroyEngineWithHost(): Boolean =
        (activity as? MainActivity)?.keepingEngine != true && super.shouldDestroyEngineWithHost()
}

class MainActivity : FlutterFragmentActivity() {
    internal var keepingEngine = false
        private set
    private var mesh = RipploMeshPlugin()

    override fun createFlutterFragment(): FlutterFragment {
        val defaults = super.createFlutterFragment()
        return CallHostFragment().apply { arguments = defaults.arguments }
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine? = retained?.engine

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (retained == null && !isChangingConfigurations) {
            val host = EngineHost(flutterEngine, mesh)
            val voice = pipId != null && VoiceService.retainHost { releaseLater(host) }
            if (voice || LiveLocationService.running() || holdInbox(host)) {
                retained = host
                keepingEngine = true
            }
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private var resumed = false
    private var pip: MethodChannel? = null
    private var pipId: String? = null
    private var prepared: Pair<String, PictureInPictureParams>? = null

    // A screen-off transition can reach onStop before the keyguard is shown.
    private fun pipLocked() =
        getSystemService(KeyguardManager::class.java)?.isKeyguardLocked == true ||
            getSystemService(PowerManager::class.java)?.isInteractive == false

    private fun supportsPip() =
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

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
        // Enter only after the explicit lock and session checks below.
        val rect = android.graphics.Rect()
        val visible = window.decorView.getGlobalVisibleRect(rect)
        return PictureInPictureParams.Builder().setAspectRatio(Rational(1, 1))
            .setAutoEnterEnabled(false)
            .apply {
                if (visible && !rect.isEmpty) {
                    val side = minOf(rect.width(), rect.height())
                    val left = rect.centerX() - side / 2
                    val top = rect.centerY() - side / 2
                    setSourceRectHint(android.graphics.Rect(left, top, left + side, top + side))
                }
            }
            .setActions(listOf(
                action(if (muted) "unmute" else "mute", mic,
                    if (muted) android.R.drawable.ic_btn_speak_now else android.R.drawable.ic_lock_silent_mode),
                action("end", end, android.R.drawable.ic_menu_close_clear_cancel)
            )).build()
    }

    private fun bindPip(engine: FlutterEngine) {
        pip = MethodChannel(engine.dartExecutor.binaryMessenger, "messenger/callPip").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (!supportsPip()) {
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
                        "clear" -> {
                            if (prepared?.first == id) prepared = null
                            true
                        }
                        "prepare", "enter", "update" -> {
                            if (id.isNullOrBlank()) return@runCatching false
                            val config = params(id, call.argument<Boolean>("muted") == true,
                                requireNotNull(call.argument<String>("mic")), requireNotNull(call.argument<String>("end")))
                            if (call.method == "prepare") {
                                prepared = id to config
                                true
                            } else if (call.method == "update") {
                                if (pipId != id || !isInPictureInPictureMode) return@runCatching false
                                setPictureInPictureParams(config)
                                true
                            } else {
                                if (pipLocked() || !resumed || isFinishing || isInPictureInPictureMode) return@runCatching false
                                pipId = id
                                enterPictureInPictureMode(config)
                            }
                        }
                        else -> false
                    }
                }.getOrDefault(false)
                if (call.method == "enter" && ok) VoiceService.pictureInPicture()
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
        VoiceService.returned()
        pip?.invokeMethod("exit", id)
    }

    private class EngineHost(val engine: FlutterEngine, val mesh: RipploMeshPlugin)

    companion object {
        private var retained: EngineHost? = null
        private fun installPlugins(flutterEngine: FlutterEngine, mesh: RipploMeshPlugin) {
            flutterEngine.plugins.add(mesh)
            io.github.nahida4479.ripplo.bridge.TorInstaller.register(flutterEngine)
            flutterEngine.plugins.add(io.github.nahida4479.ripplo.calls.RtcBridge())
            flutterEngine.plugins.add(ChatLocationPlugin { locationEnded() })
            flutterEngine.plugins.add(io.github.nahida4479.ripplo.bridge.ChatDocuments())
            flutterEngine.plugins.add(io.github.nahida4479.ripplo.bridge.EmbeddedPlayer())
            flutterEngine.plugins.add(io.github.nahida4479.ripplo.bridge.VideoPreviewPlugin())
        }

        // Called on the main looper after the service has verified the saved
        // identity. The Activity adopts this same engine on the next launch.
        internal fun resumeInbox(context: Context, attempt: Int = 0): Boolean {
            if (retained != null || current?.get() != null ||
                !MobileDevice.supported(context.packageManager::hasSystemFeature)) return true
            var created: FlutterEngine? = null
            try {
                val engine = FlutterEngine(context)
                created = engine
                val host = EngineHost(engine, RipploMeshPlugin(resumingInbox = true))
                installPlugins(engine, host.mesh)
                retained = host
                releaseWithService(host)
                engine.dartExecutor.executeDartEntrypoint(
                    io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint(
                        io.flutter.FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                        "inboxMain"
                    )
                )
                watchInbox(context, host, attempt)
                return true
            } catch (e: RuntimeException) {
                if (created != null && retained?.engine === created) {
                    retained = null
                    MeshService.onInboxStopped = null
                }
                try {
                    created?.destroy()
                } catch (cleanup: RuntimeException) {
                    android.util.Log.w("Messenger", "Inbox cleanup failed " + cleanup.javaClass.simpleName)
                }
                android.util.Log.w("Messenger", "Inbox startup failed: " + e.javaClass.simpleName)
                return false
            }
        }

        // A service-created engine is not ready merely because Dart started.
        // Never retire the UI engine or interrupt voice or live GPS.
        private fun watchInbox(context: Context, host: EngineHost, attempt: Int) {
            val delay = io.github.nahida4479.ripplo.mesh.PersistentInboxPolicy.watchDelay(attempt)
            ui.postDelayed({
                if (retained !== host || current?.get() != null || host.mesh.inboxReady ||
                    !MeshService.active) return@postDelayed
                val native = io.github.nahida4479.ripplo.mesh.MeshEngine.get(context)
                if (!native.background()) return@postDelayed
                if (host.mesh.hasLiveVoice() || LiveLocationService.running() ||
                    !native.canBootstrapInbox(true, false)) {
                    watchInbox(context, host, attempt)
                    return@postDelayed
                }
                retained = null
                MeshService.onInboxStopped = null
                host.engine.destroy()
                retryInbox(context, minOf(attempt + 1, 3))
            }, delay)
        }

        private fun retryInbox(context: Context, attempt: Int) {
            if (retained != null || current?.get() != null || !MeshService.active ||
                !io.github.nahida4479.ripplo.mesh.MeshEngine.get(context).canBootstrapInbox(true, false)) return
            if (!resumeInbox(context, attempt)) {
                ui.postDelayed({ retryInbox(context, 3) }, 300000L)
            }
        }

        private fun holdInbox(host: EngineHost): Boolean {
            if (!host.mesh.keepsInbox()) return false
            releaseWithService(host)
            return true
        }

        private fun releaseWithService(host: EngineHost) {
            MeshService.onInboxStopped = {
                if (retained === host && !LiveLocationService.running()) {
                    retained = null
                    host.engine.destroy()
                }
            }
        }

        private fun locationEnded() {
            val host = retained ?: return
            if (!VoiceService.retainHost { releaseLater(host) }) releaseLater(host)
        }

        private fun releaseLater(host: EngineHost) {
            // Let the audioStop reply and final call signalling finish first.
            ui.postDelayed({
                if (retained === host && !LiveLocationService.running() && !holdInbox(host)) {
                    retained = null
                    host.engine.destroy()
                }
            }, 2000L)
        }

        private var current: WeakReference<MainActivity>? = null
        const val PIP_ACTION = "org.meshchat.messenger.PIP_ACTION"
        internal fun pipAction(uri: Uri?) {
            val host = current?.get() ?: return
            val path = uri?.pathSegments ?: return
            if (!host.isInPictureInPictureMode ||
                path.size != 2 || path.first() != host.pipId) return
            if (path.last() == "unmute" && host.pipLocked()) return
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
        if (!MobileDevice.supported(packageManager::hasSystemFeature)) {
            super.onCreate(savedInstanceState)
            val ro = resources.configuration.locales[0].language == "ro"
            val requirement = if (ro) "Messenger necesită un telefon sau o tabletă cu Android 12 sau mai nou."
                else "Messenger requires a phone or tablet with Android 12 or later."
            android.widget.Toast.makeText(this, requirement, android.widget.Toast.LENGTH_LONG).show()
            finishAndRemoveTask()
            return
        }
        val app = applicationContext
        kotlin.concurrent.thread(name = "storage-cleanup") {
            LegacyCleanup.retire(app)
            runCatching { TemporaryCache.prune(app.cacheDir, UpdateEngine.busy) }
        }
        current = WeakReference(this)
        val relayId = lockedRelayId(intent)
        showOverLock(intent)
        super.onCreate(savedInstanceState)
        coverRelay(relayId)
        if (android.os.Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        if (!MobileDevice.supported(packageManager::hasSystemFeature)) return
        val host = retained
        if (host != null && host.engine === flutterEngine) {
            retained = null
            MeshService.onInboxStopped = null
            mesh = host.mesh
            VoiceService.returned()
            bindPip(flutterEngine)
            return
        }
        super.configureFlutterEngine(flutterEngine)
        val privateApp = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "org.meshchat.messenger/private-call").setMethodCallHandler { call, result ->
            if (call.method != "prepare" || !privateApp.packageName.endsWith(".dev")) {
                result.notImplemented()
            } else {
                try {
                    val transport = call.arguments as String
                    require(transport == "veilid" || transport == "lokinet")
                    val app = privateApp
                    val runtime = Class.forName("org.meshchat.calls.PrivateRuntime")
                    if (transport == "veilid") {
                        runtime.getMethod("initialize", android.content.Context::class.java).invoke(null, app)
                    }
                    val dir = java.io.File(app.noBackupFilesDir, "calls/$transport")
                    check(dir.mkdirs() || dir.isDirectory)
                    result.success(dir.absolutePath)
                } catch (_: Exception) {
                    result.error("unavailable", null, null)
                } catch (_: LinkageError) {
                    result.error("unavailable", null, null)
                }
            }
        }
        bindPip(flutterEngine)
        installPlugins(flutterEngine, mesh)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (!resumed || isFinishing ||
            pipId != null || isInPictureInPictureMode || !mesh.hasLiveVoice()) return
        val (id, config) = prepared ?: return
        if (pipLocked()) return
        pipId = id
        if (runCatching { enterPictureInPictureMode(config) }.getOrDefault(false)) {
            VoiceService.pictureInPicture()
            pip?.invokeMethod("entered", id)
        } else {
            pipId = null
        }
    }

    override fun onPause() {
        super.onPause()
        resumed = false
        mesh.onHostPause(pipId != null)
    }

    override fun onStop() {
        prepared = null
        pipId?.let {
            pip?.invokeMethod(if (pipLocked()) "lock" else "dismiss", it)
        }
        mesh.stopPipVideo()
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        if (!isInPictureInPictureMode) leavePip()
        val km = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager?
        if (km != null && !km.isKeyguardLocked) { overLock(false); clearCover() }
        mesh.onHostResume()
    }

    override fun onNewIntent(intent: Intent) {
        coverRelay(lockedRelayId(intent))
        showOverLock(intent)
        super.onNewIntent(intent)
    }

    private var cover: android.view.View? = null
    private var coveredId: String? = null

    private fun lockedRelayId(intent: Intent?): String? {
        val token = intent?.getStringExtra("ripplo.answer") ?: return null
        return io.github.nahida4479.ripplo.platform.Opener.lockedRelay(token)
    }

    private fun coverRelay(id: String?) {
        if (id == null) return
        if (getSystemService(KeyguardManager::class.java)?.isKeyguardLocked != true) return
        val mask = android.view.View(this).apply {
            setBackgroundColor(android.graphics.Color.BLACK)
            isClickable = true
        }
        addContentView(mask, android.view.ViewGroup.LayoutParams(-1, -1))
        clearCover()
        cover = mask
        coveredId = id
        mask.postDelayed({
            if (cover === mask) {
                overLock(false)
                if (getSystemService(KeyguardManager::class.java)?.isKeyguardLocked == true) finish()
                else clearCover()
            }
        }, 8000L)
    }

    private fun clearCover() {
        cover?.let { (it.parent as? android.view.ViewGroup)?.removeView(it) }
        cover = null
        coveredId = null
    }

    internal fun revealCall(id: String) {
        if (id == coveredId) clearCover()
    }

    private fun showOverLock(intent: Intent?) {
        if (intent == null || !RipploMeshPlugin.callTokenValid(intent.getStringExtra("ripplo.answer"))) return
        overLock(true)
    }

    private fun overLock(on: Boolean) {
        setShowWhenLocked(on)
        setTurnScreenOn(on)
    }

    override fun onDestroy() {
        if (current?.get() === this) current = null
        pip?.setMethodCallHandler(null)
        pip = null
        super.onDestroy()
    }
}
