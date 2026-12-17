package io.github.nahida4479.ripplo.calls

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.graphics.SurfaceTexture
import android.hardware.camera2.*
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Display
import android.view.Surface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.ArrayDeque
import java.util.concurrent.atomic.AtomicBoolean

// Only the capture handler accesses the slot. A late worker must never
// install an encoder after stop, camera switch or a cold start.
internal class AvcStandby<K, T : Any>(private val dispose: (T) -> Unit) {
    private var ticket = 0L
    private var key: K? = null
    private var value: T? = null

    fun begin(target: K): Long {
        clear()
        key = target
        return ticket
    }

    fun offer(id: Long, prepared: T): Boolean {
        if (id != ticket || key == null || value != null) {
            dispose(prepared)
            return false
        }
        value = prepared
        return true
    }

    fun take(target: K): T? {
        val selected = if (key == target) value else null
        if (selected != null) value = null
        clear()
        return selected
    }

    fun clear(id: Long = ticket) {
        if (id != ticket) return
        ticket++
        key = null
        value?.let(dispose)
        value = null
    }
}

internal data class AvcProfile(val level: Int, val width: Int, val height: Int, val bitrate: Int) {
    fun bitrateAt(fps: Int) = if (fps == 60) bitrate + minOf(bitrate / 2, 1_500_000) else bitrate

    companion object {
        const val MAX_FRAME = 448000
        val all = listOf(
            AvcProfile(2, 640, 360, 600_000),
            AvcProfile(3, 1280, 720, 1_600_000),
            AvcProfile(4, 1920, 1080, 3_000_000),
            AvcProfile(5, 2560, 1440, 5_000_000),
            AvcProfile(6, 3840, 2160, 8_500_000),
        )
        fun mask(available: (AvcProfile) -> Boolean) =
            all.filter(available).fold(0) { bits, p -> bits or (1 shl p.level) }

        // One byte per cadence. Only the original three AVC profiles are
        // meaningful to a 24 fps peer. Higher rates require explicit support.
        fun capabilities(rates: Boolean, supported: (AvcProfile, Int) -> Boolean): Int {
            val legacy = mask { it.level >= 4 && supported(it, 24) }
            if (!rates) return legacy
            val normal = mask { supported(it, 30) }
            val fast = mask { normal and (1 shl it.level) != 0 && supported(it, 60) }
            return legacy or (normal shl 8) or (fast shl 16)
        }

        // Include both surfaces in the frame period. Allow fractional
        // 29.97/59.94 modes. Zero means the device did not publish a duration.
        fun fits(fps: Int, nanos: Long) = nanos >= 0L && nanos <= 1_010_000_000L / fps

        fun nextTimestamp(index: Long, fps: Int) = index * 1_000_000L / fps
    }
}

// Match the rotation to the picture released by the decoder, even when it
// lags the input by several frames. Missing timestamps must not grow the map.
internal class FrameTurns {
    private val pending = LinkedHashMap<Long, Int>()
    fun queued(pts: Long, turns: Int) {
        require(turns in 0..3)
        if (pending.size >= 32) pending.remove(pending.keys.first())
        pending[pts] = turns
    }

    fun released(pts: Long, fallback: Int) = pending.remove(pts) ?: fallback

    companion object {
        // Android SurfaceTexture includes its vertical GL flip and may
        // include an additional 90/270 degree buffer transform. Flutter
        // consumes that matrix itself. Report only already-swapped axes.
        fun applied(matrix: FloatArray): Int {
            if (kotlin.math.abs(matrix[1]) <= kotlin.math.abs(matrix[0]) ||
                kotlin.math.abs(matrix[4]) <= kotlin.math.abs(matrix[5])) return 0
            return if (matrix[1] > 0) 1 else 3
        }
    }
}

// Keep camera pixels and decoded frames on Android surfaces. Only compressed
// access units cross the Flutter boundary for authenticated call transport.
@Suppress("DEPRECATION")
internal class CallAvc(
    private val textures: TextureRegistry,
    private val host: () -> Activity?,
    private val lens: CallLens,
    private val capture: () -> Handler?,
    private val endJpeg: () -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private var thread: HandlerThread? = null
    private var writer: Writer? = null
    private data class Mode(val front: Boolean, val profile: AvcProfile, val fps: Int, val ceiling: Int)
    private val standby = AvcStandby<Mode, Writer> { it.release() }
    private val preparing = AtomicBoolean()
    private var reader: Reader? = null
    // Texture entries belong to the UI thread, not to an individual codec.
    private var previewOutput: Output? = null
    private var playbackOutput: Output? = null
    private val mime = MediaFormat.MIMETYPE_VIDEO_AVC

    private fun worker(): Handler {
        val t = thread ?: HandlerThread("MessengerAvc").also { it.start(); thread = it }
        return Handler(t.looper)
    }

    private val codecs by lazy {
        if (Build.VERSION.SDK_INT < 29) emptyList() else
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter {
                it.isHardwareAccelerated && !it.isAlias && it.supportedTypes.contains(mime)
            }
    }

    private fun codec(p: AvcProfile, encode: Boolean, fps: Int) = codecs.firstOrNull {
        it.isEncoder == encode && runCatching {
            val cap = it.getCapabilitiesForType(mime)
            val video = cap.videoCapabilities!!
            video.areSizeAndRateSupported(p.width, p.height, fps.toDouble()) &&
                (!encode || video.bitrateRange.contains(p.bitrateAt(fps)) &&
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface in cap.colorFormats)
        }.getOrDefault(false)
    }

    private fun camera(manager: CameraManager, front: Boolean): String {
        val lens = if (front) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
        return manager.cameraIdList.first {
            manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == lens
        }
    }

    private fun exposure(info: CameraCharacteristics, fps: Int) =
        info[CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES]
            ?.filter { if (fps == 24) it.upper in 24..30 else it.upper == fps }
            ?.minByOrNull { it.upper * 100 - it.lower }

    private fun preview(info: CameraCharacteristics, p: AvcProfile, fps: Int): android.util.Size? {
        val map = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP] ?: return null
        return map.getOutputSizes(SurfaceTexture::class.java)?.filter {
            it.width <= minOf(1280, p.width) && it.width * 9 == it.height * 16 &&
                AvcProfile.fits(fps, map.getOutputMinFrameDuration(SurfaceTexture::class.java, it))
        }?.maxByOrNull { it.width }
    }

    private fun profiles(manager: CameraManager, front: Boolean, rates: Boolean): Int {
        val info = manager.getCameraCharacteristics(camera(manager, front))
        val map = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]!!
        val sizes = map.getOutputSizes(MediaCodec::class.java) ?: return 0
        return AvcProfile.capabilities(rates) { p, fps ->
            runCatching {
                (fps == 24 || exposure(info, fps) != null) &&
                    sizes.any { size ->
                        size.width == p.width && size.height == p.height &&
                            AvcProfile.fits(fps, map.getOutputMinFrameDuration(MediaCodec::class.java, size))
                    } && preview(info, p, fps) != null && codec(p, true, fps) != null
            }.getOrDefault(false)
        }
    }

    private fun thermalLimit(activity: Activity?): Int {
        if (Build.VERSION.SDK_INT < 29 || activity == null) return 24
        val power = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        return when {
            power.currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE -> 24
            power.currentThermalStatus >= PowerManager.THERMAL_STATUS_MODERATE || power.isPowerSaveMode -> 30
            else -> 60
        }
    }

    private inner class Output(val entry: TextureRegistry.SurfaceTextureEntry) {
        var surface: Surface? = null
        fun create(w: Int, h: Int): Surface {
            entry.surfaceTexture().setDefaultBufferSize(w, h)
            return surface ?: Surface(entry.surfaceTexture()).also { surface = it }
        }
        fun release() {
            surface?.release()
            surface = null
            // The replacement JPEG may still be decoding in Flutter.
            main.postDelayed({ entry.release() }, 300L)
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val activity = host()
        val encoding = call.method in setOf("avcStart", "avcPrepare", "avcStop", "avcFrame", "avcRate", "avcSync")
        val h = if (encoding) capture() ?: return result.error("camera", null, null) else worker()
        val front = call.argument<Boolean>("front") == true
        val level = call.argument<Int>("level")
        val rates = call.argument<Boolean>("rates") == true
        val fps = call.argument<Int>("fps") ?: 24
        val ceiling = if (call.argument<Boolean>("fast") == true) 60 else fps
        val profile = AvcProfile.all.firstOrNull { it.level == level }
        val display = activity?.windowManager?.defaultDisplay
        val manager = activity?.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
        val output = when (call.method) {
            "avcStart" -> previewOutput ?: Output(textures.createSurfaceTexture()).also { previewOutput = it }
            "avcOpen" -> playbackOutput ?: Output(textures.createSurfaceTexture()).also { playbackOutput = it }
            "avcStop" -> previewOutput.also { previewOutput = null }
            "avcClose" -> playbackOutput.also { playbackOutput = null }
            else -> null
        }
        h.post {
            try {
                when (call.method) {
                    "avcProfiles" -> result.success(if (manager == null) 0 else profiles(manager, front, rates))
                    "avcReceivers" -> result.success(AvcProfile.capabilities(rates) { p, rate ->
                        codec(p, false, rate) != null
                    })
                    "avcLimit" -> result.success(thermalLimit(activity))
                    "avcRate" -> result.success(writer?.changeRate(fps) == true)
                    "avcSync" -> { writer?.requestKey(); result.success(null) }
                    "avcPrepare" -> {
                        val mode = Mode(front, profile!!, fps, ceiling)
                        val memory = activity?.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                        val cap = codec(mode.profile, true, ceiling)?.getCapabilitiesForType(mime)
                        if (memory?.isLowRamDevice != false || thermalLimit(activity) < 60 ||
                            (cap?.maxSupportedInstances ?: 0) < 2 || !preparing.compareAndSet(false, true)) {
                            result.success(false)
                            return@post
                        }
                        val ticket = standby.begin(mode)
                        // Configure only. Never open a second camera or submit
                        // frames to two encoders. Keep both media handlers free.
                        Thread({
                            val candidate = Writer(h)
                            val ready = runCatching { candidate.prepare(display!!, mode) }.isSuccess
                            if (!h.post {
                                preparing.set(false)
                                if (!ready) {
                                    candidate.release()
                                    result.success(false)
                                } else {
                                    val accepted = standby.offer(ticket, candidate)
                                    if (accepted) h.postDelayed({ standby.clear(ticket) }, 800L)
                                    result.success(accepted)
                                }
                            }) {
                                preparing.set(false)
                                candidate.release()
                                result.success(false)
                            }
                        }, "MessengerAvcPrepare").start()
                    }
                    "avcStart" -> {
                        val mode = Mode(front, profile!!, fps, ceiling)
                        endJpeg()
                        writer?.close()
                        val prepared = standby.take(mode)
                        fun start(w: Writer) {
                            writer = w
                            if (w !== prepared) w.prepare(display!!, mode)
                            w.open(manager!!, output!!, mode)
                        }
                        if (prepared == null) start(Writer(h)) else try {
                            start(prepared)
                        } catch (_: Exception) {
                            prepared.close()
                            start(Writer(h))
                        }
                        result.success(output!!.entry.id())
                    }
                    "avcFrame" -> writer?.next(result) ?: result.success(null)
                    "avcStop" -> {
                        standby.clear()
                        writer?.close()
                        output?.release()
                        result.success(null)
                    }
                    "avcOpen" -> {
                        val target = profile!!
                        val out = output!!
                        if (reader?.canReuse(target, ceiling) != true) {
                            reader?.close()
                            val r = Reader(out)
                            reader = r
                            r.open(target, fps, ceiling)
                        }
                        reader?.switching = true
                        result.success(out.entry.id())
                    }
                    "avcDecode" -> result.success(reader?.push(call.argument<ByteArray>("bytes")!!,
                        fps, call.argument<Int>("turns") ?: 0) ?: -1)
                    "avcClose" -> { reader?.close(); output?.release(); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                when (call.method) {
                    "avcStart", "avcFrame" -> writer?.close()
                    "avcOpen", "avcDecode" -> reader?.close()
                }
                result.error("avc", null, null)
            }
        }
    }

    fun stop() {
        val out = previewOutput
        previewOutput = null
        capture()?.post { standby.clear(); writer?.close(); out?.release() }
    }

    fun detach() {
        stop()
        val out = playbackOutput
        playbackOutput = null
        thread?.let {
            Handler(it.looper).post { reader?.close(); out?.release() }
            it.quitSafely()
        }
        thread = null
    }

    private inner class Writer(val handler: Handler) {
        var encoder: MediaCodec? = null
        var input: Surface? = null
        var session: CameraCaptureSession? = null
        var pending: MethodChannel.Result? = null
        var config = ByteArray(0)
        var waitingKey = true
        var lastRequest = 0L

        fun requestKey() {
            val now = android.os.SystemClock.elapsedRealtime()
            if (lastRequest > 0 && now - lastRequest < 300L) return
            lastRequest = now
            runCatching { encoder?.setParameters(Bundle().apply {
                putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
            }) }
        }
        val queue = ArrayDeque<ByteArray>()
        var updateRate: ((Int) -> Unit)? = null

        fun changeRate(fps: Int): Boolean {
            val change = updateRate ?: return false
            return runCatching { change(fps); true }.getOrDefault(false)
        }

        fun close() {
            if (writer !== this) return
            writer = null
            updateRate = null
            pending?.success(null)
            pending = null
            queue.clear()
            runCatching { session?.close() }
            release()
        }

        fun release() {
            runCatching { encoder?.release() }
            encoder = null
            input?.release()
            input = null
        }

        fun next(result: MethodChannel.Result) {
            if (pending != null) return result.success(null)
            if (queue.isEmpty()) pending = result else result.success(queue.removeFirst())
        }

        fun prepare(display: Display, mode: Mode) {
            val (_, p, fps, ceiling) = mode
            val enc = MediaCodec.createByCodecName(codec(p, true, ceiling)!!.name)
            encoder = enc
            val format = MediaFormat.createVideoFormat(mime, p.width, p.height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                setInteger(MediaFormat.KEY_BIT_RATE, p.bitrateAt(fps))
                setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                setInteger(MediaFormat.KEY_OPERATING_RATE, ceiling)
                setFloat("max-fps-to-encoder", ceiling.toFloat())
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                setInteger("max-bframes", 0)
                setInteger(MediaFormat.KEY_PRIORITY, 0)
            }
            enc.setCallback(object : MediaCodec.Callback() {
                override fun onInputBufferAvailable(c: MediaCodec, index: Int) {}
                override fun onError(c: MediaCodec, error: MediaCodec.CodecException) = close()
                override fun onOutputFormatChanged(c: MediaCodec, format: MediaFormat) {}
                override fun onOutputBufferAvailable(c: MediaCodec, index: Int, meta: MediaCodec.BufferInfo) {
                    if (writer !== this@Writer) return
                    try {
                        try {
                            if (meta.size <= 0) return
                            if (meta.size > AvcProfile.MAX_FRAME) { waitingKey = true; requestKey(); return }
                            val data = c.getOutputBuffer(index)!!
                            if (meta.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) {
                                config = ByteArray(meta.size).also { data.get(it) }
                                return
                            }
                            val key = meta.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0
                            if (queue.size >= 4) { queue.clear(); waitingKey = true; if (!key) requestKey() }
                            if (!key && waitingKey) return
                            val prefix = if (key) config.size else 0
                            if (meta.size + prefix > AvcProfile.MAX_FRAME) { waitingKey = true; requestKey(); return }
                            val bytes = ByteArray(2 + prefix + meta.size)
                            bytes[0] = lens.turns(display).toByte()
                            bytes[1] = if (key) 1 else 0
                            if (key) config.copyInto(bytes, 2)
                            data.get(bytes, prefix + 2, meta.size)
                            waitingKey = false
                            val r = pending
                            if (r == null) queue.add(bytes) else {
                                pending = null
                                r.success(bytes)
                            }
                        } finally { c.releaseOutputBuffer(index, false) }
                    } catch (_: Exception) { close() }
                }
            }, handler)
            enc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            input = enc.createInputSurface()
        }

        fun open(manager: CameraManager, output: Output, mode: Mode) {
            val (front, p, fps, ceiling) = mode
            val id = camera(manager, front)
            val info = manager.getCameraCharacteristics(id)
            val preview = preview(info, p, ceiling) ?: error("preview")
            val local = output.create(preview.width, preview.height)
            val enc = encoder!!
            val surface = input!!
            enc.start()
            lens.use(manager, id, handler, ::close) { device ->
                if (writer !== this@Writer) return@use
                try {
                    fun request(rate: Int) = device.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                        addTarget(surface)
                        addTarget(local)
                        CallLens.rawSensor(this, info)
                        val range = exposure(info, rate)
                        require(rate == 24 || range != null)
                        if (range != null) set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, range)
                    }.build()
                    device.createCaptureSession(listOf(surface, local), object : CameraCaptureSession.StateCallback() {
                        override fun onConfigured(s: CameraCaptureSession) {
                            if (writer !== this@Writer) return s.close()
                            session = s
                            try {
                                s.setRepeatingRequest(request(fps), null, handler)
                                // Change cadence on the live capture session. Never discard
                                // predictive frames to simulate a slower camera.
                                if (ceiling == 60) updateRate = { rate ->
                                    require(rate == 30 || rate == 60)
                                    enc.setParameters(Bundle().apply {
                                        putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, p.bitrateAt(rate))
                                        putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
                                    })
                                    s.setRepeatingRequest(request(rate), null, handler)
                                }
                            } catch (_: Exception) { close() }
                        }
                        override fun onConfigureFailed(s: CameraCaptureSession) { s.close(); close() }
                    }, handler)
                } catch (_: Exception) { close() }
            }
        }
    }

    private inner class Reader(val output: Output) {
        var switching = true
        var decoder: MediaCodec? = null
        var startUs = 0L
        var pictures = 0L
        var rate = 24
        private var maxTier = 0
        private var maxRate = 0
        private var codecName = ""
        private val turnsByTime = FrameTurns()
        private val surfaceMatrix = FloatArray(16)

        fun canReuse(p: AvcProfile, ceiling: Int): Boolean =
            decoder != null && p.level <= maxTier && ceiling <= maxRate &&
                codec(p, false, ceiling)?.name == codecName

        fun open(p: AvcProfile, fps: Int, ceiling: Int) {
            rate = fps
            val selected = codec(p, false, ceiling) ?: error("decoder")
            codecName = selected.name
            val caps = selected.getCapabilitiesForType(mime)
            val adaptive = caps.isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_AdaptivePlayback)
            // Bound preallocation to one step above the current resolution.
            // A new stream starts with SPS/PPS and a sync frame.
            val next = AvcProfile.all.firstOrNull { it.level == p.level + 1 &&
                codec(it, false, ceiling)?.name == selected.name }
            fun configure(reuse: Boolean) {
                val dec = MediaCodec.createByCodecName(selected.name)
                decoder = dec
                val format = MediaFormat.createVideoFormat(mime, p.width, p.height).apply {
                    // Orientation is authenticated separately from the AVC bytes.
                    // Do not let a Surface decoder apply another quarter turn.
                    setInteger(MediaFormat.KEY_ROTATION, 0)
                    setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, AvcProfile.MAX_FRAME)
                    setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                    setInteger(MediaFormat.KEY_OPERATING_RATE, ceiling)
                    setInteger(MediaFormat.KEY_PRIORITY, 0)
                    if (reuse) {
                        val max = next ?: p
                        setInteger(MediaFormat.KEY_MAX_WIDTH, max.width)
                        setInteger(MediaFormat.KEY_MAX_HEIGHT, max.height)
                        maxTier = max.level
                        maxRate = ceiling
                    }
                    if (Build.VERSION.SDK_INT >= 30 && caps.isFeatureSupported("low-latency")) {
                        setInteger("low-latency", 1)
                    }
                }
                dec.configure(format, output.create(p.width, p.height), null, 0)
                dec.start()
            }
            try {
                configure(adaptive)
            } catch (e: Exception) {
                if (!adaptive) throw e
                runCatching { decoder?.release() }
                maxTier = 0
                configure(false)
            }
        }

        fun push(bytes: ByteArray, fps: Int, turns: Int): Any {
            require(turns in 0..3)
            require(bytes.size in 1..AvcProfile.MAX_FRAME)
            val dec = decoder!!
            val info = MediaCodec.BufferInfo()
            var rendered = 0
            var shownTurns = turns
            fun drain(deadlineNs: Long = 0L) {
                while (true) {
                    val waitUs = if (deadlineNs == 0L) 0L else
                        ((deadlineNs - System.nanoTime()) / 1000L).coerceAtLeast(0L)
                    val out = dec.dequeueOutputBuffer(info, waitUs)
                    if (out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val format = dec.outputFormat
                        require(format.getInteger(MediaFormat.KEY_WIDTH) in 1..3840 &&
                            format.getInteger(MediaFormat.KEY_HEIGHT) in 1..2176)
                        continue
                    }
                    if (out < 0) return
                    // A decoder may return a previous picture while the new
                    // resolution or phone orientation is already queued.
                    val show = info.flags and (MediaCodec.BUFFER_FLAG_CODEC_CONFIG or MediaCodec.BUFFER_FLAG_END_OF_STREAM) == 0
                    if (show) {
                        shownTurns = turnsByTime.released(info.presentationTimeUs, turns)
                        rendered++
                    }
                    dec.releaseOutputBuffer(out, show)
                    if (show && deadlineNs != 0L) return
                }
            }
            drain()
            val index = dec.dequeueInputBuffer(8000)
            if (index < 0) return -1
            dec.getInputBuffer(index)!!.apply { clear(); put(bytes) }
            if (rate != fps) {
                startUs += AvcProfile.nextTimestamp(pictures, rate)
                rate = fps
                pictures = 0
            }
            val pts = startUs + AvcProfile.nextTimestamp(pictures++, rate)
            turnsByTime.queued(pts, turns)
            dec.queueInputBuffer(index, 0, bytes.size, pts, 0)
            // A new IDR can be ready just after queueInputBuffer. Give it
            // up to 8 ms once, instead of waiting for the next network frame.
            drain(if (switching) System.nanoTime() + 8_000_000L else 0L)
            switching = false
            if (rendered == 0) return 0
            val applied = runCatching {
                output.entry.surfaceTexture().getTransformMatrix(surfaceMatrix)
                FrameTurns.applied(surfaceMatrix)
            }.getOrDefault(0)
            return listOf(rendered, shownTurns, applied)
        }
        fun close() {
            if (reader !== this) return
            reader = null
            runCatching { decoder?.release() }
        }
    }
}
