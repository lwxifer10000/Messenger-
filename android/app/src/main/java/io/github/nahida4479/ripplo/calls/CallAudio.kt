package io.github.nahida4479.ripplo.calls

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.nahida4479.ripplo.bridge.Call
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

internal class CallAudio(
    private val ctx: Context,
    private val messenger: BinaryMessenger,
    private val activeChanged: (Boolean) -> Unit,
) :
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null

    @Volatile
    private var sink: EventChannel.EventSink? = null

    @Volatile
    private var record: AudioRecord? = null

    @Volatile
    private var track: AudioTrack? = null
    private var aec: AcousticEchoCanceler? = null
    private var ns: NoiseSuppressor? = null
    private var captureThread: Thread? = null
    private var playThread: Thread? = null

    @Volatile
    private var muted = false

    @Volatile
    private var writtenFrames = 0L
    private val queue = LinkedBlockingQueue<ByteArray>()
    private val queuedBytes = AtomicInteger()
    private var savedMode = AudioManager.MODE_NORMAL
    private var routed = false
    private var selectedSpeaker = false
    private var playoutLimit = VoicePlayout.MAX_FRAMES
    private var restartedOutput = false
    private var routeObserver: AudioManager.OnCommunicationDeviceChangedListener? = null
    private var outputObserver: AudioDeviceCallback? = null
    private var session: String? = null
    internal var onVoiceStop: (() -> Unit)? = null
    internal var onDirectMute: ((Boolean) -> Unit)? = null
    internal val hasVoice get() = session != null

    // Keep the notification, focus, speaker route and mute selection while
    // transferring ownership of the microphone to or from WebRTC.
    fun useDirectAudio(mute: (Boolean) -> Unit) {
        check(hasVoice && onDirectMute == null)
        stopCapture()
        stopTrack()
        onDirectMute = mute
        mute(muted)
    }

    fun restoreVoice() {
        if (onDirectMute == null) return
        onDirectMute = null
        if (!hasVoice) return
        try {
            startTrack()
            startCapture(false)
        } catch (_: Exception) {
            val token = session
            stopAll()
            methods?.invokeMethod("audioEnded", token)
        }
    }

    fun attach() {
        val m = MethodChannel(messenger, "ripplo/audio")
        m.setMethodCallHandler(this)
        methods = m
        val e = EventChannel(messenger, "ripplo/audio/pcm")
        e.setStreamHandler(this)
        events = e
    }

    private val cueGeneration = AtomicInteger()

    // A separate local output keeps feedback out of the microphone encoder
    // and lets the short end cue finish when the voice stream is torn down.
    private fun playCue(connected: Boolean) {
        val generation = cueGeneration.incrementAndGet()
        kotlin.concurrent.thread(name = "call-cue", isDaemon = true) {
            var output: AudioTrack? = null
            try {
                val duration = if (connected) 190 else 150
                val samples = ShortArray(RATE * duration / 1000)
                fun pulse(offset: Int, length: Int, hz: Double) {
                    val n = RATE * length / 1000
                    val start = RATE * offset / 1000
                    for (i in 0 until n) {
                        val envelope = minOf(1.0, i / 240.0, (n - 1 - i) / 720.0)
                        val wave = kotlin.math.sin(2.0 * Math.PI * hz * i / RATE)
                        samples[start + i] = (3300 * envelope * wave).toInt().toShort()
                    }
                }
                if (connected) {
                    pulse(0, 70, 554.0)
                    pulse(85, 105, 831.0)
                } else {
                    pulse(0, 55, 659.0)
                    pulse(70, 80, 392.0)
                }
                if (generation != cueGeneration.get()) return@thread
                val player = AudioTrack.Builder()
                    .setAudioAttributes(AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    .setAudioFormat(AudioFormat.Builder().setSampleRate(RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                    .setTransferMode(AudioTrack.MODE_STATIC)
                    .setBufferSizeInBytes(samples.size * 2).build()
                output = player
                if (player.write(samples, 0, samples.size) != samples.size ||
                    generation != cueGeneration.get()) return@thread
                player.play()
                repeat((duration + 80) / 10) {
                    if (generation != cueGeneration.get()) return@thread
                    Thread.sleep(10)
                }
            } catch (_: Exception) {
                // Optional feedback must never end the call.
            } finally {
                runCatching { output?.release() }
            }
        }
    }

    fun detach() {
        cueGeneration.incrementAndGet()
        stopAll()
        methods?.setMethodCallHandler(null)
        methods = null
        events?.setStreamHandler(null)
        events = null
        sink = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            if (call.method != "audioStart" && (session == null || session != call.argument<String>("session"))) {
                result.success(null)
                return
            }
            when (call.method) {
                "callCue" -> {
                    runCatching { playCue(call.argument<Boolean>("connected") == true) }
                    result.success(null)
                }
                "audioStart" -> {
                    cueGeneration.incrementAndGet()
                    val token = requireNotNull(call.argument<String>("session"))
                    Ringer.stop()
                    start(call.argument<Boolean>("raw") ?: false)
                    session = token
                    val manager = ctx.getSystemService(AudioManager::class.java)
                    val observer = AudioManager.OnCommunicationDeviceChangedListener {
                        if (session == token) methods?.invokeMethod("audioRouteChanged", token)
                    }
                    runCatching {
                        requireNotNull(manager).addOnCommunicationDeviceChangedListener(ctx.mainExecutor, observer)
                        routeObserver = observer
                    }
                    activeChanged(true)
                    VoiceService.start(ctx, token) {
                        if (session == token) {
                            stopAll()
                            methods?.invokeMethod("audioEnded", token)
                        }
                    }
                    result.success(null)
                }
                "audioPlay" -> {
                    val pcm = call.argument<ByteArray>("pcm")
                    if (pcm == null) {
                        result.error("bad_args", "bad_args", null)
                    } else {
                        if (onDirectMute == null) play(pcm)
                        result.success(null)
                    }
                }
                "audioOutputs" -> {
                    val options = runCatching {
                        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        watchOutputs(am)
                        val activeId = am.communicationDevice?.id
                        am.availableCommunicationDevices.mapNotNull { device ->
                            val kind = when (device.type) {
                                AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
                                AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "ear"
                                AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE -> "USB"
                                AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                                AudioDeviceInfo.TYPE_HEARING_AID -> "Bluetooth"
                                AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "wired"
                                else -> return@mapNotNull null
                            }
                            mapOf("id" to device.id, "kind" to kind,
                                "active" to (activeId == device.id))
                        }
                    }
                    result.success(options.getOrNull())
                }
                "audioSelect" -> {
                    result.success(runCatching {
                        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val id = call.argument<Int>("id")
                        val device = am.availableCommunicationDevices.firstOrNull { it.id == id }
                            ?: return@runCatching false
                        if (am.communicationDevice?.id == id) return@runCatching true
                        val ok = am.setCommunicationDevice(device)
                        if (ok) selectedSpeaker = true
                        ok
                    }.getOrDefault(false))
                }
                "audioRoute" -> {
                    val manager = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val route = runCatching { speaker(manager, call.argument<Boolean>("on")) }
                    if (route.isSuccess) result.success(route.getOrNull())
                    else result.error("route", "route", null)
                }
                "audioMute" -> {
                    muted = call.argument<Boolean>("on") ?: false
                    onDirectMute?.invoke(muted)
                    result.success(null)
                }
                "audioFallback" -> {
                    if (onDirectMute == null) {
                        try {
                            fallback()
                        } catch (_: IllegalStateException) {
                            // The old input disappeared. Keep the output and session for a bounded retry.
                            stopCapture()
                            result.error("route", "input unavailable", null)
                            return
                        }
                    }
                    result.success(null)
                }
                "audioStop" -> {
                    if (session == call.argument<String>("session")) stopAll()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: SecurityException) {
            stopAll()
            result.error("mic_denied", "mic_denied", null)
        } catch (e: Exception) {
            stopAll()
            result.error("audio_failed", e.message ?: "audio_failed", null)
        }
    }

    // A headset can appear or disappear without changing communicationDevice.
    // Listen only after the first picker request in this voice session.
    private fun watchOutputs(am: AudioManager) {
        if (outputObserver != null) return
        val token = session ?: return
        val observer = object : AudioDeviceCallback() {
            private fun changed(devices: Array<out AudioDeviceInfo>) {
                if (session == token && outputObserver === this && devices.any { it.isSink }) {
                    methods?.invokeMethod("audioOutputsChanged", token)
                }
            }

            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = changed(addedDevices)
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = changed(removedDevices)
        }
        runCatching {
            // A null handler delivers callbacks on the main looper.
            am.registerAudioDeviceCallback(observer, null)
            outputObserver = observer
        }
    }

    @Suppress("DEPRECATION")
    private fun start(raw: Boolean) {
        stopAll()
        muted = false
        if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            throw SecurityException("mic_denied")
        }
        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        savedMode = am.mode
        am.mode = AudioManager.MODE_IN_COMMUNICATION
        routed = true
        runCatching {
            val device = am.communicationDevice
            if (device == null || device.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE) {
                // A headset may appear before Android updates communicationDevice.
                if (headset(am.availableCommunicationDevices) != null) speaker(am, false)
                else speaker(am, true)
            }
        }
        restartedOutput = false
        startTrack()
        try {
            startCapture(raw)
        } catch (e: RuntimeException) {
            if (raw || e is SecurityException) throw e
            stopCapture()
            startCapture(true)
        }
    }

    @Suppress("DEPRECATION")
    private fun headset(devices: List<AudioDeviceInfo>) = devices.firstOrNull {
        when (it.type) {
            AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_HEARING_AID -> true
            else -> false
        }
    }

    private fun speaker(am: AudioManager, on: Boolean?): Boolean {
        if (on != null) {
            val available = am.availableCommunicationDevices
            val wanted = if (on) {
                available.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
            } else {
                headset(available) ?: available.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
            }
            check(wanted != null)
            if (am.communicationDevice?.id == wanted.id) return on
            check(am.setCommunicationDevice(wanted))
            selectedSpeaker = true
        }
        return am.communicationDevice?.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
    }

    private fun fallback() {
        if (record == null && track == null) return
        stopCapture()
        try {
            startCapture(true)
        } catch (e: RuntimeException) {
            if (e is SecurityException) throw e
            stopCapture()
            startCapture(false)
        }
    }

    private fun startTrack() {
        val min = AudioTrack.getMinBufferSize(RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val t = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build(),
            )
            .setBufferSizeInBytes(maxOf(min, VoicePlayout.BUFFER_FRAMES * 2))
            .apply {
                setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            }
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
        if (t.state != AudioTrack.STATE_INITIALIZED) {
            t.release()
            throw IllegalStateException("audio_failed")
        }
        val threshold = runCatching { t.setStartThresholdInFrames(VoicePlayout().primeFrames) }
            .getOrDefault(t.bufferSizeInFrames)
        playoutLimit = VoicePlayout.limit(threshold)
        queue.clear()
        queuedBytes.set(0)
        writtenFrames = 0L
        track = t
        val th = Thread({ playLoop(t) }, "ripplo-audio-out")
        th.isDaemon = true
        playThread = th
        th.start()
    }

    private fun startCapture(raw: Boolean) {
        if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            throw SecurityException("mic_denied")
        }
        val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val r = AudioRecord.Builder()
            .setAudioSource(if (raw) MediaRecorder.AudioSource.MIC else MediaRecorder.AudioSource.VOICE_COMMUNICATION)
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .build(),
            )
            .setBufferSizeInBytes(maxOf(min, FRAME_BYTES * 4))
            .build()
        if (r.state != AudioRecord.STATE_INITIALIZED) {
            r.release()
            throw IllegalStateException("audio_failed")
        }
        if (!raw) {
            try {
                if (AcousticEchoCanceler.isAvailable()) {
                    aec = AcousticEchoCanceler.create(r.audioSessionId)
                    aec?.setEnabled(true)
                }
            } catch (ignored: RuntimeException) {
                // A vendor effect can fail independently of the other one.
                runCatching { aec?.release() }
                aec = null
            }
            try {
                if (NoiseSuppressor.isAvailable()) {
                    ns = NoiseSuppressor.create(r.audioSessionId)
                    ns?.setEnabled(true)
                }
            } catch (ignored: RuntimeException) {
                runCatching { ns?.release() }
                ns = null
            }
        }
        try {
            r.startRecording()
        } catch (e: RuntimeException) {
            releaseEffects()
            r.release()
            throw e
        }
        if (r.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            releaseEffects()
            r.release()
            throw IllegalStateException("audio_failed")
        }
        record = r
        val th = Thread({ captureLoop(r) }, "ripplo-audio-in")
        th.isDaemon = true
        captureThread = th
        th.start()
    }

    private fun captureLoop(r: AudioRecord) {
        runCatching { Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO) }
        val buf = ByteArray(FRAME_BYTES)
        try {
            while (record === r) {
                var off = 0
                while (off < FRAME_BYTES && record === r) {
                    val n = r.read(buf, off, FRAME_BYTES - off)
                    if (n <= 0) return
                    off += n
                }
                if (off < FRAME_BYTES) return
                val frame = if (muted) ByteArray(FRAME_BYTES) else buf.copyOf()
                Call.post {
                    val s = sink
                    if (s != null && record === r) s.success(if (muted) ByteArray(FRAME_BYTES) else frame)
                }
            }
        } catch (e: IllegalStateException) {
        }
    }

    private fun backlogFrames(t: AudioTrack): Long =
        writtenFrames - (t.playbackHeadPosition.toLong() and 0xFFFFFFFFL)

    private fun playLoop(t: AudioTrack) {
        runCatching { Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO) }
        var started = false
        val playout = VoicePlayout()
        try {
            while (track === t) {
                val c = queue.poll(20, TimeUnit.MILLISECONDS)
                if (c == null) {
                    if (started && backlogFrames(t) <= 0) {
                        t.pause()
                        started = false
                        playout.underrun()
                    }
                    continue
                }
                queuedBytes.addAndGet(-c.size)
                var off = 0
                while (off < c.size && track === t) {
                    val n = t.write(c, off, c.size - off)
                    if (n <= 0) return
                    off += n
                    writtenFrames += n / 2
                }
                if (!started && playout.ready(off / 2)) {
                    t.play()
                    started = true
                }
            }
        } catch (e: IllegalStateException) {
        } catch (e: InterruptedException) {
        } finally {
            // A dead AudioTrack must not leave the UI claiming to play
            // frames indefinitely. A normal stop clears track first.
            Call.post {
                if (track !== t) return@post
                val token = session ?: return@post
                stopTrack()
                if (!restartedOutput) {
                    restartedOutput = true
                    if (runCatching { startTrack() }.isSuccess) return@post
                }
                stopAll()
                methods?.invokeMethod("audioEnded", token)
            }
        }
    }

    private fun play(pcm: ByteArray) {
        val t = track ?: return
        val backlog = maxOf(0L, backlogFrames(t)) + queuedBytes.get() / 2
        if (!VoicePlayout.fits(backlog, pcm.size / 2, playoutLimit)) return
        queuedBytes.addAndGet(pcm.size)
        queue.add(pcm)
    }

    private fun releaseEffects() {
        try {
            aec?.release()
        } catch (ignored: RuntimeException) {
        }
        try {
            ns?.release()
        } catch (ignored: RuntimeException) {
        }
        aec = null
        ns = null
    }

    private fun stopCapture() {
        val r = record
        record = null
        if (r != null) {
            try {
                r.stop()
            } catch (ignored: IllegalStateException) {
            }
        }
        captureThread?.let {
            try {
                it.join(300)
            } catch (ignored: InterruptedException) {
            }
        }
        captureThread = null
        releaseEffects()
        r?.release()
    }

    private fun stopTrack() {
        val t = track
        track = null
        if (t != null) {
            try {
                t.stop()
            } catch (ignored: IllegalStateException) {
            }
        }
        playThread?.let {
            try {
                it.join(300)
            } catch (ignored: InterruptedException) {
            }
        }
        playThread = null
        t?.release()
        queue.clear()
        queuedBytes.set(0)
    }

    @Suppress("DEPRECATION")
    private fun stopAll() {
        val token = session
        session = null
        outputObserver?.let { listener ->
            runCatching { ctx.getSystemService(AudioManager::class.java)?.unregisterAudioDeviceCallback(listener) }
            outputObserver = null
        }
        routeObserver?.let { listener ->
            runCatching { ctx.getSystemService(AudioManager::class.java)?.removeOnCommunicationDeviceChangedListener(listener) }
            routeObserver = null
        }
        onDirectMute = null
        if (token != null) {
            onVoiceStop?.invoke()
            activeChanged(false)
            runCatching { VoiceService.stop(ctx, token) }
        }
        stopCapture()
        stopTrack()
        if (routed) {
            routed = false
            try {
                val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                try {
                    if (selectedSpeaker) am.clearCommunicationDevice()
                } finally {
                    selectedSpeaker = false
                    am.mode = savedMode
                }
            } catch (ignored: RuntimeException) {
            }
        }
    }

    companion object {
        private const val RATE = 48000
        private const val FRAME_BYTES = 960 * 2
    }
}
