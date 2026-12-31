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
import livekit.org.webrtc.*
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/** Bound only by the active Messenger call. All WebRTC mutations run on one worker. */
class DirectMediaService : Service() {
    private val context get() = applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "MessengerWebRTC") }
    private var active: Session? = null
    private val endpoint = Messenger(Handler(Looper.getMainLooper()) { msg ->
        if (msg.sendingUid == android.os.Process.myUid()) {
            try {
                handle(msg, DirectIpc.read(msg))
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
            val preview = requireNotNull(msg.data.getParcelable<Surface>("surface0"))
            val playback = requireNotNull(msg.data.getParcelable<Surface>("surface1"))
            active?.finish(false)
            val s = Session(token, call.argument<Boolean>("caller") == true,
                IcePolicy.from(call, call.argument<Boolean>("lan") != false), client, preview, playback)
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
                s.audio?.setEnabled(call.argument<Boolean>("muted") == false)
                s.pc?.setAudioRecording(true)
                s.pc?.setAudioPlayout(true)
            }
            "sent" -> if (call.argument<Boolean>("ok") != true) s.finish(true)
            "camera" -> {
                val enable = call.argument<Boolean>("on") == true
                if (enable && (!s.connected || checkSelfPermission(Manifest.permission.CAMERA) !=
                        PackageManager.PERMISSION_GRANTED)) return s.cameraError()
                val switching = enable && s.cameraWanted
                s.cameraWanted = enable
                s.run {
                    if (enable && !s.cameraWanted) return@run
                    try {
                        if (switching) s.resetVideo()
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
        val caller: Boolean,
        val policy: IcePolicy,
        val client: Messenger,
        previewSurface: Surface,
        playbackSurface: Surface,
    ) : PeerConnection.Observer, DataChannel.Observer {
        @Volatile private var closed = false
        @Volatile var cameraWanted = false
        @Volatile var connected = false
        var pc: PeerConnection? = null
        var audio: AudioTrack? = null
        private var factory: PeerConnectionFactory? = null
        private var controls: DataChannel? = null
        private var microphone: AudioSource? = null
        private var definition = HdDefinition()
        private var output = HdDefinition.Output(false, HdProfile.FPS)
        private val encoders by lazy { HdHardware.supported(encoder = true) }
        private val decoders by lazy { HdHardware.supported(encoder = false) }
        private var remoteCodecs = 0
        private var factoryCodecs = 0
        private var powerKnown = false

        private fun adaptVideo(next: HdDefinition.Output) {
            if (next == output) return
            val source = videoSource ?: return
            runCatching {
                source.adaptOutputFormat(next.width, next.height, next.fps)
                output = next
                camera?.setDefinition(next.full)
            }.onFailure {
                // A failed resize must never abort the audio connection.
                definition = HdDefinition()
                camera?.setDefinition(false)
                runCatching {
                    source.adaptOutputFormat(HdProfile.WIDTH, HdProfile.HEIGHT, HdProfile.BASE_FPS)
                    output = HdDefinition.Output(false, HdProfile.BASE_FPS)
                }
            }
        }

        fun resetVideo() {
            meter.reset()
            adaptVideo(definition.reset(conserve))
        }

        private var powerCheckAt = 0L
        private var conserve = false

        // Reuse connected video stats. No background timer or location data.
        private fun conserveVideo(now: Long): Boolean {
            if (now >= powerCheckAt) {
                powerCheckAt = now + 5000
                powerKnown = runCatching {
                    val power = context.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
                    val battery = context.getSystemService(Context.BATTERY_SERVICE) as android.os.BatteryManager
                    val level = battery.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)
                    conserve = power.isPowerSaveMode ||
                        power.currentThermalStatus >= android.os.PowerManager.THERMAL_STATUS_SEVERE ||
                        (level in 0..20 && !battery.isCharging)
                    camera?.samplePower(now, conserve)
                }.isSuccess
            }
            return conserve
        }
        private val meter = HdMeter()
        private var hdSender: RtpSender? = null
        private var startedPicture = false
        private var videoSource: VideoSource? = null
        private var video: VideoTrack? = null
        private var remoteVideo: VideoTrack? = null
        private var egl: EglBase? = null
        var camera: DirectCamera? = null
        private var id = if (caller) java.security.SecureRandom().nextLong() else 0L
        private var received = false
        private var sent = false
        private val localIce = LocalIce()
        private var localSet = false
        private var complete = false
        private val preview = sink(true, previewSurface)
        private val playback = sink(false, playbackSurface)
        @Volatile private var remotePaused = true

        private fun announceCamera() {
            val channel = controls ?: return
            if (channel.state() == DataChannel.State.OPEN) {
                val data = byteArrayOf(if (cameraWanted) 1 else 0)
                channel.send(DataChannel.Buffer(ByteBuffer.wrap(data), true))
            }
        }

        fun enableVideo(enable: Boolean) {
            if (enable) preview.resume() else preview.pause()
            if (enable) conserveVideo(android.os.SystemClock.elapsedRealtime())
            resetVideo()
            camera!!.setEnabled(enable)
            if (enable) {
                // Apply the sender limits again after SDP negotiation. Some
                // builds expose no encodings until the track is negotiated.
                hdSender?.let { configurePicture(it) }
                if (!startedPicture) {
                    startedPicture = true
                    runCatching { pc?.setBitrate(null, HdProfile.startRate(policy.lan), HdProfile.VIDEO_BPS) }
                }
            }
            video!!.setEnabled(enable)
            announceCamera()
        }

        fun consumed(self: Boolean) = (if (self) preview else playback).consumed()

        fun cameraError() {
            if (cameraWanted) {
                cameraWanted = false
                run { enableVideo(false) }
            }
            emit("cameraError")
        }

        private fun sink(self: Boolean, surface: Surface) = DirectSink(surface, self) { w, h, fps ->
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
                client.send(DirectIpc.message(MethodCall(event, mapOf("token" to token, "data" to data))))
            } catch (_: Exception) {
                finish(false)
            }
        }

        fun finish(notify: Boolean, stage: String = "engine") {
            if (closed) return
            closed = true
            cameraWanted = false
            if (active === this) active = null
            worker.execute {
                runCatching { camera?.setEnabled(false) }
                runCatching { controls?.unregisterObserver() }
                runCatching { controls?.dispose() }
                runCatching { video?.removeSink(preview) }
                runCatching { remoteVideo?.removeSink(playback) }
                runCatching { pc?.dispose() }
                runCatching { video?.dispose() }
                runCatching { videoSource?.dispose() }
                runCatching { audio?.dispose() }
                runCatching { microphone?.dispose() }
                runCatching { factory?.dispose() }
                runCatching { preview.close() }
                runCatching { playback.close() }
                runCatching { egl?.release() }
            }
            if (notify) runCatching {
                client.send(DirectIpc.message(MethodCall("failed", mapOf("token" to token, "data" to stage))))
            }
        }

        private fun configurePicture(sender: RtpSender) {
            runCatching {
                val params = sender.parameters
                params.degradationPreference = RtpParameters.DegradationPreference.MAINTAIN_RESOLUTION
                params.encodings.forEach {
                    it.maxBitrateBps = HdProfile.VIDEO_BPS
                    it.maxFramerate = HdProfile.FPS
                }
                sender.setParameters(params)
            }
        }

        fun open() {
            DirectIce.initialize(context)
            val root = EglBase.create()
            egl = root
            preview.init(root.eglBaseContext)
            playback.init(root.eglBaseContext)
            playback.pause()
            val f = PeerConnectionFactory.builder()
                .setVideoEncoderFactory(DefaultVideoEncoderFactory(root.eglBaseContext, true, true))
                .setVideoDecoderFactory(DefaultVideoDecoderFactory(root.eglBaseContext))
                .createPeerConnectionFactory()
            factory = f
            val p = requireNotNull(f.createPeerConnection(DirectIce.configuration(policy), this))
            pc = p
            // The local voice session owns audio until both peers are connected.
            p.setAudioRecording(false)
            p.setAudioPlayout(false)
            val mic = f.createAudioSource(MediaConstraints())
            microphone = mic
            val voice = f.createAudioTrack("voice", mic)
            audio = voice
            voice.setEnabled(false)
            val speech = p.addTrack(voice, listOf("conversation"))
            // Leave rate control and loss recovery to WebRTC. Prioritize speech
            // over video if the uplink cannot sustain both at full quality.
            runCatching {
                val params = speech.parameters
                params.encodings.forEach {
                    it.maxBitrateBps = HdProfile.VOICE_BPS
                    it.bitratePriority = 2.0
                }
                speech.setParameters(params)
            }
            val source = f.createVideoSource(false)
            videoSource = source
            source.adaptOutputFormat(HdProfile.WIDTH, HdProfile.HEIGHT, HdProfile.FPS)
            camera = DirectCamera(context, root.eglBaseContext, { cameraWanted && !closed },
                ::run, { powerKnown && !conserve && (encoders and factoryCodecs) != 0 }) {
                post { cameraError() }
            }.also { it.initCapturer(source.capturerObserver) }
            val picture = f.createVideoTrack("picture", source)
            video = picture
            picture.setEnabled(false)
            picture.addSink(preview)
            val sender = p.addTrack(picture, listOf("conversation"))
            hdSender = sender
            configurePicture(sender)
            runCatching {
                val hw = runCatching {
                    HardwareVideoEncoderFactory(root.eglBaseContext, true, true).supportedCodecs.map { it.name }
                }.getOrDefault(emptyList())
                factoryCodecs = HdDefinition.supported(hw)
                // Keep all compatible software fallbacks in the SDP.
                for (transceiver in p.transceivers) {
                    val type = transceiver.mediaType
                    val preferred = if (type == MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO) "opus" else HdProfile.videoCodec(hw)
                    val codecs = f.getRtpSenderCapabilities(type).codecs
                    if (codecs.any { it.name.equals(preferred, true) }) {
                        transceiver.setCodecPreferences(codecs.sortedBy { !it.name.equals(preferred, true) })
                    }
                }
            }
            controls = requireNotNull(p.createDataChannel("camera", DataChannel.Init().apply {
                negotiated = true
                id = 0
                ordered = true
            })).also { it.registerObserver(this) }
            if (caller) p.createOffer(Description(), MediaConstraints())
        }

        fun receive(call: MethodCall) {
            require(!received)
            val kind = call.argument<Int>("kind")
            val serial = requireNotNull(call.argument<Number>("id")).toLong()
            require(kind == if (caller) 2 else 1)
            if (caller) require(id == serial) else id = serial
            val bytes = requireNotNull(call.argument<List<ByteArray>>("parts")).single()
            require(bytes.size in 1..16384)
            val sdp = try { DirectIce.description(bytes.toString(Charsets.US_ASCII), policy, true, true) }
                catch (_: IllegalArgumentException) { return abort("sdp") }
            received = true
            val type = if (caller) SessionDescription.Type.ANSWER else SessionDescription.Type.OFFER
            pc!!.setRemoteDescription(Description(type), SessionDescription(type, sdp))
        }

        private fun failed() = post { finish(true) }

        private inner class Description(val remote: SessionDescription.Type? = null) : SdpObserver {
            override fun onCreateSuccess(sdp: SessionDescription) = run {
                pc!!.setLocalDescription(Description(), sdp)
            }
            override fun onSetSuccess() = run {
                // Retain a receiver owned by this connection. The onTrack
                // callback transceiver is disposed as soon as it returns.
                if (remote != null) {
                    bindRemoteVideo()
                    post { emit("remoteApplied") }
                }
                if (remote == SessionDescription.Type.OFFER) {
                    pc!!.createAnswer(Description(), MediaConstraints())
                } else if (remote == null) {
                    localSet = true
                    if (pc!!.iceGatheringState() == PeerConnection.IceGatheringState.COMPLETE) gathered()
                    later(policy.gatheringBudgetMs()) { publish(deadline = true) }
                }
            }
            override fun onSetFailure(error: String) = abort("sdp")
            override fun onCreateFailure(error: String) = abort("sdp")
        }

        // The receiving track may appear only once the answer is set.
        // Querying pc.receivers disposes the previous wrappers, so never
        // query it after the sink has been attached.
        private fun bindRemoteVideo() {
            if (remoteVideo != null) return
            val track = pc?.receivers?.firstNotNullOfOrNull { it.track() as? VideoTrack } ?: return
            track.addSink(playback)
            remoteVideo = track
        }

        override fun onTrack(transceiver: RtpTransceiver) {
            // Do not retain the ephemeral callback transceiver.
            run { bindRemoteVideo() }
        }

        private fun abort(stage: String) = post { finish(true,stage) }

        private fun later(delay: Long, action: () -> Unit) {
            main.postDelayed({ run(action) }, delay)
        }

        private fun gathered() {
            if (complete || !localSet) return
            complete = true
            // COMPLETE can race the last candidate callback on Android.
            // A temporarily empty candidate list is not a terminal failure.
            later(120) { publish() }
        }

        private fun publish(deadline: Boolean = false) {
            if (sent || !localSet) return
            val raw = pc?.localDescription?.description
            if (raw == null) {
                if (deadline) abort("sdp")
                return
            }
            val sdp = try {
                HdProfile.voiceOffer(localIce.description(raw, policy, true))
            } catch (_: NoIceAddress) {
                if (deadline) abort(when {
                    policy.relayOnly -> "turn"
                    else -> "gather"
                })
                return
            } catch (_: IllegalArgumentException) {
                abort("sdp")
                return
            }
            sent = true
            post {
                emit("signal", mapOf("kind" to if (caller) 1 else 2, "id" to id,
                    "parts" to listOf(sdp.toByteArray(Charsets.US_ASCII))))
            }
        }

        private val progress = InboundProgress()
        private val voiceQuality = VoiceQuality()
        @Volatile private var disrupted = false

        private fun stats() {
            if (closed || !connected) return
            run {
                pc?.getStats { report ->
                    val all = report.statsMap
                    val pair = all.values.firstOrNull { it.type == "candidate-pair" &&
                        it.members["nominated"] == true && it.members["state"] == "succeeded" }
                    val local = all[pair?.members?.get("localCandidateId")]?.members
                    val remote = all[pair?.members?.get("remoteCandidateId")]?.members
                    val route = local?.get("networkType")
                    val relayed = local?.get("candidateType") == "relay" || remote?.get("candidateType") == "relay"
                    val voice = all.values.firstOrNull { it.type == "inbound-rtp" && it.members["kind"] == "audio" }
                    val picture = all.values.firstOrNull { it.type == "inbound-rtp" && it.members["kind"] == "video" }
                    val sender = all[voice?.members?.get("remoteId")]?.takeIf { it.type == "remote-outbound-rtp" }
                        ?: voice?.let { inbound -> all.values.firstOrNull {
                            it.type == "remote-outbound-rtp" && it.members["localId"] == inbound.id
                        } }
                    val packets = (voice?.members?.get("packetsReceived") as? Number)?.toLong()
                    val sentPackets = (sender?.members?.get("packetsSent") as? Number)?.toLong()
                    val frames = (picture?.members?.get("framesDecoded") as? Number)?.toLong()
                    val sampledAt = android.os.SystemClock.elapsedRealtime()
                    val quality = voiceQuality.sample(sampledAt, voice?.id, packets,
                        (voice?.members?.get("packetsLost") as? Number)?.toLong(),
                        (voice?.members?.get("jitter") as? Number)?.toDouble(),
                        (pair?.members?.get("currentRoundTripTime") as? Number)?.toDouble())
                    val voiceLimited = (quality["lossPercent"] ?: 0) >= 10 ||
                        (quality["voiceJitterMs"] ?: 0) >= 40
                    val outbound = all.values.firstOrNull { it.type == "outbound-rtp" &&
                        it.members["kind"] == "video" }?.members
                    val reason = outbound?.get("qualityLimitationReason") as? String
                    val limited = reason == "bandwidth"
                    val available = (pair?.members?.get("availableOutgoingBitrate") as? Number)?.toLong()
                    if (outbound != null && cameraWanted) run {
                        if (!cameraWanted) return@run
                        val deviceLimited = conserveVideo(sampledAt)
                        val rate = meter.sample((report.timestampUs / 1000).toLong(), outbound)
                        val params = all[outbound["codecId"]]?.members
                        val codec = params?.get("mimeType") as? String
                        val supported = if (camera?.supportsFull == true && camera?.captureFps == HdProfile.FPS &&
                            !disrupted && powerKnown && HdDefinition.hardware(
                                outbound["powerEfficientEncoder"], outbound["encoderImplementation"])) {
                            HdDefinition.codec(codec, params?.get("sdpFmtpLine") as? String) and
                                encoders and factoryCodecs and remoteCodecs
                        } else 0
                        val shortSide = minOf((outbound["frameWidth"] as? Number)?.toInt() ?: 0,
                            (outbound["frameHeight"] as? Number)?.toInt() ?: 0)
                        adaptVideo(definition.sample(sampledAt, supported, reason, available,
                            deviceLimited || voiceLimited, rate?.first, shortSide))
                        val inbound = picture?.members
                        val source = all[outbound["mediaSourceId"]]?.members
                        val fpsIn = (source?.get("framesPerSecond") as? Number)?.toDouble()
                            ?.takeIf { it in 0.0..240.0 }?.let { Math.round(it).toInt() }
                        val metrics = mapOf(
                            "inputFps" to fpsIn, "cameraCap" to camera?.captureFps,
                            "deviceLimited" to deviceLimited,
                            "fps" to rate?.first, "kbps" to rate?.second,
                            "width" to outbound["frameWidth"], "height" to outbound["frameHeight"],
                            "rxWidth" to inbound?.get("frameWidth"), "rxHeight" to inbound?.get("frameHeight"),
                            "cap" to minOf(camera?.captureFps ?: output.fps, output.fps),
                            "codec" to codec?.substringAfter('/'), "reason" to reason,
                        )
                        post { if (cameraWanted) emit("videoStats", metrics) }
                    } else if (cameraWanted) {
                        // Do not keep the high resolution sensor active if
                        // the outbound RTP stream has disappeared.
                        resetVideo()
                    }
                    post {
                        if (!disrupted) {
                            emit("voiceStats", quality)
                            val stalled = progress.sample(sampledAt, voice?.id, packets, sentPackets,
                                if (remotePaused) null else picture?.id ?: "awaiting-video", frames ?: 0L)
                            if (stalled > 0) emit("mediaStall", stalled)
                        }
                        emit("mediaRoute", when (route) {
                            "cellular" -> "mobile"
                            "wifi", "ethernet", "vpn" -> route
                            else -> null
                        })
                        if (pair != null) emit("viaTurn", relayed)
                        emit("uploadLimited", limited)
                        main.postDelayed({ stats() }, 2000)
                    }
                }
            }
        }

        override fun onConnectionChange(state: PeerConnection.PeerConnectionState) = post {
            when (state) {
                PeerConnection.PeerConnectionState.CONNECTED -> {
                    disrupted = false
                    if (!connected) {
                        connected = true
                        run { bindRemoteVideo() }
                        emit("connected")
                        stats()
                    } else emit("reconnecting", false)
                }
                PeerConnection.PeerConnectionState.DISCONNECTED -> if (connected) {
                    disrupted = true
                    run { if (cameraWanted) resetVideo() }
                    progress.reset()
                    emit("reconnecting", true)
                }
                PeerConnection.PeerConnectionState.FAILED, PeerConnection.PeerConnectionState.CLOSED -> finish(true,"ice")
                else -> Unit
            }
        }
        override fun onMessage(buffer: DataChannel.Buffer) {
            if (!buffer.binary) return
            if (buffer.data.remaining() == 2) {
                if (buffer.data.get() != HdDefinition.CONTROL) return
                val mask = buffer.data.get().toInt()
                if (mask in 0..3) run { remoteCodecs = mask }
                return
            }
            if (buffer.data.remaining() != 1) return
            val flag = buffer.data.get().toInt()
            if (flag !in 0..1) return
            val on = flag == 1
            post {
                if (remotePaused != !on) progress.resetVideo()
                remotePaused = !on
                if (on) {
                    run {
                        bindRemoteVideo()
                        // Only in response to a video start, over the existing
                        // ordered encrypted channel. No model or device IDs.
                        runCatching {
                            val data = byteArrayOf(HdDefinition.CONTROL, decoders.toByte())
                            controls?.send(DataChannel.Buffer(ByteBuffer.wrap(data), true))
                        }
                    }
                    playback.resume()
                } else {
                    playback.pause()
                    emit("remoteOff")
                }
            }
        }
        override fun onStateChange() = run { announceCamera() }
        override fun onBufferedAmountChange(previousAmount: Long) {}
        override fun onIceGatheringChange(state: PeerConnection.IceGatheringState) {
            if (state == PeerConnection.IceGatheringState.COMPLETE) run { gathered() }
        }
        override fun onIceConnectionChange(state: PeerConnection.IceConnectionState) {}
        override fun onDataChannel(channel: DataChannel) = failed()
        override fun onSignalingChange(state: PeerConnection.SignalingState) {}
        override fun onIceConnectionReceivingChange(receiving: Boolean) {}
        override fun onIceCandidate(candidate: IceCandidate) = run {
            if (!sent) {
                localIce.add(candidate.sdpMLineIndex, candidate.sdpMid, candidate.sdp)
                if (complete) later(120) { publish() }
            }
        }
        override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) = run {
            if (!sent) candidates.forEach { localIce.remove(it.sdpMLineIndex, it.sdpMid, it.sdp) }
        }
        override fun onIceCandidateError(event: IceCandidateErrorEvent) = run {
        }
        override fun onAddStream(stream: MediaStream) {}
        override fun onRemoveStream(stream: MediaStream) {}
        override fun onRenegotiationNeeded() {}
    }
}
