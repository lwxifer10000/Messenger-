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
import livekit.org.webrtc.*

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

/** Negotiated lanes use independent slots. In particular a message may be
 * delivered while an unrelated call or file transfer is still running. */
internal enum class RtcLane(val reliable: Boolean = false) {
    CALL, GROUP, PROBE, FILE(true), CHAT(true);

    companion object {
        fun select(chat: Boolean, file: Boolean, group: Boolean, probe: Boolean): RtcLane {
            require(listOf(chat, file, group, probe).count { it } <= 1)
            return when {
                chat -> CHAT
                file -> FILE
                group -> GROUP
                probe -> PROBE
                else -> CALL
            }
        }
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
        DirectIce.initialize(context)
        return PeerConnectionFactory.builder().createPeerConnectionFactory().also { factory = it }
    }

    override fun onMethodCall(call: MethodCall, reply: MethodChannel.Result) {
        val token = call.argument<String>("token") ?: return reply.error("session", null, null)
        val current = sessions[token]
        // A duplicate start must not tear down the original token's session.
        if (call.method == "start" && current != null) return reply.error("session", null, null)
        try {
            if (call.method == "start") {
                val fileToken = call.argument<String>("file")
                val pipe = fileToken?.let { requireNotNull(FilePipe.find(it)) }
                val lane = RtcLane.select(
                    call.argument<Boolean>("chat") == true, pipe != null,
                    call.argument<Boolean>("group") == true, call.argument<Boolean>("probe") == true
                )
                val policy = IcePolicy.from(call, false)
                if (lane == RtcLane.PROBE) {
                    require(policy.relayOnly && call.argument<String>("offer") == null)
                }
                when (lane) {
                    RtcLane.GROUP -> require(sessions.values.count { it.lane == lane } < 3)
                    RtcLane.CHAT -> require(policy.direct && sessions.values.none { it.lane == lane })
                    else -> sessions.values.firstOrNull { it.lane == lane }?.close()
                }
                val engine = factory()
                val incremental = lane == RtcLane.CALL && call.argument<Boolean>("incremental") == true
                val next = Session(token, policy, pipe, lane, incremental)
                sessions[token] = next
                val offer = call.argument<String>("offer")
                next.start(engine, DirectIce.configuration(policy), offer)
                reply.success(true)
                return
            }
            if (current == null || current.token != token) return reply.success(false)
            when (call.method) {
                "answer" -> {
                    current.remote(SessionDescription.Type.ANSWER, requireNotNull(call.argument("sdp")))
                    reply.success(true)
                }
                "iceFinal" -> reply.success(current.supplement(call.argument<String>("sdp")))
                "send" -> current.submit(requireNotNull(call.argument("data")), reply)
                "close" -> { current.close(); reply.success(true) }
                else -> reply.notImplemented()
            }
        } catch (_: Exception) {
            sessions[token]?.close()
            reply.error("rtc", null, null)
        } catch (_: AssertionError) {
            sessions[token]?.close()
            reply.error("unavailable", null, null)
        } catch (_: LinkageError) {
            sessions[token]?.close()
            reply.error("unavailable", null, null)
        }
    }

    // WebRTC callbacks can arrive on the signaling thread. Serialize lifecycle
    // and channel access on the UI looper and ignore obsolete callbacks.
    private inner class Session(val token: String, val policy: IcePolicy, val pipe: FilePipe?, val lane: RtcLane, val incremental: Boolean) :
        PeerConnection.Observer, DataChannel.Observer {
        private var pc: PeerConnection? = null
        private var dc: DataChannel? = null
        private val video = RtcVideoSlot()
        // The group envelope includes a per-request recording token.
        private val frameLimit = if (lane == RtcLane.GROUP) 61000 else 60030
        private var firstLocal: String? = null
        private var firstRemote: String? = null
        private var pendingRemote: String? = null
        private var remoteReady = false
        private var supplemented = false
        private var described = false
        private val localIce = LocalIce()
        private var localSet = false
        private var complete = false
        private var publishPending = false
        private var opened = false
        private val startedAt = SystemClock.elapsedRealtime()
        private var candidateCount = 0
        private var candidateErrors = 0
        private var diagnosticEvents = 0
        // Bounded stage-only local diagnostics; never log candidates, SDP,
        // addresses, tokens, server URLs, or vendor error text.
        private fun diagnostic(stage: String) {
            if (lane != RtcLane.CALL || diagnosticEvents >= 16) return
            diagnosticEvents++
            android.util.Log.d("MessengerRtc", "stage=$stage elapsedMs=${SystemClock.elapsedRealtime() - startedAt}" +
                " candidates=$candidateCount errors=$candidateErrors")
        }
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
        private fun fail(stage: String = "engine") {
            if (sessions[token] !== this) return
            diagnostic("failed-" + stage)
            emit("failed", stage)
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
                id = if (lane == RtcLane.CHAT) 2 else 0
                ordered = lane.reliable
                if (!lane.reliable) maxRetransmits = 0
            }
            val label = if (lane == RtcLane.CHAT) "messenger-chat" else "messenger"
            dc = requireNotNull(p.createDataChannel(label, init))
            dc!!.registerObserver(this)
            if (offer == null) p.createOffer(Description(), MediaConstraints())
            else remote(SessionDescription.Type.OFFER, offer)
        }

        fun remote(type: SessionDescription.Type, sdp: String) {
            require(sdp.length in 1..8192)
            val filtered = DirectIce.description(sdp, policy, false, true)
            firstRemote = filtered
            pc!!.setRemoteDescription(Description(remote = type), SessionDescription(type, filtered))
        }

        fun supplement(sdp: String?): Boolean {
            if (!incremental || supplemented || opened || sdp == null || sdp.length !in 1..8192) return false
            val safe = runCatching { DirectIce.description(sdp, policy, false, true) }.getOrNull() ?: return false
            if (!remoteReady) {
                pendingRemote = safe
                return true
            }
            val base = firstRemote ?: return false
            val mid = base.lineSequence().firstOrNull { it.startsWith("a=mid:") }?.substringAfter(':') ?: return false
            val additions = StagedIce.additions(base, safe)
            if (additions.isEmpty()) return false
            supplemented = true
            for (line in additions) {
                runCatching { pc?.addIceCandidate(IceCandidate(mid, 0, line.removePrefix("a="))) }
            }
            return true
        }

        private inner class Description(val remote: SessionDescription.Type? = null) : SdpObserver {
            override fun onCreateSuccess(sdp: SessionDescription) = post {
                pc!!.setLocalDescription(Description(), sdp)
            }
            override fun onSetSuccess() = post {
                if (remote != null) {
                    remoteReady = true
                    pendingRemote?.let { supplement(it) }
                    pendingRemote = null
                }
                if (remote == SessionDescription.Type.OFFER) {
                    pc!!.createAnswer(Description(), MediaConstraints())
                } else if (remote == null) {
                    localSet = true
                    if (incremental) schedulePublication()
                    if (pc!!.iceGatheringState() == PeerConnection.IceGatheringState.COMPLETE) gathered()
                    later(policy.gatheringBudgetMs()) { publish(deadline = true) }
                }
            }
            override fun onSetFailure(error: String) = post { fail("sdp") }
            override fun onCreateFailure(error: String) = post { fail("sdp") }
        }

        private fun abort(stage: String) = fail(stage)

        private fun later(delay: Long, action: () -> Unit) {
            ui.postDelayed({ post(action) }, delay)
        }

        private fun gathered() {
            if (complete || !localSet) return
            complete = true
            // COMPLETE can race the last candidate callback on Android.
            // A temporarily empty candidate list is not a terminal failure.
            schedulePublication()
        }

        // Only one pending callback per gathering round. Keep the deadline
        // as a separate fallback if the last usable candidate arrives late.
        private fun schedulePublication() {
            if (publishPending || (described && (!incremental || firstLocal == null))) return
            publishPending = true
            later(if (policy.adaptive && !complete) 65L else 120L) {
                publishPending = false
                publish()
            }
        }

        private fun publish(deadline: Boolean = false) {
            if (!localSet || opened || (described && (firstLocal == null || (!complete && !deadline)))) return
            val raw = pc?.localDescription?.description
            if (raw == null) {
                if (deadline && !described) abort("sdp")
                return
            }
            val direct = try {
                localIce.description(raw, policy, false)
            } catch (_: NoIceAddress) {
                if (deadline && !described) abort(when {
                    policy.relayOnly -> "turn"
                    else -> "gather"
                })
                return
            } catch (_: IllegalArgumentException) {
                if (!described) abort("sdp")
                return
            }
            if (described) {
                val first = firstLocal ?: return
                firstLocal = null
                if (StagedIce.additions(first, direct).isNotEmpty()) emit("iceFinal", direct)
                return
            }
            if (!complete && !deadline) {
                if (!incremental || !StagedIce.usable(direct, policy)) return
                firstLocal = direct
            }
            described = true
            diagnostic("description")
            emit("description", direct)
        }
        fun submit(data: ByteArray, reply: MethodChannel.Result) {
            val channel = dc ?: return reply.success(false)
            if (pipe != null || !opened || data.size !in 1..frameLimit) return reply.success(false)
            if (lane != RtcLane.CHAT && data[0].toInt() == 4) {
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
            if (pipe != null || !opened || data.size !in 1..frameLimit) return false
            val limit = if (lane != RtcLane.CHAT && data[0].toInt() == 4) RtcVideoSlot.LIMIT else 131072L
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
            val max = if (pipe == null) frameLimit else FilePipe.MAX_FRAME
            if (!buffer.binary || buffer.data.remaining() !in 1..max) return
            val data = ByteArray(buffer.data.remaining())
            buffer.data.get(data)
            if (pipe != null) pipe.read(data) else post { emit("packet", data) }
        }
        override fun onIceGatheringChange(state: PeerConnection.IceGatheringState) {
            post {
                diagnostic("gather-" + state.name)
                if (state == PeerConnection.IceGatheringState.COMPLETE) gathered()
            }
        }
        override fun onIceConnectionChange(state: PeerConnection.IceConnectionState) {
            post {
                diagnostic("ice-" + state.name)
                if (state == PeerConnection.IceConnectionState.FAILED) fail("ice")
            }
        }
        override fun onDataChannel(channel: DataChannel) = post { channel.dispose(); fail() }
        override fun onBufferedAmountChange(previousAmount: Long) {
            if (video.waiting) post { drainVideo() }
        }
        override fun onSignalingChange(state: PeerConnection.SignalingState) {}
        override fun onIceConnectionReceivingChange(receiving: Boolean) {}
        override fun onIceCandidate(candidate: IceCandidate) = post {
            candidateCount = (candidateCount + 1).coerceAtMost(1024)
            if (!described || firstLocal != null) {
                localIce.add(candidate.sdpMLineIndex, candidate.sdpMid, candidate.sdp)
                if (complete || incremental) schedulePublication()
            }
        }
        override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) = post {
            if (!described || firstLocal != null) candidates.forEach { localIce.remove(it.sdpMLineIndex, it.sdpMid, it.sdp) }
        }
        override fun onIceCandidateError(event: IceCandidateErrorEvent) = post {
            candidateErrors = (candidateErrors + 1).coerceAtMost(1024)
            if (candidateErrors <= 3) diagnostic("candidate-error")
        }
        override fun onAddStream(stream: MediaStream) {}
        override fun onRemoveStream(stream: MediaStream) {}
        override fun onRenegotiationNeeded() {}
        override fun onAddTrack(receiver: RtpReceiver, streams: Array<out MediaStream>) {}
    }
}
