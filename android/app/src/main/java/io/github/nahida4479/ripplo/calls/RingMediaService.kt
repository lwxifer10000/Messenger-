package io.github.nahida4479.ripplo.calls

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.app.Service
import android.content.Intent
import android.os.Message
import android.os.Messenger
import android.os.IBinder
import android.view.Surface
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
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

/** Private bound service. A native driver failure must not terminate Flutter,
 * the active voice service, or the user's messaging and radio connections. */
class RingMediaService : Service() {
    private val context get() = applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "MessengerRingRTC") }
    private var active: Session? = null
    private val endpoint = Messenger(Handler(Looper.getMainLooper()) { msg ->
        if (msg.sendingUid == android.os.Process.myUid()) {
            try {
                handle(msg, RingIpc.read(msg))
            } catch (_: Exception) {
                active?.finish(true)
            } catch (_: LinkageError) {
                active?.finish(true)
            } catch (_: AssertionError) {
                active?.finish(true)
            }
        }
        true
    })

    override fun onBind(intent: Intent): IBinder = endpoint.binder

    override fun onUnbind(intent: Intent): Boolean {
        active?.finish(false)
        return false
    }

    override fun onDestroy() {
        active?.finish(false)
        worker.shutdown()
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun handle(msg: Message, call: MethodCall) {
        val token = call.argument<String>("token") ?: return
        val client = msg.replyTo ?: return
        if (call.method == "start") {
            val local = requireNotNull(call.argument<ByteArray>("local"))
            val peer = requireNotNull(call.argument<ByteArray>("peer"))
            require(local.size == 33 && peer.size == 33 && !local.contentEquals(peer))
            val preview = requireNotNull(msg.data.getParcelable<Surface>("surface0"))
            val playback = requireNotNull(msg.data.getParcelable<Surface>("surface1"))
            active?.finish(false)
            val s = Session(token, local, peer, call.argument<Boolean>("caller") == true,
                call, client, preview, playback)
            active = s
            s.run { s.open() }
            return
        }
        val s = active?.takeIf { it.token == token && it.client == client } ?: return
        when (call.method) {
            "end" -> s.finish(false)
            "signal" -> s.run { s.receive(call) }
            "consumed" -> s.consumed(call.argument<Boolean>("self") == true)
            "mute" -> if (s.connected) s.run {
                s.manager!!.setAudioEnable(call.argument<Boolean>("muted") == false)
            }
            "sent" -> s.run {
                val id = CallId(call.argument<Number>("id")!!.toLong())
                if (id == s.currentId) {
                    if (call.argument<Boolean>("ok") == true) s.manager!!.messageSent(id)
                    else s.manager!!.messageSendFailure(id)
                }
            }
            "camera" -> {
                val enable = call.argument<Boolean>("on") == true
                if (enable && (!s.connected || checkSelfPermission(Manifest.permission.CAMERA) !=
                        PackageManager.PERMISSION_GRANTED)) return s.cameraError()
                val switching = enable && s.cameraWanted
                s.cameraWanted = enable
                s.run {
                    if (enable && !s.cameraWanted) return@run
                    try {
                        if (enable) s.camera!!.select(call.argument<Boolean>("front") != false)
                        if (!switching) s.enableVideo(enable)
                    } catch (e: Exception) {
                        if (!enable) throw e
                        main.post { if (active === s) s.cameraError() }
                    }
                }
            }
        }
    }

    private inner class Session(
        val token: String,
        val local: ByteArray,
        val peer: ByteArray,
        val caller: Boolean,
        val options: MethodCall,
        val client: Messenger,
        previewSurface: Surface,
        playbackSurface: Surface,
    ) : CallManager.Observer, Remote {
        @Volatile private var closed = false
        @Volatile var cameraWanted = false
        var connected = false
        private var egl: EglBase? = null
        var camera: RingCamera? = null
        var manager: CallManager? = null
        var currentId: CallId? = null
        private var accepted = false
        private val preview = sink(true, previewSurface)
        private val playback = sink(false, playbackSurface)
        private var remotePaused = false
        private val relay = options.argument<String>("server")

        override fun recipientEquals(remote: Remote?) = remote === this

        fun enableVideo(enable: Boolean) {
            if (enable) preview.resume() else preview.pause()
            manager!!.setVideoEnable(enable, false)
        }

        fun consumed(self: Boolean) = (if (self) preview else playback).consumed()

        fun cameraError() {
            if (cameraWanted) {
                cameraWanted = false
                run { enableVideo(false) }
            }
            emit("cameraError")
        }

        private fun sink(self: Boolean, surface: Surface) = RingSink(surface, self) { w, h, fps ->
            post {
                if ((self && !cameraWanted) || (!self && remotePaused)) return@post
                emit(if (fps == null) "size" else "frame",
                    mapOf("self" to self, "width" to w, "height" to h, "fps" to fps))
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
                catch (_: AssertionError) { post { finish(true) } }
            }
        }

        fun emit(event: String, data: Any? = null) {
            if (closed) return
            try {
                client.send(RingIpc.message(MethodCall(event, mapOf("token" to token, "data" to data))))
            } catch (_: Exception) {
                finish(false)
            }
        }

        fun finish(notify: Boolean) {
            if (closed) return
            closed = true
            cameraWanted = false
            if (active === this) active = null
            worker.execute {
                runCatching { camera?.setEnabled(false) }
                // close() drains the call manager. Never race it with a second
                // reset() or ask for an active call context after an ICE failure.
                runCatching { manager?.close() }
                runCatching { preview.close() }
                runCatching { playback.close() }
                runCatching { egl?.release() }
            }
            if (notify) runCatching {
                client.send(RingIpc.message(MethodCall("failed", mapOf("token" to token))))
            }
        }

        fun open() {
            RingRuntime.initialize(context)
            val root = EglBase.create()
            egl = root
            preview.init(root.eglBaseContext)
            playback.init(root.eglBaseContext)
            camera = RingCamera(context, root.eglBaseContext, { cameraWanted && !closed }, ::run) {
                post { cameraError() }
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
            emit("signal", mapOf("id" to id.longValue(), "kind" to kind, "parts" to parts))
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
                CallEvent.LOCAL_CONNECTED, CallEvent.REMOTE_CONNECTED -> if (!connected) {
                    connected = true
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
