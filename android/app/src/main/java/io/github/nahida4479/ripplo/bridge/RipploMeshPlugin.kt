package io.github.nahida4479.ripplo.bridge

import io.github.nahida4479.ripplo.commitChanges
import androidx.core.net.toUri
import androidx.core.content.edit
import io.github.nahida4479.ripplo.data.BackupExport
import io.github.nahida4479.ripplo.data.BackupJobService
import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.NotificationManager
import android.app.usage.UsageStatsManager
import android.bluetooth.BluetoothManager
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.os.PersistableBundle
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import io.github.nahida4479.ripplo.platform.IncomingRing
import android.provider.DocumentsContract
import android.provider.Settings
import android.util.Base64
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.JSONMethodCodec
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import io.github.nahida4479.ripplo.calls.CallAudio
import io.github.nahida4479.ripplo.calls.VideoCamera
import io.github.nahida4479.ripplo.calls.DirectHost
import io.github.nahida4479.ripplo.calls.Ringer
import io.github.nahida4479.ripplo.crypto.SignalCore
import io.github.nahida4479.ripplo.data.BackupEngine
import io.github.nahida4479.ripplo.data.BackupRotation
import io.github.nahida4479.ripplo.data.BackupFormat
import io.github.nahida4479.ripplo.data.Inbox
import io.github.nahida4479.ripplo.data.BackupInspection
import io.github.nahida4479.ripplo.data.NativeStore
import io.github.nahida4479.ripplo.data.GallerySeen
import io.github.nahida4479.ripplo.mesh.MeshEngine
import io.github.nahida4479.ripplo.mesh.MeshService
import io.github.nahida4479.ripplo.mesh.PersistentInboxPolicy
import io.github.nahida4479.ripplo.mesh.Packet
import io.github.nahida4479.ripplo.mesh.Shared
import io.github.nahida4479.ripplo.platform.AppLock
import io.github.nahida4479.ripplo.platform.Diag
import io.github.nahida4479.ripplo.platform.Notifier
import io.github.nahida4479.ripplo.platform.Opener
import io.github.nahida4479.ripplo.update.UpdateEngine
import io.github.nahida4479.ripplo.update.ReleaseSource
import io.github.nahida4479.ripplo.update.UpdateJobService
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.FilterOutputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal class RipploMeshPlugin(private val resumingInbox: Boolean = false) :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    PluginRegistry.ActivityResultListener,
    PluginRegistry.RequestPermissionsResultListener,
    PluginRegistry.NewIntentListener,
    MeshEngine.Listener {
    @Volatile
    private var pendingShare: JSONObject? = null

    @Volatile
    private var pendingOpen: JSONObject? = null

    private fun interface SignalOp {
        fun run(core: SignalCore): JSONObject
    }

    private val privacy = WindowPrivacy()
    private var backupEngine: BackupEngine? = null
    private lateinit var engine: MeshEngine
    private lateinit var context: Context
    private lateinit var routeWatch: DefaultRouteWatch

    @Volatile
    private var drained = false

    @Volatile
    private var activity: Activity? = null
    private var binding: ActivityPluginBinding? = null
    private var methods: MethodChannel? = null
    private var updateIdle: MethodChannel? = null
    private var proximity: BluetoothProximity? = null
    private var events: EventChannel? = null
    private var callAudio: CallAudio? = null
    @Volatile private var voiceActive = false
    private var videoCamera: VideoCamera? = null
    private var directHost: DirectHost? = null

    @Volatile
    private var sink: EventChannel.EventSink? = null
    private val pending = ConcurrentHashMap<Int, Call>()

    private val handlers: Map<String, (Call) -> Unit> = mapOf(
        "start" to ::start,
        "stop" to ::stop,
        "send" to ::send,
        "sendApp" to ::sendApp,
        "getNeighbors" to ::getNeighbors,
        "drainInbox" to ::drainInbox,
        "confirmInbox" to ::confirmInbox,
        "getDbKey" to ::getDbKey,
        "selfHash" to ::selfHash,
        "installUpdate" to ::installUpdate,
        "setAutoUpdate" to ::setAutoUpdate,
        "requestBatteryExemption" to ::requestBatteryExemption,
        "keepAwake" to ::keepAwake,
        "endLockedCall" to ::endLockedCall,
        "lockedFrameReady" to ::lockedFrameReady,
        "requestFullScreen" to ::requestFullScreen,
        "startRing" to ::startRing,
        "stopRing" to ::stopRing,
        "takeOpen" to ::takeOpen,
        "takeShare" to ::takeShare,
        "isLocked" to ::isLocked,
        "fromPlay" to ::fromPlay,
        "playUpdate" to ::playUpdate,
        "getDeviceInfo" to ::getDeviceInfo,
        "getBleCaps" to ::getBleCaps,
        "getDiag" to ::getDiag,
        "deliveryHealth" to ::deliveryHealth,
        "deviceCheck212" to ::deviceCheck,
        "usageSample" to ::usageSample,
        "clearDiag" to ::clearDiag,
        "setHello" to ::setHello,
        "usbLog" to ::usbLog,
        "getTransports" to ::getTransports,
        "loraStatus" to ::loraStatus,
        "loraInfo" to ::loraInfo,
        "loraAtlas" to ::loraAtlas,
        "pickGeoJson" to ::pickGeoJson,
        "loraScan" to ::loraScan,
        "meshtasticText" to ::meshtasticText,
        "radioRetry" to ::radioRetry,
        "radioAlerts" to ::radioAlerts,
        "readRadio" to ::readRadio,
        "radioPhoto" to ::radioPhoto,
        "radioPoint" to ::radioPoint,
        "radioArchive" to ::radioArchive,
        "clearRadioArchive" to ::clearRadioArchive,
        "editChannel" to ::editChannel,
        "loraRetryConnection" to ::loraRetryConnection,
        "loraPauseConnection" to ::loraPauseConnection,
        "loraConnect" to ::loraConnect,
        "loraDisconnect" to ::loraDisconnect,
        "loraAuto" to ::loraAuto,
        "powerMode" to ::powerMode,
        "setPowerMode" to ::setPowerMode,
        "loraOnly" to ::loraOnly,
        "setLoraOnly" to ::setLoraOnly,
        "devConnect" to ::devConnect,
        "devDisconnect" to ::devDisconnect,
        "checkPermissions" to ::checkPermissions,
        "inboxReady" to { call ->
            if (resumingInbox && live === this) inboxReady = true
            call.resolve()
        },
        "requestPermissions" to ::requestPermissions,
        "dbPut" to ::dbPut,
        "dbPutMany" to ::dbPutMany,
        "dbGet" to ::dbGet,
        "dbHas" to ::dbHas,
        "dbRestoreBlob" to ::dbRestoreBlob,
        "dbRestoreBlobs" to ::dbRestoreBlobs,
        "dbRecoveryPage" to ::dbRecoveryPage,
        "dbXftpIntent" to ::dbXftpIntent,
        "dbDel" to ::dbDel,
        "dbKeys" to ::dbKeys,
        "dbAll" to ::dbAll,
        "dbByIdx" to ::dbByIdx,
        "dbFileVersions" to ::dbFileVersions,
        "dbGallerySeen" to ::dbGallerySeen,
        "dbCount" to ::dbCount,
        "authAvailable" to ::authAvailable,
        "authenticate" to ::authenticate,
        "screenShield" to ::screenShield,
        "notificationOptions" to ::notificationOptions,
        "alertStatus" to ::alertStatus,
        "setSecure" to ::setSecure,
        "secureRecovery" to ::secureRecovery,
        "copyRecovery" to ::copyRecovery,
        "copySensitive" to ::copySensitive,
        "backupStatus" to ::backupStatus,
        "backupEnable" to ::backupEnable,
        "backupShowCode" to ::backupShowCode,
        "backupDisable" to ::backupDisable,
        "backupChooseFolder" to ::backupChooseFolder,
        "backupCreate" to ::backupCreate,
        "backupRestore" to ::backupRestore,
        "backupTransition" to ::backupTransition,
        "signalInit" to ::signalInit,
        "signalInvite" to ::signalInvite,
        "signalAccept" to ::signalAccept,
        "signalProtected" to ::signalProtected,
        "signalUpgrade" to ::signalUpgrade,
        "signalEvidence" to ::signalEvidence,
        "signalSingle" to ::signalSingle,
        "signalValidate" to ::signalValidate,
        "signalAddContact" to ::signalAddContact,
        "signalSeal" to ::signalSeal,
        "signalOpen" to ::signalOpen,
        "signalProof" to ::signalProof,
        "signalSafetyNumber" to ::signalSafetyNumber,
        "signalForget" to ::signalForget,
        "groupNotice" to ::groupNotice,
        "notify" to ::notifyUser,
        "dismissConversation" to { call ->
            run(storeExec, call) {
                Notifier.dismissConversation(context, call.getString("chatId", ""))
                null
            }
        },
        "relayCallAlert" to ::relayCallAlert,
    )

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        privacy.shield = context.getSharedPreferences("window", Context.MODE_PRIVATE)
            .getBoolean("shield", false)
        backupExec.execute { synchronized(backupGate) { BackupJobService.sync(context) } }
        updateIdle = MethodChannel(binding.binaryMessenger, "messenger/update-idle")
        live = this
        Shared.onSessionChanged = { tag ->
            emit("signalSessionChanged", JSONObject().put("tag", tag))
        }
        routeWatch = DefaultRouteWatch(context, { emit("relayIdleExit", JSONObject()) }) { generation, kind, validated ->
            emit("networkRoute", JSONObject().put("generation", generation)
                .put("kind", kind).put("validated", validated))
        }
        engine = MeshEngine.get(context)
        engine.power.hostActivity(foreground, voiceActive)
        engine.setListener(this)
        Diag.sink = Diag.StageSink { medium, node, stage, detail ->
            if (activity == null) return@StageSink
            val o = JSONObject()
            o.put("medium", medium)
            o.put("node", node)
            o.put("stage", stage)
            o.put("detail", detail)
            o.put("at", System.currentTimeMillis())
            emit("devStage", o)
        }
        val m = MethodChannel(binding.binaryMessenger, "ripplo/mesh", JSONMethodCodec.INSTANCE)
        m.setMethodCallHandler(this)
        methods = m
        proximity = BluetoothProximity(context, binding.binaryMessenger, engine) {
            foreground && live === this && activity != null && !voiceActive
        }
        val e = EventChannel(binding.binaryMessenger, "ripplo/mesh/events", JSONMethodCodec.INSTANCE)
        e.setStreamHandler(this)
        events = e
        val ca = CallAudio(context, binding.binaryMessenger) { active ->
            voiceActive = active
            if (live === this) engine.power.hostActivity(foreground || visiblePip, active)
            if (!active) alertHandler.post { releaseIdleRelay() }
            if (live === this && !foreground) {
                if (active) attachInbox() else engine.setJsAttached(false)
            }
        }
        ca.attach()
        callAudio = ca
        directHost = DirectHost(context, binding.binaryMessenger, binding.textureRegistry, ca) {
            (foreground || visiblePip) && activity != null
        }
        videoCamera = VideoCamera(binding.binaryMessenger, engine::sendApp, engine::checkVideoPath, binding.textureRegistry) {
            if (foreground || visiblePip) activity else null
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        storeExec.execute {
            galleryScans.values.forEach { runCatching { it.close() } }
            galleryScans.clear()
        }
        alertHandler.removeCallbacks(nextDrain)
        alertHandler.removeCallbacksAndMessages(inboxRetryTag)
        alertHandler.removeCallbacks(idleCheck)
        routeWatch.stop()
        proximity?.detach()
        proximity = null
        methods?.setMethodCallHandler(null)
        methods = null
        updateIdle = null
        events?.setStreamHandler(null)
        events = null
        sink = null
        directHost?.detach()
        directHost = null
        callAudio?.detach()
        callAudio = null
        videoCamera?.detach()
        videoCamera = null
        if (live !== this) return
        clearRelayOffer()
        engine.power.hostActivity(false, false)
        live = null
        Shared.onSessionChanged = null
        Diag.sink = null
        Ringer.stop()
        engine.setJsAttached(false)
        engine.setListener(null)
        if (!engine.background()) engine.stop()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        bind(binding)
        readShare(binding.activity.intent)
        readOpen(binding.activity.intent)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        bind(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        unbind()
    }

    override fun onDetachedFromActivity() {
        pending.remove(REQ_INSTALL_SOURCE)?.reject("install_permission")
        unbind()
    }

    private fun bind(b: ActivityPluginBinding) {
        binding = b
        activity = b.activity
        if (privacy.secure) updatePrivacy(b.activity)
        b.addActivityResultListener(this)
        b.addRequestPermissionsResultListener(this)
        b.addOnNewIntentListener(this)
    }

    private fun unbind() {
        proximity?.stop()
        directHost?.pauseCamera()
        val b = binding
        if (b != null) {
            b.removeActivityResultListener(this)
            b.removeRequestPermissionsResultListener(this)
            b.removeOnNewIntentListener(this)
        }
        binding = null
        activity = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        attachInbox()
        routeWatch.start()
        if (pendingOpen != null) emit("open", JSONObject())
        if (pendingShare != null) emit("share", JSONObject())
    }

    override fun onCancel(arguments: Any?) {
        routeWatch.stop()
        sink = null
        if (live === this) engine.setJsAttached(false)
    }

    private fun emit(event: String, data: JSONObject) {
        Call.post {
            val s = sink
            if (s != null) s.success(JSONObject().put("event", event).put("data", data))
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val h = handlers[call.method]
        if (h == null) {
            result.notImplemented()
            return
        }
        val args = when (val a = call.arguments) {
            is JSONObject -> a
            is Map<*, *> -> JSONObject(a)
            else -> JSONObject()
        }
        val c = Call(args, result)
        // Window flags and recovery leases belong to the same UI thread.
        // Reply only after Android has applied the requested protection.
        if (call.method == "screenShield" || call.method == "notificationOptions" ||
            call.method == "secureRecovery" || call.method == "copyRecovery" ||
            call.method == "copySensitive") {
            Call.post {
                try { h(c) } catch (_: Exception) {
                    c.reject(if (call.method == "secureRecovery") "window_protection" else "failed")
                }
            }
            return
        }
        // Serialize notification actions with onNewIntent, pause and resume.
        if (call.method == "relayCallAlert" || call.method == "takeOpen" ||
            call.method == "startRing" || call.method == "stopRing") {
            Call.post {
                try { h(c) } catch (e: Exception) { c.reject("alert_failed") }
            }
            return
        }
        callExec.execute {
            try {
                h(c)
            } catch (e: Exception) {
                c.reject(e.message ?: "failed")
            }
        }
    }

    override fun onNewIntent(intent: Intent): Boolean {
        readShare(intent)
        readOpen(intent)
        return false
    }

    private fun readOpen(intent: Intent?) {
        if (intent == null) return
        val chat = intent.getStringExtra(Notifier.EXTRA_CHAT)
        val token = intent.getStringExtra(Notifier.EXTRA_ANSWER)
        intent.removeExtra(Notifier.EXTRA_CHAT)
        intent.removeExtra(Notifier.EXTRA_ANSWER)
        val radio = intent.getBooleanExtra(Notifier.EXTRA_RADIO, false)
        intent.removeExtra(Notifier.EXTRA_RADIO)
        if (radio && chat == null && token == null) {
            pendingOpen = JSONObject().put("radio",true)
            emit("open",JSONObject())
            return
        }
        if (chat == null || !CHAT_ID.matches(chat)) return
        val o = JSONObject()
        o.put("chatId", chat)
        val offer = Opener.redeem(token, chat)
        if (offer != null) {
            o.put("answer", offer.id)
            if (offer.relay) {
                o.put("relay", true)
                clearRelayOffer()
            }
        } else if (token != null) return
        pendingOpen = o
        emit("open", JSONObject())
    }

    private fun takeOpen(call: Call) {
        val s = pendingOpen
        // Launching MainActivity from a call action may precede onResume.
        // Wait for the visible activity before Dart tries to start the mic.
        if (s?.optBoolean("relay") == true && !foreground) return call.resolve()
        pendingOpen = null
        val r = JSONObject()
        if (s != null) r.put("open", s)
        call.resolve(r)
    }

    private fun deferOpen(item: Inbox.Item, missingKey: Boolean = false) {
        val token = item.receipt
        if (token == null) {
            engine.requeue(item)
            return
        }
        if (engine.deferInboxOpen(token, missingKey)) scheduleReleased(token, 15000L)
        else if (engine.allowLateRetry(token)) scheduleReleased(token, late = true)
        continueDrain()
    }

    private fun openedJson(item: Inbox.Item, key: ByteArray): JSONObject? =
        try {
            JSONObject(String(Shared.open(key, item.packet, "inbox"), Charsets.UTF_8)).apply {
                item.receipt?.let { put("inboxReceipt", it) }
                if (item.alertPending && optBoolean("alertRequested")) put("notified", false)
            }
        } catch (e: Exception) {
            if (item.receipt != null) deferOpen(item)
            null
        }

    private fun readShare(intent: Intent?) {
        if (intent == null || intent.action != Intent.ACTION_SEND) return
        val type = intent.type?.substringBefore(';')?.lowercase()
        // The sharesheet may deliver styled text, ClipData or a URL. Never
        // dereference a URI to obtain text or import HTML formatting.
        val text: String?
        val stream: Uri?
        try {
            val item = intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)
            @Suppress("DEPRECATION")
            val extra: Uri? = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            val asText = type?.startsWith("text/") == true
            val url = (item?.uri ?: extra ?: intent.data)?.takeIf {
                asText && (it.scheme == "https" || it.scheme == "http") && !it.host.isNullOrBlank()
            }
            text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.takeIf { it.isNotBlank() }
                ?: item?.text?.toString()?.takeIf { asText && it.isNotBlank() }
                ?: url?.toString()
                ?: intent.getStringExtra(Intent.EXTRA_HTML_TEXT)?.takeIf { type == "text/html" }
                    ?.let { android.text.Html.fromHtml(it, android.text.Html.FROM_HTML_MODE_COMPACT).toString() }
            stream = if (asText) null else extra ?: item?.uri
        } catch (_: RuntimeException) {
            return
        }
        intent.action = Intent.ACTION_MAIN
        shareExec.execute {
            try {
                val o = JSONObject()
                if (stream != null) {
                    val authority = stream.authority
                    if (stream.scheme != "content" || authority == null || authority.startsWith(context.packageName)) return@execute
                    val mime = context.contentResolver.getType(stream) ?: type
                    if (mime == null || !(mime.startsWith("image/") || mime.startsWith("video/") || mime.startsWith("audio/"))) return@execute
                    val dir = File(context.cacheDir, "share")
                    dir.listFiles()?.forEach { it.delete() }
                    dir.mkdirs()
                    val out = File(dir, "s" + System.nanoTime())
                    var total = 0L
                    context.contentResolver.openInputStream(stream).use { input ->
                        FileOutputStream(out).use { os ->
                            if (input == null) return@execute
                            val buf = ByteArray(65536)
                            while (true) {
                                val n = input.read(buf)
                                if (n <= 0) break
                                total += n
                                if (total > 20L * 1024 * 1024) {
                                    out.delete()
                                    return@execute
                                }
                                os.write(buf, 0, n)
                            }
                        }
                    }
                    o.put("kind", if (mime.startsWith("image/")) "image" else if (mime.startsWith("video/")) "video" else "voice")
                    o.put("mime", mime)
                    o.put("path", out.absolutePath)
                } else if (text != null && text.trim { it <= ' ' }.isNotEmpty()) {
                    o.put("kind", "text")
                    o.put("text", text)
                } else {
                    return@execute
                }
                pendingShare = o
                emit("share", JSONObject())
            } catch (ignored: Exception) {
            }
        }
    }

    private fun takeShare(call: Call) {
        val s = pendingShare
        pendingShare = null
        val r = JSONObject()
        if (s != null) r.put("share", s)
        call.resolve(r)
    }

    private var relayOffer: IncomingRing.Offer? = null
    private var relayTimeout: Runnable? = null
    private val alertHandler = Handler(Looper.getMainLooper())

    private fun clearRelayOffer(missed: Boolean = false) {
        val offer = relayOffer ?: return
        relayOffer = null
        relayTimeout?.let { alertHandler.removeCallbacks(it) }
        relayTimeout = null
        val posted = Opener.finish(context, offer.peer, offer.id, true)
        if (posted != null && missed && !foreground) {
            Notifier.missedCall(context, offer.title, offer.peer)
        }
    }

    private fun relayCallAlert(call: Call) {
        val id = need(call, "id")
        val peer = need(call, "peer")
        val phase = need(call, "phase")
        if (live !== this || !CHAT_ID.matches(peer) || !Regex("[A-Za-z0-9+/]{11}=").matches(id)) {
            return call.reject("bad_args")
        }
        val old = relayOffer
        if (phase == "ringing") {
            if (old?.peer == peer && old.id == id) return call.resolve()
            clearRelayOffer()
            val title = call.getString("title")?.takeIf { it.isNotBlank() } ?: context.getString(io.github.nahida4479.ripplo.R.string.app_name)
            val remaining = ringBudget(call)
            if (remaining <= 0L) return call.resolve()
            val offer = IncomingRing.Offer(peer, id, title, true, SystemClock.elapsedRealtime() + remaining, call.getBoolean("allowLocked", false))
            relayOffer = offer
            relayTimeout = Runnable {
                if (relayOffer === offer) clearRelayOffer(missed = true)
            }.also { alertHandler.postDelayed(it, remaining) }
            val presentation = when {
                foreground -> "foreground" // Flutter acknowledges after a rendered frame.
                Opener.present(context, offer) -> "posted"
                else -> "blocked"
            }
            return call.resolve(JSONObject().put("presentation", presentation))
        } else if (old?.peer == peer && old.id == id) {
            clearRelayOffer(missed = phase == "missed")
        }
        call.resolve()
    }

    private var pausedAt: Long? = null

    @Volatile private var visiblePip = false

    override fun acceptsControl() = keepsInbox()

    private val idleCheck = Runnable { releaseIdleRelay(afterGrace = true) }

    private fun releaseIdleRelay(afterGrace: Boolean = false) {
        alertHandler.removeCallbacks(idleCheck)
        if (!::engine.isInitialized || live !== this) return
        val action = RelayIdle.decide(engine.background(), foreground, engine.isRunning(),
            voiceActive, visiblePip, engine.transferring(), afterGrace)
        if (action == RelayIdle.KEEP) return
        if (action == RelayIdle.RECHECK) {
            alertHandler.postDelayed(idleCheck, 15000L)
            return
        }
        if (MeshService.active) context.stopService(Intent(context, MeshService::class.java))
        // Preserve the ring window and short activity transitions.
        if (action == RelayIdle.SUSPEND) engine.suspendWhenIdle()
        if (action == RelayIdle.GRACE) alertHandler.postDelayed(idleCheck, 60000L)
    }

    @Volatile internal var inboxReady = false
        private set

    internal fun keepsInbox() = ::engine.isInitialized && PersistentInboxPolicy.retain(
        engine.background(), MeshService.active, engine.isRunning(), live === this && drained && sink != null
    )

    fun hasLiveVoice() = voiceActive && live === this

    fun stopPipVideo() {
        videoCamera?.pauseGroup()
        visiblePip = false
        if (::engine.isInitialized && live === this) engine.power.hostActivity(foreground, voiceActive)
        directHost?.pauseCamera()
    }

    // Sample only on lifecycle transitions, no extra polling or receiver.
    private fun visibilityState(background: Boolean): JSONObject {
        val state = JSONObject().put("background", background)
        runCatching {
            val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
            val battery = context.getSystemService(Context.BATTERY_SERVICE) as android.os.BatteryManager
            val level = battery.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)
            state.put("lowPower", power.isPowerSaveMode || (level in 0..20 && !battery.isCharging))
            // Use an already sampled level. Never schedule a battery wake-up.
            if (level in 0..100) {
                val at = System.currentTimeMillis()
                deviceExec.execute { runCatching { UsageHistory.observe(context, level, at) } }
            }
        }
        return state
    }

    fun onHostPause(inPip: Boolean) {
        if (!inPip) videoCamera?.pauseGroup()
        proximity?.stop()
        visiblePip = inPip
        foreground = false
        if (::engine.isInitialized && live === this) engine.power.hostActivity(inPip, voiceActive)
        releaseIdleRelay()
        if (live === this) {
            pausedAt = SystemClock.elapsedRealtime()
            emit("relayVisibility", visibilityState(true))
        }
        if (!visiblePip) {
            directHost?.pauseCamera()
        }
        if (live === this) relayOffer?.let {
            Ringer.stop()
            Opener.present(context, it)
        }
        if (::engine.isInitialized && live === this) engine.setJsAttached(canDeliver())
    }

    fun onHostResume() {
        clearExpiredRecovery()
        visiblePip = false
        foreground = true
        Notifier.groupNotice(context, 0L)
        videoCamera?.resume()
        if (!::engine.isInitialized) return
        if (live === this && sink != null) {
            // Recover a default-route callback missed in Doze before probing TLS.
            routeWatch.start()
            val now = SystemClock.elapsedRealtime()
            emit("relayVisibility", visibilityState(false)
                .put("awayMs", pausedAt?.let { now - it } ?: 0L))
        }
        pausedAt = null
        if (live === this) {
            engine.retryUnavailable()
            engine.power.hostActivity(true, voiceActive)
            engine.restoreVisibility()
            releaseIdleRelay()
        }
        engine.onForeground()
        onLora()
        Notifier.cancelUpdated(context)
        Ringer.stop()
        Notifier.cancelCall(context)
        Opener.forgetRinging()
        relayOffer?.let {
            val left = it.until - SystemClock.elapsedRealtime()
            if (left > 0) Ringer.startFor(context, left)
        }
        if (pendingOpen?.optBoolean("relay") == true) emit("open", JSONObject())
        attachInbox()
    }

    private fun canDeliver() = live === this && (foreground || voiceActive) && drained && sink != null

    private fun attachInbox() {
        if (canDeliver()) engine.setJsAttached(true)
        else if (!keepsInbox()) return
        // Let any in-flight background decrypt/write finish before reading.
        engine.rx.execute { drainExec.execute { deliverInbox() } }
        lateDrain()
    }

    private var drainAt = Long.MAX_VALUE
    private val nextDrain = Runnable {
        synchronized(this) { drainAt = Long.MAX_VALUE }
        drainExec.execute { deliverInbox() }
    }

    // Keep the earliest deadline, even when packets arrive faster than 40 ms.
    @Synchronized
    private fun scheduleDrain(delay: Long) {
        val due = android.os.SystemClock.uptimeMillis() + delay
        if (alertHandler.hasCallbacks(nextDrain)) {
            if (drainAt <= due) return
            alertHandler.removeCallbacks(nextDrain)
        }
        drainAt = due
        alertHandler.postAtTime(nextDrain, due)
    }
    @Synchronized
    private fun continueDrain() {
        val delay = engine.inboxDrainDelay() ?: return
        scheduleDrain(delay)
    }

    @Synchronized
    private fun lateDrain() {
        scheduleDrain(1500L)
    }

    private fun keyOrNull(): ByteArray? =
        try {
            Shared.dbKey(context)
        } catch (e: Exception) {
            null
        }

    private fun deliverInbox() {
        // A screen lock between pages must not strand the rest of the journal.
        // Leave live packet handling with native code during background delivery.
        val retainedOnly = !canDeliver()
        if (retainedOnly && !keepsInbox()) return
        val key = keyOrNull()
        if (key != null) engine.keyAvailable()
        val items = engine.drainInbox(retainedOnly = retainedOnly, acceptData = retainedOnly && key != null)
        continueDrain()
        if (items.isEmpty()) return
        for (item in items) {
            if (item.opened() && key == null) {
                deferOpen(item, missingKey = true)
                continue
            }
            val data = if (item.opened()) openedJson(item, key!!) ?: continue
                       else packetJson(item.packet, item.from).put("rawReceipt", item.receipt)
            postMessage(if (item.opened()) "opened" else "packet", data,
                stored = item.receipt != null || (retainedOnly && !item.opened())) {
                // Retain the original sealed record, including its notification flag.
                drainExec.execute {
                    engine.requeue(item)
                    live?.deliverInbox()
                }
            }
        }
    }

    private fun isLocked(call: Call) {
        val km = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager?
        val r = JSONObject()
        r.put("locked", km != null && km.isKeyguardLocked)
        call.resolve(r)
    }

    private fun keepAwake(call: Call) {
        val on = call.getBoolean("on", false)
        val a = activity
        a?.runOnUiThread {
            if (on) a.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else a.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        call.resolve()
    }

    private fun lockedFrameReady(call: Call) {
        val id = need(call, "id")
        val host = activity as? io.github.nahida4479.ripplo.MainActivity
        host?.runOnUiThread { host.revealCall(id) }
        call.resolve()
    }

    private fun endLockedCall(call: Call) {
        val a = activity ?: return call.resolve()
        a.runOnUiThread {
            a.setShowWhenLocked(false)
            a.finishAndRemoveTask()
            call.resolve()
        }
    }

    private fun requestFullScreen(call: Call) {
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                activity?.startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, ("package:" + context.packageName).toUri()))
            } catch (ignored: RuntimeException) {
            }
        }
        call.resolve()
    }

    private fun ringBudget(call: Call): Long =
        call.getString("remaining", Notifier.RING_MS.toString()).toLongOrNull()?.coerceIn(0L, Notifier.RING_MS) ?: 0L

    private fun startRing(call: Call) {
        val remaining = ringBudget(call)
        if (foreground && remaining > 0) Ringer.startFor(context, remaining)
        call.resolve()
    }

    private fun stopRing(call: Call) {
        Ringer.stop()
        call.resolve()
    }

    private fun packetJson(packet: ByteArray, from: String) =
        JSONObject().put("packet", enc(packet)).put("from", from)

    // Pause/cancel can occur between the router dispatch and this main-thread post.
    private fun postMessage(event: String, data: JSONObject, stored: Boolean = false, fallback: () -> Unit) {
        Call.post {
            val target = sink
            if (target == null || !(canDeliver() || (stored && keepsInbox()))) {
                fallback()
            } else {
                try {
                    target.success(JSONObject().put("event", event).put("data", data))
                } catch (_: RuntimeException) {
                    if (live === this) engine.setJsAttached(false)
                    sink = null
                    fallback()
                }
            }
        }
    }

    // While paused, native Signal processing and notification happen first.
    // Only durable message records may cross to the existing Dart isolate.
    override fun onDataStored() {
        if (canDeliver() || keepsInbox()) continueDrain()
    }

    override fun onStored(item: Inbox.Item): Boolean {
        if (!keepsInbox()) return false
        drainExec.execute { deliverStored(item) }
        return true
    }

    private fun deliverStored(item: Inbox.Item) {
        continueDrain()
        if (!item.opened()) {
            postMessage("packet", packetJson(item.packet, item.from).put("rawReceipt", item.receipt), stored = true) {
                drainExec.execute {
                    engine.requeue(item)
                    live?.deliverInbox()
                }
            }
            return
        }
        val key = keyOrNull()
        if (key == null) {
            deferOpen(item, missingKey = true)
            return
        }
        val record = openedJson(item, key) ?: return
        postMessage("opened", record, stored = true) {
            drainExec.execute {
                engine.requeue(item)
                live?.deliverInbox()
            }
        }
    }

    override fun onPacket(packet: ByteArray, from: String) {
        if (packet.size in (Packet.HEADER + 31)..(Packet.HEADER + 60030) &&
            packet[1].toInt() == Packet.APP && packet[Packet.HEADER].toInt() == 4) {
            if (voiceActive) videoCamera?.inbound(packet)
            return
        }
        val data = packetJson(packet, from)
        if (packet[1].toInt() != Packet.DATA) {
            emit("packet", data)
            return
        }
        postMessage("packet", data) {
            engine.rx.execute {
                engine.storeData(Packet.decode(packet), from)
                drainExec.execute { live?.deliverInbox() }
            }
        }
    }

    override fun onNeighbor(node: String, up: Boolean, medium: String, kbps: Long) {
        val o = JSONObject()
        o.put("node", node)
        o.put("up", up)
        o.put("medium", medium)
        o.put("kbps", kbps)
        if (medium == "lora") o.put("name", engine.lora()?.radioName() ?: "")
        emit("neighbor", o)
    }

    override fun onLoraReach(dest: String) {
        emit("loraReach", JSONObject().put("dest", dest))
    }

    override fun onLora() {
        if (!foreground || live !== this || sink == null) return
        emit("lora", engine.lora()?.status() ?: JSONObject().put("state", "off").put("auto", false).put("own", false).put("hopLimit", 5))
    }

    private fun loraStatus(call: Call) {
        call.resolve(engine.lora()?.status() ?: JSONObject().put("state", "off").put("auto", false).put("own", false).put("hopLimit", 5))
    }

    private fun loraAtlas(call: Call) {
        run(backupExec, call) { engine.lora()?.atlas() ?: JSONObject() }
    }

    private fun pickGeoJson(call: Call) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*").putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        launch(call, intent, REQ_MAP)
    }

    private fun mapPicked(call: Call, resultCode: Int, data: Intent?) {
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) return call.resolve()
        if (uri.scheme != "content") return call.reject("invalid")
        run(backupExec, call) {
            val bytes = java.io.ByteArrayOutputStream()
            requireNotNull(context.contentResolver.openInputStream(uri)).use { input ->
                val buffer = ByteArray(16384)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    require(count > 0 && bytes.size() + count <= 2 * 1024 * 1024)
                    bytes.write(buffer, 0, count)
                }
            }
            JSONObject().put("geojson", bytes.toString("UTF-8"))
        }
    }

    private fun loraInfo(call: Call) {
        call.resolve(engine.lora()?.info() ?: JSONObject().put("state", "off").put("permitted", false).put("scannedAt", 0).put("seen", JSONArray()).put("error", "").put("tx", 0).put("rx", 0))
    }

    private fun editChannel(call: Call) {
        val token = call.getString("session") ?: return call.reject("session")
        val channel = call.getString("channel")?.toIntOrNull() ?: return call.reject("channel")
        val name = call.getString("name") ?: return call.reject("name")
        val stop = call.getBoolean("stopUplink", false)
        val accepted = engine.lora()?.editChannel(token, channel, name, stop) { status ->
            call.resolve(JSONObject().put("status", status))
        }
        if (accepted != true) call.resolve(JSONObject().put("status", "unchanged"))
    }

    private fun radioArchive(call: Call) {
        val transport = engine.lora() ?: return call.reject("radio_unavailable")
        call.resolve(transport.archive(call.getString("node")?.toLong()))
    }

    private fun clearRadioArchive(call: Call) {
        val node = call.getString("node")?.toLongOrNull() ?: return call.reject("node")
        if (engine.lora()?.clearHistory(node) == true) call.resolve() else call.reject("busy")
    }

    private fun radioRetry(call: Call) {
        val token = call.getString("session") ?: return call.reject("session")
        val channel = call.getString("channel")?.toIntOrNull() ?: return call.reject("channel")
        val to = call.getString("to")?.toLongOrNull() ?: return call.reject("to")
        val id = call.getString("id")?.toLongOrNull() ?: return call.reject("id")
        if (engine.lora()?.retryText(token, channel, to, id) == true) call.resolve()
        else call.reject("radio_unavailable")
    }

    private fun radioAlerts(call: Call) {
        if (call.getBoolean("settings",false)) {
            val host = activity ?: return call.reject("activity")
            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE,context.packageName)
            try { host.startActivity(intent); call.resolve() }
            catch (_: RuntimeException) { call.reject("settings") }
            return
        }
        val data = if (call.getBoolean("save",false)) call.getObject("policy",JSONObject()) else null
        try {
            call.resolve(io.github.nahida4479.ripplo.transport.lora.RadioAlerts.configure(context,data))
        } catch (_: Exception) { call.reject("policy") }
    }

    private fun readRadio(call: Call) {
        val session = call.getString("session") ?: return call.reject("session")
        val ids = call.getArray("ids") ?: return call.reject("ids")
        if (ids.length() !in 1..112) return call.reject("ids")
        val keys = (0 until ids.length()).map { ids.optString(it) }.toSet()
        if (engine.lora()?.markRead(session, keys) == true) call.resolve()
        else call.reject("radio_unavailable")
    }

    private fun radioPhoto(call: Call) {
        val token = call.getString("session") ?: return call.reject("session")
        val channel = call.getString("channel")?.toIntOrNull() ?: return call.reject("channel")
        val to = call.getString("to")?.toLongOrNull() ?: return call.reject("to")
        val action = call.getString("action") ?: return call.reject("action")
        if (engine.lora()?.photo(token,channel,to,action,call.getString("id").orEmpty(),
            call.getString("data").orEmpty(),call.getString("original").orEmpty()) == true) call.resolve()
        else call.reject("radio_unavailable")
    }

    private fun radioPoint(call: Call) {
        val token = call.getString("session") ?: return call.reject("session")
        val channel = call.getString("channel")?.toIntOrNull() ?: return call.reject("channel")
        val to = call.getString("to")?.toLongOrNull() ?: return call.reject("to")
        val lat = call.getString("lat")?.toIntOrNull() ?: return call.reject("lat")
        val lon = call.getString("lon")?.toIntOrNull() ?: return call.reject("lon")
        if (engine.lora()?.sendPoint(token, channel, to, lat, lon) == true) call.resolve()
        else call.reject("radio_unavailable")
    }

    private fun meshtasticText(call: Call) {
        val token = call.getString("session") ?: return call.reject("session")
        val channel = call.getString("channel")?.toIntOrNull() ?: return call.reject("channel")
        val to = call.getString("to")?.toLongOrNull() ?: return call.reject("to")
        val text = call.getString("text") ?: return call.reject("text")
        if (engine.lora()?.sendText(token, channel, to, text) == true) call.resolve()
        else call.reject("radio_unavailable")
    }

    private fun loraScan(call: Call) {
        val r = JSONObject()
        r.put("radios", engine.lora()?.scanRadios() ?: JSONArray())
        call.resolve(r)
    }

    private fun loraPauseConnection(call: Call) {
        val ticket = call.getString("ticket")?.toLongOrNull() ?: return call.reject("ticket")
        call.resolve(JSONObject().put("accepted", engine.lora()?.pauseConnection(ticket) == true))
    }

    private fun loraRetryConnection(call: Call) {
        val ticket = call.getString("ticket")?.toLongOrNull() ?: return call.reject("ticket")
        call.resolve(JSONObject().put("accepted", engine.lora()?.retryConnection(ticket) == true))
    }

    private fun loraConnect(call: Call) {
        val id = call.getString("id", "")
        if (id.isEmpty()) {
            call.reject("id")
            return
        }
        engine.lora()?.connectOwn(id)
        call.resolve()
    }

    private fun loraDisconnect(call: Call) {
        engine.lora()?.disconnect()
        call.resolve()
    }

    private fun powerMode(call: Call) {
        call.resolve(JSONObject().put("mode", engine.power.mode))
    }

    private fun setPowerMode(call: Call) {
        engine.power.setMode(call.getString("mode") ?: "")
        call.resolve()
    }

    private fun loraAuto(call: Call) {
        engine.lora()?.setAuto(call.getBoolean("enabled", true))
        call.resolve()
    }

    private fun loraOnly(call: Call) {
        call.resolve(JSONObject().put("enabled", engine.loraOnly()))
    }

    private fun setLoraOnly(call: Call) {
        engine.setLoraOnly(call.getBoolean("enabled", false))
        emit("radioOnly", JSONObject().put("enabled", engine.loraOnly()))
        call.resolve()
    }

    private fun start(call: Call) {
        try {
            val self = b64(call.getString("selfTag", ""))
            if (self.size != 16) {
                call.reject("bad selfTag")
                return
            }
            // Every authenticated profile start restores background reception,
            // even when an older Flutter client still sends the obsolete flag.
            engine.start(self, background = true, launchService = true,
                pause = call.getBoolean("nearbyOff", false),
                direct = call.getBoolean("directMesh", false))
            routeWatch.start()
            if (!foreground) emit("relayVisibility", visibilityState(true))
            emit("radioOnly", JSONObject().put("enabled", engine.loraOnly()))
            val r = JSONObject()
            r.put("nodeTag", engine.nodeTag())
            call.resolve(r)
        } catch (e: RuntimeException) {
            call.reject("start failed")
        }
    }

    private fun stop(call: Call) {
        engine.stop()
        call.resolve()
    }

    private fun send(call: Call) {
        try {
            val n = engine.sendFromJs(b64(call.getString("packet", "")), call.getString("via"))
            val r = JSONObject()
            r.put("neighbors", n)
            call.resolve(r)
        } catch (e: RuntimeException) {
            call.reject("send failed")
        }
    }

    private fun sendApp(call: Call) {
        try {
            val node = call.getString("node", "")
            if (!engine.sendApp(node, b64(call.getString("payload", "")))) {
                call.reject("no link")
                return
            }
            call.resolve()
        } catch (e: RuntimeException) {
            call.reject("send failed")
        }
    }

    private fun devConnect(call: Call) {
        val node = call.getString("node", "")
        val spec = call.getString("spec", "")
        val r = JSONObject()
        val err = if (node.isNotEmpty() && spec.isNotEmpty()) engine.forceConnect(node, spec) else "Forced connection needs a node and a medium"
        r.put("started", err == null)
        r.put("error", err ?: "")
        call.resolve(r)
    }

    private fun devDisconnect(call: Call) {
        val node = call.getString("node", "")
        val medium = call.getString("medium", "")
        if (node.isNotEmpty() && medium.isNotEmpty()) engine.closeLinks(node, medium)
        if (node.isNotEmpty()) engine.forceEnd(node)
        call.resolve()
    }

    private fun getDeviceInfo(call: Call) {
        val c = context
        val pm = c.packageManager
        val text = buildString {
            append("device ").append(Build.MANUFACTURER).append(' ').append(Build.BRAND).append(' ').append(Build.MODEL)
                .append(" (").append(Build.DEVICE).append(")\n")
            append("android ").append(Build.VERSION.RELEASE).append(" sdk ").append(Build.VERSION.SDK_INT)
            append(" patch ").append(Build.VERSION.SECURITY_PATCH)
            append('\n')
            try {
                val bm = c.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?
                val a = bm?.adapter
                append("ble ").append(pm.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE))
                    .append(" bt-on ").append(a != null && a.isEnabled)
                if (a != null) {
                    append(" coded ").append(a.isLeCodedPhySupported).append(" ext-adv ").append(a.isLeExtendedAdvertisingSupported)
                        .append(" 2m ").append(a.isLe2MPhySupported).append(" periodic ").append(a.isLePeriodicAdvertisingSupported)
                }
                append(" l2cap true").append('\n')
            } catch (e: RuntimeException) {
                append("ble info error ").append(e).append('\n')
            }
            append("wifi-aware ").append(pm.hasSystemFeature("android.hardware.wifi.aware"))
                .append(" wifi-direct ").append(pm.hasSystemFeature("android.hardware.wifi.direct"))
                .append(" wifi ").append(pm.hasSystemFeature("android.hardware.wifi")).append('\n')
            try {
                val pw = c.getSystemService(Context.POWER_SERVICE) as PowerManager
                append("battery-optimization-ignored ").append(pw.isIgnoringBatteryOptimizations(c.packageName))
                    .append(" power-save ").append(pw.isPowerSaveMode)
                    .append(" idle ").append(pw.isDeviceIdleMode)
                val am = c.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                append(" bg-restricted ").append(am.isBackgroundRestricted)
                val us = c.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager?
                if (us != null) append(" standby-bucket ").append(us.appStandbyBucket)
                append('\n')
            } catch (e: RuntimeException) {
                append("power info error ").append(e).append('\n')
            }
        }
        val r = JSONObject()
        r.put("text", text)
        call.resolve(r)
    }

    private fun getBleCaps(call: Call) {
        var coded = false
        var ext = false
        try {
            val bm = context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?
            val a = bm?.adapter
            if (a != null) {
                coded = a.isLeCodedPhySupported
                ext = a.isLeExtendedAdvertisingSupported
            }
        } catch (ignored: RuntimeException) {
        }
        val r = JSONObject()
        r.put("coded", coded)
        r.put("extended", ext)
        call.resolve(r)
    }

    private fun usageSample(call: Call) {
        run(deviceExec, call) {
            check(foreground && live === this && activity != null)
            val snapshot = UsageSample.capture(context, call.getBoolean("reset", false))
            runCatching { UsageHistory.report(context, snapshot) }.getOrDefault(snapshot)
        }
    }

    private fun deviceCheck(call: Call) {
        fun active() = foreground && live === this && activity != null && !voiceActive
        if (!active() || !checkingDevice.compareAndSet(false, true)) return call.reject("busy")
        run(deviceExec, call) {
            try {
                check(active())
                if (call.getBoolean("media", false)) DeviceCheck.media(context, ::active)
                else DeviceCheck.usage(context)
            } finally { checkingDevice.set(false) }
        }
    }

    private fun deliveryHealth(call: Call) {
        // Snapshot requested explicitly by the local diagnostics panel.
        // Unavailable fields stay absent, never assume that a check passed.
        val result = JSONObject()
        fun flag(name: String, read: () -> Boolean?) {
            try {
                read()?.let { result.put(name, it) }
            } catch (e: RuntimeException) {
                Diag.w("delivery health $name unavailable: " + e.javaClass.simpleName)
            }
        }
        flag("meshService") { io.github.nahida4479.ripplo.mesh.MeshService.active }
        flag("restricted") {
            context.getSystemService(android.app.ActivityManager::class.java)?.isBackgroundRestricted
        }
        flag("dataSaver") {
            context.getSystemService(android.net.ConnectivityManager::class.java)?.let {
                it.isActiveNetworkMetered && it.restrictBackgroundStatus ==
                    android.net.ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
            }
        }
        flag("alerts") {
            context.getSystemService(android.app.NotificationManager::class.java)?.let {
                it.areNotificationsEnabled() && it.getNotificationChannel(Notifier.CH_MESSAGES)?.importance !=
                    android.app.NotificationManager.IMPORTANCE_NONE
            }
        }
        flag("idle") { context.getSystemService(android.os.PowerManager::class.java)?.isDeviceIdleMode }
        call.resolve(result)
    }

    private fun getDiag(call: Call) {
        val r = JSONObject()
        // Do not export Android descriptions, traces, PID, or peer data.
        val exit = runCatching {
            context.getSystemService(android.app.ActivityManager::class.java)
                ?.getHistoricalProcessExitReasons(null, 0, 8)
                ?.firstOrNull { it.processName == context.packageName }
                ?.let { "Android last exit reason=" + it.reason + " status=" + it.status }
        }.getOrNull()
        r.put("log", listOfNotNull(exit, Diag.dump()).joinToString("\n"))
        call.resolve(r)
    }

    private fun usbAttached(): Boolean {
        val b = context.registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val usb = b != null && (b.getIntExtra(android.os.BatteryManager.EXTRA_PLUGGED, 0) and android.os.BatteryManager.BATTERY_PLUGGED_USB) != 0
        return usb && Settings.Global.getInt(context.contentResolver, Settings.Global.ADB_ENABLED, 0) == 1
    }

    private fun usbLog(call: Call) {
        val r = JSONObject()
        val ok = usbAttached()
        if (ok) {
            val text = call.getString("text") ?: ""
            for (chunk in text.chunked(3000)) android.util.Log.i("ripplo", chunk)
        }
        r.put("usb", ok)
        call.resolve(r)
    }

    private fun setHello(call: Call) {
        engine.setHello(call.getString("card", ""), call.getBoolean("hidden", false))
        call.resolve()
    }

    private fun clearDiag(call: Call) {
        Diag.clear()
        call.resolve()
    }

    private fun getTransports(call: Call) {
        try {
            val r = JSONObject()
            r.put("transports", JSONArray(engine.transportsJson().toString()))
            call.resolve(r)
        } catch (e: JSONException) {
            call.reject("failed")
        }
    }

    private fun getNeighbors(call: Call) {
        try {
            val r = JSONObject()
            r.put("neighbors", JSONArray(engine.neighborsJson().toString()))
            call.resolve(r)
        } catch (e: JSONException) {
            call.reject("failed")
        }
    }

    private val inboxRetryTag = Any()

    // No wake lock or alarm. While the existing consumer remains attached,
    // offer one delayed recovery from a prolonged database/storage failure.
    private fun scheduleReleased(receipt: String, delayMs: Long = 300000L, late: Boolean = false) {
        alertHandler.postAtTime({
            if (live === this) drainExec.execute {
                if (!canDeliver() && !keepsInbox()) return@execute
                engine.retryReleasedInbox(receipt, late)?.let { deliverStored(it) }
            }
        }, inboxRetryTag, android.os.SystemClock.uptimeMillis() + delayMs)
    }

    private fun confirmInbox(call: Call) {
        val receipt = call.getString("receipt") ?: return call.reject("receipt")
        if (call.getBoolean("release", false)) {
            engine.storageRetry(receipt)?.let { late -> scheduleReleased(receipt, late = late) }
            continueDrain()
            return call.resolve()
        }
        if (!engine.confirmInbox(receipt)) return call.reject("inbox")
        continueDrain()
        call.resolve()
    }

    private fun drainInbox(call: Call) {
        val arr = JSONArray()
        val key = keyOrNull()
        for (item in engine.drainInbox(restart = true)) {
            val o = JSONObject()
            if (item.opened()) {
                if (key == null) {
                    deferOpen(item, missingKey = true)
                    continue
                }
                val rec = openedJson(item, key) ?: continue
                o.put("opened", rec)
            } else {
                o.put("packet", enc(item.packet))
                o.put("from", item.from)
                o.put("rawReceipt", item.receipt)
            }
            arr.put(o)
        }
        val r = JSONObject()
        r.put("packets", arr)
        call.resolve(r)
        Call.post {
            drained = true
            attachInbox()
        }
    }

    private fun getDbKey(call: Call) {
        // Keystore may perform hardware-backed I/O on first access.
        storeExec.execute {
            try {
                call.resolve(JSONObject().put("key", enc(Shared.dbKey(context))))
                if (live === this && ::engine.isInitialized) drainExec.execute {
                    if ((canDeliver() || keepsInbox()) && engine.keyAvailable()) deliverInbox()
                }
            } catch (e: Exception) {
                call.reject("key unavailable")
            }
        }
    }

    private fun playUpdate(call: Call) {
        val a = activity
        if (a != null) {
            try {
                Class.forName("io.github.nahida4479.ripplo.update.PlayUpdate")
                    .getMethod("check", Activity::class.java).invoke(null, a)
            } catch (ignored: ReflectiveOperationException) {
            }
        }
        call.resolve()
    }

    private fun fromPlay(call: Call) {
        val pm = context.packageManager
        val installer = try {
            pm.getInstallSourceInfo(context.packageName).installingPackageName
        } catch (e: Exception) {
            null
        }
        val r = JSONObject()
        r.put("play", installer == "com.android.vending")
        call.resolve(r)
    }

    private fun selfHash(call: Call) {
        try {
            FileInputStream(context.applicationInfo.sourceDir).use { input ->
                val md = MessageDigest.getInstance("SHA-256")
                val buf = ByteArray(65536)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    md.update(buf, 0, n)
                }
                val r = JSONObject()
                r.put("sha256", Packet.hex(md.digest()))
                call.resolve(r)
            }
        } catch (e: Exception) {
            call.reject("hash failed")
        }
    }

    private fun signal(call: Call, op: SignalOp) {
        signalExec.execute {
            try {
                call.resolve(op.run(Shared.signal(context)))
            } catch (e: LinkageError) {
                Diag.w("signal bridge linkage failure")
                call.reject(SignalCore.BAD_MESSAGE, SignalCore.BAD_MESSAGE)
            } catch (e: Exception) {
                val code = when (val m = e.message) {
                    SignalCore.BAD_BUNDLE, SignalCore.NO_SESSION, SignalCore.UNTRUSTED, SignalCore.DUPLICATE -> m
                    else -> SignalCore.BAD_MESSAGE
                }
                if (e is SignalCore.Failed) {
                    val d = JSONObject()
                    d.put("tag", SignalCore.hex(e.tag))
                    call.reject(code, code, d)
                } else {
                    call.reject(code, code)
                }
            }
        }
    }

    private fun signalInit(call: Call) {
        signal(call) { c ->
            val r = JSONObject()
            r.put("bundle", enc(c.init()))
            r.put("ik", enc(c.identityKey()))
            r
        }
    }

    private fun signalInvite(call: Call) = signal(call) { core ->
        JSONObject().put("card", enc(core.init())).put("single", enc(core.inviteBundle(arg(call, "ik"))))
    }

    private fun signalAccept(call: Call) = signal(call) { core ->
        JSONObject().put("tag", SignalCore.hex(core.acceptInvite(arg(call, "card"), arg(call, "single"))))
    }

    private fun signalProtected(call: Call) = signal(call) { core ->
        JSONObject().put("ok", core.sessionProtected(arg(call, "ik")))
    }

    private fun signalEvidence(call: Call) = signal(call) { core ->
        JSONObject().put("flags", core.signalEvidence(arg(call, "ik")))
    }

    private fun signalSingle(call: Call) = signal(call) { core ->
        JSONObject().put("ok", core.usedSingle(arg(call, "ik")))
    }

    private fun signalUpgrade(call: Call) = signal(call) { core ->
        val response = core.upgrade(arg(call, "ik"), call.getString("step") ?: "", arg(call, "data"))
        if (response == null) JSONObject()
        else JSONObject().put("step", response.first).put("data", enc(response.second))
    }

    private fun signalValidate(call: Call) = signal(call) { core ->
        JSONObject().put("ok", core.validateCard(arg(call, "card")))
    }

    private fun signalAddContact(call: Call) {
        signal(call) { c ->
            val r = JSONObject()
            r.put("tag", SignalCore.hex(c.addContact(arg(call, "bundle"))))
            r
        }
    }

    private fun signalSeal(call: Call) {
        signal(call) { c ->
            val r = JSONObject()
            r.put("payload", enc(c.seal(SignalCore.unhex(call.getString("tag")), arg(call, "plaintext"))))
            r
        }
    }

    private fun signalOpen(call: Call) {
        signal(call) { c ->
            val o = c.open(arg(call, "payload"))
            val r = JSONObject()
            r.put("tag", SignalCore.hex(o.tag))
            r.put("ik", enc(o.ik))
            r.put("plaintext", enc(o.plaintext))
            if (call.getBoolean("localInbox", false)) {
                r.put("localArrivalMs", System.currentTimeMillis())
                r.put("fromLora", call.getBoolean("fromLora", false))
                try {
                    if (Opener.retainable(JSONObject(String(o.plaintext, Charsets.UTF_8)))) {
                        val data = Shared.seal(Shared.dbKey(context), r.toString().toByteArray(Charsets.UTF_8), "inbox")
                        val token = engine.stageInbox(data)
                        if (token != null) {
                            r.put("inboxReceipt", token)
                            continueDrain()
                        } else Diag.w("local inbox full")
                    }
                } catch (e: Exception) {
                    // The Signal session has advanced. Still hand off to the live consumer.
                    Diag.w("local inbox unavailable: " + e.javaClass.simpleName)
                }
            }
            r
        }
    }

    private fun signalProof(call: Call) {
        signal(call) { c ->
            val r = JSONObject()
            r.put("mac", enc(c.proof(arg(call, "ik"), arg(call, "n"), arg(call, "challengerTag"), arg(call, "proverTag"))))
            r
        }
    }

    private fun signalSafetyNumber(call: Call) {
        signal(call) { c ->
            val r = JSONObject()
            r.put("digits", c.safetyNumber(arg(call, "ik")))
            r
        }
    }

    private fun signalForget(call: Call) {
        signal(call) { c ->
            c.forget(SignalCore.unhex(call.getString("tag")))
            JSONObject()
        }
    }

    private fun db(): NativeStore = Shared.db(context)

    @Synchronized
    private fun backup(): BackupEngine = backupEngine ?: BackupEngine(context).also { backupEngine = it }

    private fun run(ex: ExecutorService, call: Call, op: () -> JSONObject?) {
        ex.execute {
            try {
                val r = op()
                if (r == null) call.resolve() else call.resolve(r)
            } catch (e: Exception) {
                val code = if (e is BackupFormat.BackupException) e.code else "failed"
                call.reject(code, code)
            }
        }
    }

    private fun dbPut(call: Call) {
        run(storeExec, call) {
            db().put(need(call, "store"), need(call, "key"), call.getString("idx"), Base64.decode(need(call, "value"), Base64.NO_WRAP))
            null
        }
    }

    private fun dbPutMany(call: Call) {
        run(storeExec, call) {
            val arr = call.getArray("rows") ?: throw IllegalArgumentException("bad_args")
            val rows = ArrayList<Array<String?>>()
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                rows.add(arrayOf(o.getString("store"), o.getString("key"), if (o.isNull("idx")) null else o.getString("idx"), o.getString("value")))
            }
            val r = JSONObject()
            r.put("count", db().putMany(rows))
            r
        }
    }

    private fun dbRestoreBlob(call: Call) {
        run(storeExec, call) {
            val value = Base64.decode(need(call, "value"), Base64.NO_WRAP)
            JSONObject().put("inserted", db().restoreMissingBlob(need(call, "key"), value,
                need(call, "id"), need(call, "peer"), Base64.decode(need(call, "expected"), Base64.NO_WRAP),
                call.getString("message")?.let { Base64.decode(it, Base64.NO_WRAP) }))
        }
    }

    private fun dbRecoveryPage(call: Call) {
        run(storeExec, call) {
            val (rows, next) = db().messagePage(null, call.getString("after"))
            rowsResult(rows).apply { if (next != null) put("next", next) }
        }
    }

    private fun dbRestoreBlobs(call: Call) {
        run(storeExec, call) {
            val files = call.getArray("rows") ?: throw IllegalArgumentException("bad_args")
            require(files.length() in 1..BackupInspection.MAX_FILES)
            var remaining = BackupInspection.MAX_BYTES
            val rows = List(files.length()) { i ->
                val row = files.getJSONObject(i)
                val encoded = row.getString("value")
                require(encoded.length <= ((remaining + 28 + 2) / 3) * 4)
                val value = Base64.decode(encoded, Base64.NO_WRAP)
                require(value.size in 29..(remaining + 28))
                remaining -= value.size - 28
                NativeStore.RecoveryRow(row.getString("key"), value, row.getString("id"),
                    row.getString("peer"), Base64.decode(row.getString("expected"), Base64.NO_WRAP),
                    if (row.isNull("message")) null else Base64.decode(row.getString("message"), Base64.NO_WRAP))
            }
            JSONObject().put("inserted", db().restoreMissingBlobs(rows))
        }
    }

    private fun dbXftpIntent(call: Call) {
        run(storeExec, call) {
            fun bytes(key: String) = Base64.decode(need(call, key), Base64.NO_WRAP)
            JSONObject().put("committed", db().xftpIntent(need(call, "id"), need(call, "peer"),
                bytes("message"), bytes("marker"), need(call, "key"),
                call.getString("previous")?.let { Base64.decode(it, Base64.NO_WRAP) },
                bytes("next"), call.getBoolean("undo", false)))
        }
    }

    private fun dbHas(call: Call) {
        run(storeExec, call) {
            JSONObject().put("found", db().has(need(call, "store"), need(call, "key")))
        }
    }

    private fun dbGet(call: Call) {
        run(storeExec, call) {
            val v = db().get(need(call, "store"), need(call, "key"), call.getBoolean("galleryHeader", false))
            val r = JSONObject()
            r.put("value", v ?: JSONObject.NULL)
            r
        }
    }

    private fun dbDel(call: Call) {
        run(storeExec, call) {
            db().del(need(call, "store"), need(call, "key"))
            null
        }
    }

    private fun dbKeys(call: Call) {
        run(storeExec, call) {
            val keys = JSONArray()
            for (k in db().keys(need(call, "store"), call.getString("prefix"))) keys.put(k)
            val r = JSONObject()
            r.put("keys", keys)
            r
        }
    }

    private fun dbAll(call: Call) {
        run(storeExec, call) { rowsResult(db().all(need(call, "store"))) }
    }

    private val galleryScans = mutableMapOf<String, GallerySeen>()

    private fun dbGallerySeen(call: Call) {
        run(storeExec, call) {
            val token = need(call, "token")
            require(token.matches(Regex("[a-f0-9]{32}")))
            if (call.getBoolean("close", false)) {
                galleryScans.remove(token)?.close()
                return@run null
            }
            val ids = requireNotNull(call.getArray("ids"))
            require(ids.length() in 1..192)
            if (call.getBoolean("start", false)) {
                require(!galleryScans.containsKey(token))
                galleryScans[token] = GallerySeen(context)
            }
            val index = requireNotNull(galleryScans[token])
            val repeated = index.mark(List(ids.length()) { ids.getString(it) })
            JSONObject().put("repeated", JSONArray(repeated))
        }
    }

    private fun dbFileVersions(call: Call) {
        run(storeExec, call) {
            val ids = call.getArray("ids") ?: throw IllegalArgumentException("bad_args")
            require(ids.length() in 1..64)
            val versions = db().fileVersions(need(call, "peer"), List(ids.length()) { ids.getString(it) })
            JSONObject().put("versions", JSONArray(versions))
        }
    }

    private fun dbByIdx(call: Call) {
        run(storeExec, call) {
            val store = need(call, "store")
            val idx = need(call, "idx")
            if (store == "messages" && call.getBoolean("paged", false)) {
                val (rows, next) = db().messagePage(idx, call.getString("after"))
                rowsResult(rows).apply { if (next != null) put("next", next) }
            } else {
                rowsResult(db().byIdx(store, idx))
            }
        }
    }

    private fun dbCount(call: Call) {
        run(storeExec, call) {
            val r = JSONObject()
            r.put("count", db().count())
            r
        }
    }

    private fun authAvailable(call: Call) {
        val r = JSONObject()
        r.put("biometric", AppLock.biometric(context))
        r.put("deviceCredential", AppLock.deviceCredential(context))
        call.resolve(r)
    }

    private fun authenticateThen(reason: String, next: AppLock.Result) {
        val a = activity as? FragmentActivity
        if (a == null) {
            next.done(false)
            return
        }
        a.runOnUiThread {
            try {
                AppLock.authenticate(a, reason) { ok ->
                    next.done(ok && a === activity && !a.isFinishing && !a.isDestroyed)
                }
            } catch (_: RuntimeException) {
                next.done(false)
            }
        }
    }

    private fun authenticate(call: Call) {
        authenticateThen(call.getString("reason", "Messenger")) { ok ->
            val r = JSONObject()
            r.put("ok", ok)
            call.resolve(r)
        }
    }

    private fun screenShield(call: Call) {
        if (call.getBoolean("write", false)) {
            val host = activity ?: return call.reject("activity")
            val enabled = call.getBoolean("enabled", privacy.shield)
            val previous = privacy.shield
            privacy.shield = enabled
            try {
                updatePrivacy(host)
                context.getSharedPreferences("window", Context.MODE_PRIVATE).edit {
                    putBoolean("shield", enabled)
                }
            } catch (e: RuntimeException) {
                privacy.shield = previous
                updatePrivacy(host)
                return call.reject("window_protection")
            }
        }
        call.resolve(JSONObject().put("enabled", privacy.shield))
    }

    private fun alertStatus(call: Call) {
        run(storeExec, call) {
            val prefs = if (call.getBoolean("preview", false)) {
                Shared.readRow(context, Shared.dbKey(context), "kv", "settings") ?: JSONObject()
            } else null
            Notifier.alertStatus(context, call.getBoolean("test", false), call.getBoolean("ro", false), prefs)
        }
    }

    private fun notificationOptions(call: Call) {
        val host = activity ?: return call.reject("activity")
        val id = when (call.getString("channel")) {
            "messages" -> Notifier.CH_MESSAGES
            "calls" -> Notifier.CH_CALLS
            else -> return call.reject("channel")
        }
        val fallback = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        val manager = context.getSystemService(android.app.NotificationManager::class.java)
        val intent = if (manager?.getNotificationChannel(id) == null) fallback else
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, id)
        try { host.startActivity(intent) }
        catch (_: RuntimeException) { host.startActivity(fallback) }
        call.resolve()
    }

    private fun setSecure(call: Call) {
        val on = call.getBoolean("on", false)
        val a = activity
        if (a == null) {
            call.reject("failed")
            return
        }
        a.runOnUiThread {
            privacy.lock = on
            updatePrivacy(a)
            run(storeExec, call) {
                val prefs = runCatching {
                    Shared.readRow(context, Shared.dbKey(context), "kv", "settings")
                }.getOrNull()
                val hide = on || prefs?.opt("privateAlerts") != false
                Notifier.maskPreviews(context, hide, prefs?.opt("senderOnlyAlerts") == true)
                null
            }
        }
    }

    private fun updatePrivacy(a: Activity) {
        if (privacy.secure) a.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        else a.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    private fun secureRecovery(call: Call) {
        val on = call.getBoolean("on", false)
        privacy.applyRecovery(on) { secure ->
            val a = activity
            if (a == null || a.isFinishing || a.isDestroyed) {
                check(!on)
            } else if (secure) {
                a.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
                a.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
        }
        call.resolve()
    }

    // Only the explicit copy action creates a clipboard entry. Track its
    // random label, never the digits, and leave later user copies untouched.
    private fun copyRecovery(call: Call) {
        val code = call.getString("code")
        if (!privacy.recovery || code == null || !Regex("[0-9]{30}").matches(code)) {
            return call.reject("failed")
        }
        copySensitive(call, code)
    }

    private fun copySensitive(call: Call) {
        val text = call.getString("text") ?: return call.reject("failed")
        copySensitive(call, text)
    }

    private fun copySensitive(call: Call, code: String) {
        try {
            val board = context.getSystemService(ClipboardManager::class.java)
                ?: return call.reject("failed")
            val label = java.util.UUID.randomUUID().toString()
            val clip = ClipData.newPlainText(label, code)
            clip.description.extras = PersistableBundle().apply {
                val sensitive = if (Build.VERSION.SDK_INT >= 33) ClipDescription.EXTRA_IS_SENSITIVE
                    else "android.content.extra.IS_SENSITIVE"
                putBoolean(sensitive, true)
            }
            board.setPrimaryClip(clip)
            privacy.copied(label, SystemClock.elapsedRealtime())
            Handler(Looper.getMainLooper()).postDelayed({ clearExpiredRecovery() }, WindowPrivacy.LIFETIME)
            call.resolve()
        } catch (_: RuntimeException) {
            call.reject("failed")
        }
    }

    private fun clearExpiredRecovery() {
        if (!privacy.expired(SystemClock.elapsedRealtime())) return
        try {
            val board = context.getSystemService(ClipboardManager::class.java) ?: return
            // Android can deny clipboard reads while the window has no focus.
            val current = board.primaryClipDescription?.label?.toString() ?: return
            if (privacy.owns(current)) board.clearPrimaryClip()
            privacy.forget()
        } catch (_: RuntimeException) {
            // The next resume can retry without reading clipboard contents.
        }
    }

    // Restore owns the Signal executor. Serialize its identity swap with
    // archives and recovery-code changes on the separate backup executor.
    private fun backupJob(call: Call, op: () -> JSONObject?) =
        run(backupExec, call) {
            synchronized(backupGate) {
                check(!Shared.restoring(context))
                op()
            }
        }

    private fun backupProgress(phase: String) {
        emit("backupProgress", JSONObject().put("phase", phase))
    }

    private fun backupFailure(e: Exception): BackupFormat.BackupException {
        if (e is BackupFormat.BackupException) return e
        val code = when {
            e is SecurityException -> "permission"
            e is android.database.sqlite.SQLiteFullException ||
                e.message?.contains("ENOSPC") == true ||
                (e.cause as? android.system.ErrnoException)?.errno == android.system.OsConstants.ENOSPC -> "space"
            e.message == "incomplete_backup" -> "incomplete"
            e is java.io.IOException || e is UnsupportedOperationException ||
                e.message == "folder_unavailable" -> "storage"
            else -> "failed"
        }
        return BackupFormat.BackupException(code).also { it.initCause(e) }
    }

    private fun exportJob(call: Call, op: () -> JSONObject) = backupJob(call) {
        try {
            op()
        } catch (e: Exception) {
            val failure = backupFailure(e)
            backup().prefs().edit { putString("lastError", failure.code) }
            throw failure
        } finally {
            backupProgress("done")
        }
    }

    private fun backupStatus(call: Call) {
        val sp = backup().prefs()
        val r = JSONObject()
        r.put("enabled", backup().enabled())
        r.put("lastError", sp.getString("lastError", null))
        r.put("lastAt", sp.getLong("lastAt", 0L))
        val f = sp.getString("folderName", null)
        r.put("folder", if (sp.getString("folder", null) == null || f == null) JSONObject.NULL else f)
        call.resolve(r)
    }

    private fun backupEnable(call: Call) = recoveryCode(call, true)

    private fun backupShowCode(call: Call) = recoveryCode(call, false)

    private fun recoveryCode(call: Call, create: Boolean) {
        authenticateThen("Messenger") { ok ->
            if (!ok || !privacy.recovery) {
                call.reject("auth_failed", "auth_failed")
                return@authenticateThen
            }
            backupJob(call) {
                val engine = backup()
                val code = if (create) {
                    check(!engine.enabled()) { "already_enabled" }
                    engine.enable()
                } else {
                    val secrets = engine.secrets() ?: throw IllegalStateException("not_enabled")
                    try { secrets.code } finally { secrets.key.fill(0) }
                }
                JSONObject().put("code", code)
            }
        }
    }

    private fun backupDisable(call: Call) {
        authenticateThen("Messenger") { ok ->
            if (!ok) {
                call.reject("auth_failed", "auth_failed")
                return@authenticateThen
            }
            backupJob(call) {
                val sp = backup().prefs()
                val old = sp.getString("folder", null)
                check(sp.commitChanges { clear() })
                BackupJobService.sync(context)
                releaseFolder(old)
                null
            }
        }
    }

    private fun releaseFolder(uri: String?) {
        if (uri == null) return
        try {
            context.contentResolver.releasePersistableUriPermission(
                uri.toUri(),
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        } catch (ignored: RuntimeException) {
        }
    }

    private fun exporter() = BackupExport(context, backupProgress = ::backupProgress)

    @Suppress("DEPRECATION")
    private fun launch(call: Call, intent: Intent, code: Int) {
        val a = activity
        if (a == null) {
            call.reject("failed", "failed")
            return
        }
        pending.put(code, call)?.reject("cancelled", "cancelled")
        Call.post {
            try {
                a.startActivityForResult(intent, code)
            } catch (e: RuntimeException) {
                pending.remove(code)?.reject("failed", "failed")
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == REQ_INSTALL_SOURCE) {
            val call = pending.remove(requestCode) ?: return false
            // Some Android builds return RESULT_CANCELED even after granting
            // access. Use the actual permission, and never reopen settings.
            if (UpdateEngine.canInstall(context)) installUpdate(call, false)
            else call.reject("install_permission")
            return true
        }
        if (requestCode != REQ_FOLDER && requestCode != REQ_CREATE && requestCode != REQ_RESTORE && requestCode != REQ_MAP) return false
        val call = pending.remove(requestCode) ?: return false
        when (requestCode) {
            REQ_MAP -> mapPicked(call, resultCode, data)
            REQ_FOLDER -> folderPicked(call, resultCode, data)
            REQ_CREATE -> createPicked(call, resultCode, data)
            else -> restorePicked(call, resultCode, data)
        }
        return true
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (videoCamera?.permissionResult(requestCode, grantResults) == true) return true
        if (requestCode != REQ_PERMS) return false
        if (::engine.isInitialized) engine.retryUnavailable()
        val call = pending.remove(REQ_PERMS) ?: return false
        call.resolve(states())
        return true
    }

    private fun backupChooseFolder(call: Call) {
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        launch(call, i, REQ_FOLDER)
    }

    private fun folderPicked(call: Call, resultCode: Int, data: Intent?) {
        val tree = data?.data
        if (resultCode != Activity.RESULT_OK || tree == null) {
            call.reject("cancelled", "cancelled")
            return
        }
        backupJob(call) {
            val sp = backup().prefs()
            val old = sp.getString("folder", null)
            val name = exporter().displayName(DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree)))
                ?: tree.lastPathSegment
            try {
                context.contentResolver.takePersistableUriPermission(
                    tree, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            } catch (e: SecurityException) {
                throw backupFailure(e)
            }
            check(sp.commitChanges {
                putString("folder", tree.toString()).putString("folderName", name)
                if (old != tree.toString()) remove("managedBackup").remove("managedName").remove("lastAt")
            })
            BackupJobService.sync(context)
            if (old != null && old != tree.toString()) releaseFolder(old)
            JSONObject().put("folder", name)
        }
    }

    private fun backupCreate(call: Call) {
        if (!backup().enabled()) {
            call.reject("not_enabled", "not_enabled")
            return
        }
        val mode = call.getString("mode", "pick")
        val sp = backup().prefs()
        val folder = sp.getString("folder", null)
        if (mode == "pick" || (mode == "now" && folder == null)) {
            val i = Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                .setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE, backupName())
            launch(call, i, REQ_CREATE)
            return
        }
        if (folder == null) {
            call.reject("no_folder", "no_folder")
            return
        }
        exportJob(call) {
            // Resume and folder selection can race. Check inside the same
            // serialized job as the write, after any previous commit.
            if (mode == "auto" && (folder != sp.getString("folder", null) ||
                    !BackupExport.due(System.currentTimeMillis(), sp.getLong("lastAt", 0L)))) {
                JSONObject().put("skipped", true)
            } else exporter().writeToFolder(folder, call.getObject("meta", JSONObject()))
        }
    }

    private fun createPicked(call: Call, resultCode: Int, data: Intent?) {
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            call.reject("cancelled", "cancelled")
            return
        }
        exportJob(call) {
            val cr = context.contentResolver
            val sp = backup().prefs()
            check(uri.toString() != sp.getString("managedBackup", null))
            val digest = MessageDigest.getInstance("SHA-256")
            // ACTION_CREATE_DOCUMENT gives the user control over this URI.
            // A read/metadata failure after a complete export must never
            // cause us to delete a document we do not manage.
            val size = cr.openOutputStream(uri, "wt").use { raw ->
                exporter().writeBackup(java.security.DigestOutputStream(checkNotNull(raw), digest), call.getObject("meta", JSONObject()))
            }
            backupProgress("checking")
            BackupRotation.publish(null, { uri }, { checkNotNull(cr.openInputStream(it)) },
                digest.digest(), {
                    // A separate manual copy must not defer the daily one.
                    if (sp.getString("folder", null) == null) {
                        sp.commitChanges { putLong("lastAt", System.currentTimeMillis()).remove("lastError") }
                    } else true
                }, {})
            exporter().created(exporter().displayName(uri) ?: backupName(), size)

        }
    }

    private fun backupRestore(call: Call) {
        if (call.getString("code") == null) {
            call.reject("bad_code", "bad_code")
            return
        }
        authenticateThen("Messenger") { ok ->
            if (!ok) {
                call.reject("auth_failed", "auth_failed")
                return@authenticateThen
            }
            val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
            launch(call, i, REQ_RESTORE)
        }
    }

    private fun restorePicked(call: Call, resultCode: Int, data: Intent?) {
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            call.reject("cancelled", "cancelled")
            return
        }
        run(restoreExec, call) {
            val be = backup()
            synchronized(backupGate) { check(stagedRestore == null && !Shared.restoring(context)) }
            val st = try {
                context.contentResolver.openInputStream(uri).use { raw ->
                    if (raw == null) throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
                    be.stage(BufferedInputStream(raw, 65536), call.getString("code", ""))
                }
            } catch (e: Exception) {
                throw backupFailure(e)
            }
            if (call.getBoolean("verifyOnly", false)) {
                try {
                    return@run be.verify(st, call.getObject("attachment", JSONObject()))
                } catch (e: Exception) {
                    throw backupFailure(e)
                } finally {
                    be.discard(st)
                }
            }
            val token = java.util.UUID.randomUUID().toString()
            try {
                val result = JSONObject().put("meta", JSONObject(requireNotNull(st.meta))).put("trial", token)
                stagedRestore = token to st
                alertHandler.postDelayed({
                    restoreExec.execute {
                        synchronized(backupGate) {
                            if (stagedRestore?.first == token) {
                                stagedRestore = null
                                be.discard(st)
                            }
                        }
                    }
                }, 120000L)
                result
            } catch (e: Exception) {
                stagedRestore = null
                be.discard(st)
                throw backupFailure(e)
            }
        }
    }

    private fun backupTransition(call: Call) {
        run(signalExec, call) {
            val token = need(call, "trial")
            val action = need(call, "action")
            val be = backup()
            try {
                synchronized(backupGate) {
                    when (action) {
                        "activate" -> {
                            val staged = checkNotNull(stagedRestore)
                            check(staged.first == token)
                            stagedRestore = null
                            try {
                                // Flush earlier native writes before changing the database.
                                storeExec.submit {}.get()
                                Shared.installRestore(context, staged.second, be.prepare(staged.second), token)
                            } finally {
                                be.discard(staged.second)
                            }
                        }
                        "accept" -> Shared.resolveRestore(context, token, true)
                        "rollback" -> {
                            stagedRestore?.takeIf { it.first == token }?.let {
                                stagedRestore = null
                                be.discard(it.second)
                            }
                            storeExec.submit {}.get()
                            Shared.resolveRestore(context, token, false)
                        }
                        else -> error("invalid restore action")
                    }
                }
            } catch (e: Exception) {
                throw backupFailure(e)
            }
            null
        }
    }

    private fun requestBatteryExemption(call: Call) {
        val ctx = context
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
        if (pm.isIgnoringBatteryOptimizations(ctx.packageName)) {
            call.resolve()
            return
        }
        try {
            activity?.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        } catch (_: android.content.ActivityNotFoundException) {
            runCatching { activity?.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                ("package:" + ctx.packageName).toUri())) }
        } catch (_: SecurityException) {
            // Device policy may block access to system settings.
        }
        call.resolve()
    }

    private fun granted(perm: String): Boolean = context.checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED

    private fun state(ok: Boolean, alias: String): String {
        if (ok) return "granted"
        val sp = context.getSharedPreferences("ripplo_perm", Context.MODE_PRIVATE)
        return if (sp.getBoolean(alias, false)) "denied" else "prompt"
    }

    private fun states(): JSONObject {
        val bt = granted(Manifest.permission.BLUETOOTH_SCAN) &&
            granted(Manifest.permission.BLUETOOTH_ADVERTISE) && granted(Manifest.permission.BLUETOOTH_CONNECT)
        val wifi = permissionStrings("wifi").all(::granted)
        val notif = if (Build.VERSION.SDK_INT >= 33) {
            granted(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            NotificationManagerCompat.from(context).areNotificationsEnabled()
        }
        val o = JSONObject()
        o.put("bluetooth", state(bt, "bluetooth"))
        o.put("wifi", state(wifi, "wifi"))
        o.put("notifications", state(notif, "notifications"))
        o.put("microphone", state(granted(Manifest.permission.RECORD_AUDIO), "microphone"))
        if (Build.VERSION.SDK_INT >= 34) {
            val nm = context.getSystemService(NotificationManager::class.java)
            o.put("fullscreen", if (nm != null && nm.canUseFullScreenIntent()) "granted" else "prompt")
        }
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        o.put("battery", if (pm.isIgnoringBatteryOptimizations(context.packageName)) "granted" else "prompt")
        return o
    }

    private fun checkPermissions(call: Call) {
        val result = states()
        // A service has no Activity and can never receive a permission-dialog result.
        if (resumingInbox && live === this && engine.canBootstrapInbox(resumingInbox, activity != null)) {
            result.put("inboxResume", "authorized")
        }
        call.resolve(result)
    }

    private fun permissionStrings(alias: String): Array<String> = when (alias) {
        "bluetooth" -> arrayOf(
            Manifest.permission.BLUETOOTH_SCAN,
            Manifest.permission.BLUETOOTH_ADVERTISE,
            Manifest.permission.BLUETOOTH_CONNECT,
        )
        "wifi" -> WifiPermissions.required(Build.VERSION.SDK_INT)
        "notifications" -> if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.POST_NOTIFICATIONS) else emptyArray()
        "microphone" -> arrayOf(Manifest.permission.RECORD_AUDIO)
        else -> emptyArray()
    }

    private fun requestPermissions(call: Call) {
        val s = states()
        val aliases = ArrayList<String>()
        context.getSharedPreferences("ripplo_perm", Context.MODE_PRIVATE).edit {
            if (s.getString("bluetooth") != "granted") {
                aliases.add("bluetooth")
                putBoolean("bluetooth", true)
            }
            if (s.getString("wifi") != "granted") {
                aliases.add("wifi")
                putBoolean("wifi", true)
            }
            if (Build.VERSION.SDK_INT >= 33 && s.getString("notifications") != "granted") {
                aliases.add("notifications")
                putBoolean("notifications", true)
            }
            if (s.getString("microphone") != "granted") {
                aliases.add("microphone")
                putBoolean("microphone", true)
            }
        }
        if (aliases.isEmpty()) {
            call.resolve(s)
            return
        }
        val a = activity
        if (a == null) {
            call.resolve(s)
            return
        }
        val perms = LinkedHashSet<String>()
        for (alias in aliases) perms.addAll(permissionStrings(alias))
        pending.put(REQ_PERMS, call)?.resolve(s)
        Call.post { ActivityCompat.requestPermissions(a, perms.toTypedArray(), REQ_PERMS) }
    }

    private fun setAutoUpdate(call: Call) {
        val on = call.getBoolean("enabled", false)
        context.getSharedPreferences(UpdateEngine.PREFS, Context.MODE_PRIVATE).edit {
            putBoolean(UpdateEngine.AUTO_OPT_IN, on)
            putBoolean("wifiOnly", call.getBoolean("wifiOnly", false))
        }
        if (on) UpdateJobService.schedule(context) else UpdateJobService.cancel(context)
        call.resolve()
    }

    private fun installUpdate(call: Call) = installUpdate(call, call.getBoolean("prompt", false))

    private fun installUpdate(call: Call, prompt: Boolean) {
        val url = call.getString("url", "")
        val sha = call.getString("sha256", "").lowercase(Locale.getDefault())
        if (!url.startsWith("https://") || !sha.matches(Regex("[0-9a-f]{64}"))) {
            call.reject("bad arguments")
            return
        }
        if (runCatching { ReleaseSource.validate(url) }.isFailure) return call.reject("invalid_update")
        if (!UpdateEngine.canInstall(context)) {
            if (!prompt) return call.reject("install_permission")
            if (pending.containsKey(REQ_INSTALL_SOURCE)) return call.reject("busy")
            val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                ("package:" + context.packageName).toUri())
            return launch(call, intent, REQ_INSTALL_SOURCE)
        }
        if (installCall != null || !UpdateEngine.busy.compareAndSet(false, true)) {
            call.reject("busy")
            return
        }
        val t = Thread({
            try {
                UpdateEngine.apply(context, url, sha, { p ->
                    val o = JSONObject()
                    o.put("progress", p)
                    emit("updateProgress", o)
                }, call)
            } catch (e: Exception) {
                call.reject(e.message ?: "update failed")
            } finally {
                UpdateEngine.busy.set(false)
            }
        }, "ripplo-update")
        t.isDaemon = true
        t.start()
    }

    private fun groupNotice(call: Call) {
        val duration = call.getString("remaining", "0").toLongOrNull() ?: 0L
        Notifier.groupNotice(context, if (foreground) 0L else duration)
        call.resolve()
    }

    private fun notifyUser(call: Call) {
        run(storeExec, call) {
            val buzz = call.getBoolean("buzz", false)
            val prefs = if (buzz) runCatching {
                Shared.readRow(context, Shared.dbKey(context), "kv", "settings")
            }.getOrNull() else null
            Notifier.message(context, call.getString("chatId", ""), call.getString("title"),
                call.getString("body"), buzz, call.getBoolean("pulseOnly", false),
                prefs?.optInt("buzzPulses", 3) ?: 3, prefs?.optInt("buzzRounds", 3) ?: 3,
                prefs?.optString("buzzStrength", "default") ?: "default")
            null
        }
    }

    companion object {
        @Volatile
        internal var installCall: Call? = null

        @Volatile
        internal var foreground = false

        @Volatile
        private var live: RipploMeshPlugin? = null
        // Called only on the background update thread. Never wait on the
        // main thread. A detached, busy or unresponsive engine defers the job.
        internal fun idleForUpdate(): Boolean {
            if (foreground || installCall != null || Looper.myLooper() == Looper.getMainLooper()) return false
            val plugin = live ?: return !MeshService.active
            val result = java.util.concurrent.CompletableFuture<Boolean>()
            plugin.alertHandler.post {
                fun free() = plugin === live && !foreground && installCall == null &&
                    !plugin.voiceActive && !plugin.visiblePip && plugin.relayOffer == null &&
                    !plugin.engine.transferring()
                val channel = plugin.updateIdle
                if (channel == null || !free() || result.isDone) {
                    result.complete(false)
                    return@post
                }
                try {
                    channel.invokeMethod("canInstall", null, object : MethodChannel.Result {
                        override fun success(value: Any?) { result.complete(value == true && free()) }
                        override fun error(code: String, message: String?, details: Any?) { result.complete(false) }
                        override fun notImplemented() { result.complete(false) }
                    })
                } catch (_: RuntimeException) {
                    result.complete(false)
                }
            }
            return try {
                result.get(2, java.util.concurrent.TimeUnit.SECONDS) && live === plugin && !foreground
            } catch (_: Exception) {
                result.cancel(false)
                false
            }
        }

        private val checkingDevice = java.util.concurrent.atomic.AtomicBoolean()
        private val deviceExec = Executors.newSingleThreadExecutor()
        private val shareExec = Executors.newSingleThreadExecutor()
        private val drainExec = Executors.newSingleThreadExecutor()
        private val callExec = Executors.newSingleThreadExecutor()
        private val signalExec = Executors.newSingleThreadExecutor()
        private val storeExec = Executors.newSingleThreadExecutor()
        private val backupGate = BackupExport.gate
        private val restoreExec = Executors.newSingleThreadExecutor()
        // A validated archive is not live
        // until Flutter has locked and closed the previous profile.
        @Volatile private var stagedRestore: Pair<String, BackupEngine.Staged>? = null
        private val backupExec = Executors.newSingleThreadExecutor()
        private const val REQ_FOLDER = 7101
        private const val REQ_CREATE = 7102
        private const val REQ_RESTORE = 7103
        private const val REQ_PERMS = 7104
        private const val REQ_MAP = 7105
        private const val REQ_INSTALL_SOURCE = 7106
        private val CHAT_ID = Regex("^[0-9A-HJKMNP-TV-Z]{16}$|^[A-Za-z0-9_-]{6,32}$")

        @JvmStatic
        fun callTokenValid(token: String?): Boolean = Opener.peek(token)

        internal fun declineRelay(peer: String, id: String) {
            val plugin = live ?: return
            val offer = plugin.relayOffer ?: return
            if (peer != offer.peer || id != offer.id) return
            plugin.clearRelayOffer()
            plugin.emit("relayDecline", JSONObject().put("peer", peer).put("id", id))
        }

        private fun b64(s: String): ByteArray = Base64.decode(s, Base64.DEFAULT)

        private fun enc(b: ByteArray): String = Base64.encodeToString(b, Base64.NO_WRAP)

        private fun arg(call: Call, name: String): ByteArray {
            val v = call.getString(name) ?: throw IllegalArgumentException("bad_message")
            return b64(v)
        }

        private fun need(call: Call, name: String): String =
            call.getString(name) ?: throw IllegalArgumentException("bad_args")

        private fun rowsResult(rows: List<NativeStore.Row>): JSONObject {
            val arr = JSONArray()
            for (row in rows) {
                val o = JSONObject()
                o.put("key", row.key)
                o.put("value", row.value)
                arr.put(o)
            }
            val r = JSONObject()
            r.put("rows", arr)
            return r
        }

        private fun backupName(): String =
            "Ripplo-backup-" + SimpleDateFormat("yyyyMMdd-HHmm", Locale.US).format(Date()) + ".rbk"

        @JvmStatic
        internal fun installResult(ok: Boolean, status: Int, message: String?) {
            val c = installCall
            installCall = null
            if (c == null) return
            if (ok) {
                val r = JSONObject()
                r.put("status", "success")
                c.resolve(r)
            } else {
                c.reject("install failed " + status + (if (message == null) "" else ": $message"))
            }
        }
    }
}
