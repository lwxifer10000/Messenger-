package io.github.nahida4479.ripplo.calls

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import org.signal.ringrtc.*
import org.signal.ringrtc.CallManager.*
import org.webrtc.EglBase
import org.webrtc.PeerConnection
import java.time.Instant
import java.util.UUID
import java.util.concurrent.Executors

internal object RingRuntime {
    private var ready = false
    // Do not log addresses, credentials or opaque signaling packets.
    private val quiet = object : Log.Logger {
        override fun v(t: String?, m: String?, e: Throwable?) {}
        override fun d(t: String?, m: String?, e: Throwable?) {}
        override fun i(t: String?, m: String?, e: Throwable?) {}
        override fun w(t: String?, m: String?, e: Throwable?) {}
        override fun e(t: String?, m: String?, e: Throwable?) {}
    }

    @Synchronized fun initialize(context: Context) {
        if (ready) return
        CallManager.initialize(context.applicationContext, quiet, emptyMap())
        ready = true
    }
}

/** One accepted Messenger call owns one RingRTC manager. All native calls
 * are serialized away from Flutter and RingRTC's own callback threads. */
internal class RingHost(
    private val context: Context,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
    private val audio: CallAudio,
    private val visible: () -> Boolean
) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "MessengerRingRTC") }
    private val bridge = MethodChannel(messenger, "messenger/ringrtc")
    private var active: Session? = null
    private var detached = false

    init {
        bridge.setMethodCallHandler(::handle)
        audio.onVoiceStop = { active?.finish(false) }
    }

    fun pauseCamera(error: Boolean = false) {
        active?.let { s ->
            if (s.cameraWanted) {
                s.cameraWanted = false
                s.run { s.enableVideo(false) }
                s.emit(if (error) "cameraError" else "cameraOff")
            }
        }
    }

    fun detach() {
        detached = true
        active?.finish(false)
        audio.onVoiceStop = null
        bridge.setMethodCallHandler(null)
        worker.shutdown()
    }

    private fun cameraAllowed() = visible() &&
        context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val token = call.argument<String>("token")
        if (token.isNullOrEmpty() || detached) return result.success(false)
        val current = active
        try {
            if (call.method == "start") {
                if (current != null || !audio.hasVoice || Build.VERSION.SDK_INT < 26) return result.success(false)
                val local = requireNotNull(call.argument<ByteArray>("local"))
                val peer = requireNotNull(call.argument<ByteArray>("peer"))
                require(local.size == 33 && peer.size == 33 && !local.contentEquals(peer))
                val s = Session(token, local, peer, call.argument<Boolean>("caller") == true, call)
                active = s
                s.run { s.open() }
                return result.success(true)
            }
            val s = current?.takeIf { it.token == token } ?: return result.success(false)
            when (call.method) {
                "end" -> s.finish(false)
                "signal" -> s.run { s.receive(call) }
                "camera" -> {
                    val enable = call.argument<Boolean>("on") == true
                    if (enable && (!s.connected || !cameraAllowed())) return result.success(false)
                    val switching = enable && s.cameraWanted
                    s.cameraWanted = enable
                    s.run {
                        if (enable && !s.cameraWanted) return@run
                        try {
                            if (enable) s.camera!!.select(call.argument<Boolean>("front") != false)
                            if (!switching) s.enableVideo(enable)
                        } catch (e: Exception) {
                            if (!enable) throw e
                            main.post { if (active === s) pauseCamera(error = true) }
                        }
                    }
                }
                else -> return result.notImplemented()
            }
            result.success(true)
        } catch (_: Exception) {
            active?.takeIf { it.token == token }?.finish(true)
            result.success(false)
        }
    }

    private inner class Session(
        val token: String,
        val local: ByteArray,
        val peer: ByteArray,
        val caller: Boolean,
        val options: MethodCall
    ) : CallManager.Observer, Remote {
        @Volatile private var closed = false
        @Volatile var cameraWanted = false
        var connected = false
        private var egl: EglBase? = null
        var camera: RingCamera? = null
        var manager: CallManager? = null
        private var currentId: CallId? = null
        private var accepted = false
        private val preview = sink(true)
        private val playback = sink(false)
        private var remotePaused = false
        private val relay = options.argument<String>("server")

        override fun recipientEquals(remote: Remote?) = remote === this

        fun enableVideo(enable: Boolean) {
            if (enable) preview.resume() else preview.pause()
            manager!!.setVideoEnable(enable, false)
        }

        private fun sink(self: Boolean) = RingSink(textures.createSurfaceTexture(), self) { id, w, h, fps ->
            post {
                if ((self && !cameraWanted) || (!self && remotePaused)) return@post
                emit("frame", mapOf("self" to self, "texture" to id,
                    "width" to w, "height" to h, "fps" to fps))
            }
        }

        private fun post(action: () -> Unit) {
            main.post { if (!closed && active === this) action() }
        }

        fun run(action: () -> Unit) {
            if (closed || worker.isShutdown) return
            worker.execute {
                if (!closed) try { action() }
                catch (_: Exception) { post { finish(true) } }
                catch (_: LinkageError) { post { finish(true) } }
            }
        }

        fun emit(event: String, data: Any? = null, result: MethodChannel.Result? = null) {
            if (!closed && !detached) bridge.invokeMethod(event, mapOf("token" to token, "data" to data), result)
        }

        fun finish(notify: Boolean) {
            if (closed) return
            if (notify) emit("failed")
            closed = true
            cameraWanted = false
            active = null
            val resume = connected
            worker.execute {
                runCatching { manager?.setAudioEnable(false) }
                runCatching { camera?.setEnabled(false) }
                runCatching { manager?.reset() }
                runCatching { manager?.close() }
                preview.close()
                playback.close()
                runCatching { egl?.release() }
                main.post {
                    preview.entry.release()
                    playback.entry.release()
                    if (resume && active == null && !detached) audio.restoreVoice()
                }
            }
        }

        fun open() {
            RingRuntime.initialize(context)
            val root = EglBase.create()
            egl = root
            preview.init(root.eglBaseContext)
            playback.init(root.eglBaseContext)
            camera = RingCamera(context, root.eglBaseContext, { cameraWanted && !closed }, ::run) {
                post { pauseCamera(error = true) }
            }
            val m = requireNotNull(CallManager.createCallManager(this, root, AudioConfig()))
            manager = m
            if (caller) m.call(this, CallMediaType.VIDEO_CALL, 1)
        }

        private fun ice(): List<PeerConnection.IceServer> {
            if (options.argument<Boolean>("lan") == true) {
                require(relay == null)
                return emptyList()
            }
            if (relay == null) return listOf(PeerConnection.IceServer
                .builder("stun:stun.cloudflare.com:3478").createIceServer())
            require(relay.startsWith("turns:") && relay.endsWith("?transport=tcp"))
            return listOf(PeerConnection.IceServer.builder(relay)
                .setUsername(requireNotNull(options.argument<String>("user")))
                .setPassword(requireNotNull(options.argument<String>("password"))).createIceServer())
        }

        fun receive(call: MethodCall) {
            val m = manager!!
            val id = CallId(call.argument<Number>("id")!!.toLong())
            val parts = requireNotNull(call.argument<List<ByteArray>>("parts"))
            require(parts.size in 1..32 && parts.all { it.size in 1..16384 })
            when (call.argument<Int>("kind")) {
                1 -> {
                    require(!caller && currentId == null)
                    currentId = id
                    m.receivedOffer(id, this, 1, parts.single(), 0L, CallMediaType.VIDEO_CALL, 1, peer, local)
                }
                2 -> {
                    require(caller && id == currentId)
                    m.receivedAnswer(id, this, 1, parts.single(), peer, local)
                }
                3 -> {
                    require(id == currentId)
                    m.receivedIceCandidates(id, this, 1, parts)
                }
                else -> error("signal")
            }
        }

        private fun send(id: CallId, kind: Int, parts: List<ByteArray>) = post {
            emit("signal", mapOf("id" to id.longValue(), "kind" to kind, "parts" to parts),
                object : MethodChannel.Result {
                    override fun success(result: Any?) = run {
                        if (result == true) manager!!.messageSent(id) else manager!!.messageSendFailure(id)
                    }
                    override fun error(code: String, message: String?, details: Any?) = success(false)
                    override fun notImplemented() = success(false)
                })
        }

        override fun onStartCall(remote: Remote, id: CallId, outgoing: Boolean, media: CallMediaType) = post {
            run {
                require(caller == outgoing && (currentId == null || currentId == id))
                currentId = id
                manager!!.proceed(id, preview, playback, camera!!, ice(), relay != null, DataMode.NORMAL,
                    null, VideoConfig().apply {
                        // RingRTC intersects these flags with both device capabilities
                        // and the negotiated codecs. Keep software HEVC off.
                        enableHardwareH265Encode = true
                        enableHardwareH265Decode = true
                        enableHardwareVp9Encode = true
                        enableHardwareVp9Decode = true
                        enableSoftwareVp9Decode = true
                    }, null, true, false, null)
            }
        }

        override fun onCallEvent(remote: Remote, event: CallEvent) = post {
            when (event) {
                CallEvent.LOCAL_RINGING -> if (!caller && !accepted) {
                    // The Messenger invitation was explicitly accepted first.
                    accepted = true
                    run { manager!!.acceptCall(currentId!!) }
                }
                CallEvent.LOCAL_CONNECTED, CallEvent.REMOTE_CONNECTED -> if (!connected && audio.hasVoice) {
                    connected = true
                    audio.useRingAudio { muted -> run { manager!!.setAudioEnable(!muted) } }
                    emit("connected")
                }
                CallEvent.REMOTE_VIDEO_DISABLE -> {
                    remotePaused = true
                    playback.pause()
                    emit("remoteOff")
                }
                CallEvent.REMOTE_VIDEO_ENABLE -> {
                    remotePaused = false
                    playback.resume()
                }
                CallEvent.RECONNECTING -> emit("reconnecting", true)
                CallEvent.RECONNECTED -> {
                    playback.resetTiming()
                    emit("reconnecting", false)
                }
                else -> Unit
            }
        }

        override fun onSendOffer(id: CallId, r: Remote, d: Int, b: Boolean, bytes: ByteArray, media: CallMediaType) =
            send(id, 1, listOf(bytes))
        override fun onSendAnswer(id: CallId, r: Remote, d: Int, b: Boolean, bytes: ByteArray) =
            send(id, 2, listOf(bytes))
        override fun onSendIceCandidates(id: CallId, r: Remote, d: Int, b: Boolean, candidates: List<ByteArray>) =
            send(id, 3, candidates)
        override fun onSendHangup(id: CallId, r: Remote, d: Int, b: Boolean, type: HangupType, device: Int) = post { finish(true) }
        override fun onSendBusy(id: CallId, r: Remote, d: Int, b: Boolean) = post { finish(true) }
        override fun onCallEnded(r: Remote, reason: CallEndReason, summary: CallSummary) = post { finish(true) }
        override fun onCallConcluded(r: Remote) = post { finish(true) }
        override fun onAudioLevels(r: Remote, mic: Int, out: Int) {}
        override fun onNetworkRouteChanged(r: Remote, route: NetworkRoute) = post {
            // Report only the local adapter used for media, never addresses or
            // ICE candidates. The signaling path can be on a different network.
            emit("mediaRoute", when (route.localAdapterType) {
                PeerConnection.AdapterType.WIFI -> "wifi"
                PeerConnection.AdapterType.CELLULAR, PeerConnection.AdapterType.CELLULAR_2G,
                PeerConnection.AdapterType.CELLULAR_3G, PeerConnection.AdapterType.CELLULAR_4G,
                PeerConnection.AdapterType.CELLULAR_5G -> "mobile"
                PeerConnection.AdapterType.VPN -> "vpn"
                PeerConnection.AdapterType.ETHERNET -> "ethernet"
                else -> null
            })
        }
        override fun onLowBandwidthForVideo(r: Remote, recovered: Boolean) = post {
            // This signal describes uplink starvation, not permission to
            // change cameras, renegotiate the route or select DataMode.LOW.
            if (connected) emit("uploadLimited", !recovered)
        }
        // No Signal account, group services or external HTTP client.
        override fun onSendHttpRequest(id: Long, url: String, method: HttpMethod, headers: List<HttpHeader>?, body: ByteArray?) =
            post { run { manager!!.httpRequestFailed(id) } }
        override fun onSendCallMessage(recipient: UUID, message: ByteArray, urgency: CallMessageUrgency) {}
        override fun onSendCallMessageToGroup(id: ByteArray, message: ByteArray, urgency: CallMessageUrgency, recipients: List<UUID>) {}
        override fun onSendCallMessageToAdhocGroup(message: ByteArray, urgency: CallMessageUrgency, expiration: Instant, recipients: Map<UUID, ByteArray>) {}
        override fun onGroupCallRingUpdate(id: ByteArray, ring: Long, sender: UUID, update: RingUpdate) {}
    }
}
