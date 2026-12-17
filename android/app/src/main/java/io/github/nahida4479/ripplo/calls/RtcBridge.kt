package io.github.nahida4479.ripplo.calls

import android.content.Context
import io.github.nahida4479.ripplo.mesh.FilePipe
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import org.webrtc.*

// Keep at most one video message for less than a frame at 30 fps. A full
// SCTP send buffer is not packet loss. Once send() is attempted, never retry.
internal class RtcVideoSlot {
    companion object {
        const val LIMIT = 65536L
        const val WAIT_MS = 30L
    }

    private class Pending(val bytes: ByteArray, val until: Long, val reply: (Boolean) -> Unit)
    @Volatile private var pending: Pending? = null
    val waiting get() = pending != null

    // Called on the UI looper. Timeouts refer only to their own message.
    fun hold(bytes: ByteArray, now: Long, reply: (Boolean) -> Unit): () -> Unit {
        check(!waiting)
        val item = Pending(bytes, now + WAIT_MS, reply)
        pending = item
        return { if (pending === item) cancel() }
    }

    fun drain(now: Long, buffered: Long, send: (ByteArray) -> Boolean) {
        val item = pending ?: return
        if (now >= item.until) return cancel()
        if (buffered + item.bytes.size > LIMIT) return
        pending = null
        item.reply(runCatching { send(item.bytes) }.getOrDefault(false))
    }

    fun cancel() {
        val item = pending ?: return
        pending = null
        item.reply(false)
    }
}

/** Only a data channel. Capture, permissions and authenticated media stay in Messenger. */
class RtcBridge : FlutterPlugin, MethodChannel.MethodCallHandler {
    private val ui = Handler(Looper.getMainLooper())
    private lateinit var context: Context
    private lateinit var bridge: MethodChannel
    private var factory: PeerConnectionFactory? = null
    private val sessions = mutableMapOf<String, Session>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        bridge = MethodChannel(binding.binaryMessenger, "messenger/simplexRtc")
        bridge.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        bridge.setMethodCallHandler(null)
        sessions.values.toList().forEach { it.close() }
        factory?.dispose()
        factory = null
    }

    private fun factory(): PeerConnectionFactory {
        factory?.let { return it }
        PeerConnectionFactory.initialize(
            PeerConnectionFactory.InitializationOptions.builder(context)
                .setEnableInternalTracer(false).createInitializationOptions()
        )
        return PeerConnectionFactory.builder().createPeerConnectionFactory().also { factory = it }
    }

    override fun onMethodCall(call: MethodCall, reply: MethodChannel.Result) {
        val token = call.argument<String>("token") ?: return reply.error("session", null, null)
        val current = sessions[token]
        try {
            if (call.method == "start") {
                val fileToken = call.argument<String>("file")
                val pipe = fileToken?.let { requireNotNull(FilePipe.find(it)) }
                require(current == null)
                sessions.values.firstOrNull { (it.pipe == null) == (pipe == null) }?.close()
                val server = call.argument<String>("server")
                val ice = if (server == null) {
                    PeerConnection.IceServer.builder("stun:stun.cloudflare.com:3478").createIceServer()
                } else {
                    require(server.startsWith("turns:") && server.endsWith("?transport=tcp"))
                    PeerConnection.IceServer.builder(server)
                        .setUsername(requireNotNull(call.argument<String>("user")))
                        .setPassword(requireNotNull(call.argument<String>("password"))).createIceServer()
                }
                val config = PeerConnection.RTCConfiguration(listOf(ice))
                config.sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
                if (server != null) config.iceTransportsType = PeerConnection.IceTransportsType.RELAY
                val engine = factory()
                val next = Session(token, server != null, pipe)
                sessions[token] = next
                next.start(engine, config, call.argument("offer"))
                reply.success(true)
                return
            }
            if (current == null || current.token != token) return reply.success(false)
            when (call.method) {
                "answer" -> {
                    current.remote(SessionDescription.Type.ANSWER, requireNotNull(call.argument("sdp")))
                    reply.success(true)
                }
                "send" -> current.submit(requireNotNull(call.argument("data")), reply)
                "close" -> { current.close(); reply.success(true) }
                else -> reply.notImplemented()
            }
        } catch (_: Exception) {
            sessions[token]?.close()
            reply.error("rtc", null, null)
        } catch (_: LinkageError) {
            reply.error("unavailable", null, null)
        }
    }

    // WebRTC callbacks can arrive on the signaling thread. Serialize lifecycle
    // and channel access on the UI looper and ignore obsolete callbacks.
    private inner class Session(val token: String, val relayOnly: Boolean, val pipe: FilePipe?) :
        PeerConnection.Observer, DataChannel.Observer {
        private var pc: PeerConnection? = null
        private var dc: DataChannel? = null
        private val video = RtcVideoSlot()
        private var described = false
        private var opened = false
        private fun emit(event: String, value: Any? = null) {
            if (sessions[token] === this) bridge.invokeMethod(event, mapOf("token" to token, "value" to value))
        }
        private fun post(action: () -> Unit) {
            ui.post {
                if (sessions[token] === this) {
                    try { action() } catch (_: Exception) { fail() }
                }
            }
        }
        private fun fail() {
            if (sessions[token] !== this) return
            emit("failed")
            close()
        }
        fun close() {
            if (sessions[token] !== this) return
            sessions.remove(token)
            video.cancel()
            pipe?.release(cancel = true)
            dc?.unregisterObserver()
            dc?.dispose()
            dc = null
            pc?.dispose()
            pc = null
        }

        fun start(engine: PeerConnectionFactory, config: PeerConnection.RTCConfiguration, offer: String?) {
            val p = requireNotNull(engine.createPeerConnection(config, this))
            pc = p
            val init = DataChannel.Init().apply {
                negotiated = true
                id = 0
                ordered = pipe != null
                if (pipe == null) maxRetransmits = 0
            }
            dc = requireNotNull(p.createDataChannel("messenger", init))
            dc!!.registerObserver(this)
            if (offer == null) p.createOffer(Description(), MediaConstraints())
            else remote(SessionDescription.Type.OFFER, offer)
        }

        fun remote(type: SessionDescription.Type, sdp: String) {
            require(sdp.length in 1..8192)
            pc!!.setRemoteDescription(Description(remote = type), SessionDescription(type, sdp))
        }

        private inner class Description(val remote: SessionDescription.Type? = null) : SdpObserver {
            override fun onCreateSuccess(sdp: SessionDescription) = post {
                pc!!.setLocalDescription(Description(), sdp)
            }
            override fun onSetSuccess() = post {
                if (remote == SessionDescription.Type.OFFER) {
                    pc!!.createAnswer(Description(), MediaConstraints())
                } else if (remote == null) {
                    if (pc!!.iceGatheringState() == PeerConnection.IceGatheringState.COMPLETE) publish()
                    ui.postDelayed({ if (sessions[token] === this@Session) publish() }, 5000)
                }
            }
            override fun onSetFailure(error: String) = post { fail() }
            override fun onCreateFailure(error: String) = post { fail() }
        }

        private fun publish() {
            if (described) return
            val sdp = pc?.localDescription?.description ?: return fail()
            if (sdp.length > 8192 || !sdp.contains("a=candidate:") ||
                (relayOnly && !sdp.contains(" typ relay"))) return fail()
            described = true
            emit("description", sdp)
        }
        fun submit(data: ByteArray, reply: MethodChannel.Result) {
            val channel = dc ?: return reply.success(false)
            if (pipe != null || !opened || data.size !in 1..60030) return reply.success(false)
            if (data[0].toInt() == 4) {
                if (data.size == 31) video.cancel()
                if (video.waiting) return reply.success(false)
                if (data.size > 31 && channel.bufferedAmount() + data.size > RtcVideoSlot.LIMIT) {
                    val timeout = video.hold(data, SystemClock.elapsedRealtime()) { reply.success(it) }
                    ui.postDelayed({ timeout() }, RtcVideoSlot.WAIT_MS)
                    // Catch a drain racing the transition to waiting.
                    drainVideo()
                    return
                }
            }
            reply.success(send(data))
        }

        private fun drainVideo() {
            if (!video.waiting) return
            val buffered = runCatching { dc!!.bufferedAmount() }.getOrElse { return video.cancel() }
            video.drain(SystemClock.elapsedRealtime(), buffered, ::send)
        }

        private fun send(data: ByteArray): Boolean {
            val channel = dc ?: return false
            if (pipe != null || !opened || data.size !in 1..60030) return false
            val limit = if (data[0].toInt() == 4) RtcVideoSlot.LIMIT else 131072L
            // Include this frame in the budget. Audio keeps its own headroom.
            if (channel.bufferedAmount() + data.size > limit) return false
            return channel.send(DataChannel.Buffer(ByteBuffer.wrap(data), true))
        }
        // The worker is paced by DirectFile acknowledgements. Payloads never
        // cross the Flutter channel. Serialize sends with close on the UI looper.
        private fun sendBlock(data: ByteArray): Boolean {
            val task = FutureTask<Boolean> {
                val channel = dc
                sessions[token] === this && opened && channel != null &&
                    data.size in 1..FilePipe.MAX_FRAME && channel.bufferedAmount() < 1024 * 1024L &&
                    channel.send(DataChannel.Buffer(ByteBuffer.wrap(data), true))
            }
            if (!ui.post(task)) return false
            return runCatching { task.get(5, TimeUnit.SECONDS) }.getOrDefault(false)
        }
        override fun onStateChange() = post {
            when (dc?.state()) {
                DataChannel.State.OPEN -> { opened = true; pipe?.open(::sendBlock); emit("open") }
                DataChannel.State.CLOSED -> fail()
                else -> Unit
            }
        }
        override fun onMessage(buffer: DataChannel.Buffer) {
            val max = if (pipe == null) 60030 else FilePipe.MAX_FRAME
            if (!buffer.binary || buffer.data.remaining() !in 1..max) return
            val data = ByteArray(buffer.data.remaining())
            buffer.data.get(data)
            if (pipe != null) pipe.read(data) else post { emit("packet", data) }
        }
        override fun onIceGatheringChange(state: PeerConnection.IceGatheringState) {
            if (state == PeerConnection.IceGatheringState.COMPLETE) post { publish() }
        }
        override fun onIceConnectionChange(state: PeerConnection.IceConnectionState) {
            if (state == PeerConnection.IceConnectionState.FAILED) post { fail() }
        }
        override fun onDataChannel(channel: DataChannel) = post { channel.dispose(); fail() }
        override fun onBufferedAmountChange(previousAmount: Long) {
            if (video.waiting) post { drainVideo() }
        }
        override fun onSignalingChange(state: PeerConnection.SignalingState) {}
        override fun onIceConnectionReceivingChange(receiving: Boolean) {}
        override fun onIceCandidate(candidate: IceCandidate) {}
        override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) {}
        override fun onAddStream(stream: MediaStream) {}
        override fun onRemoveStream(stream: MediaStream) {}
        override fun onRenegotiationNeeded() {}
        override fun onAddTrack(receiver: RtpReceiver, streams: Array<out MediaStream>) {}
    }
}
