package io.github.nahida4479.ripplo.calls

import android.annotation.SuppressLint
import android.app.Activity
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

// Keep camera pixels and decoded frames on Android surfaces. Only compressed
// access units cross the Flutter boundary for authenticated call transport.
@Suppress("DEPRECATION")
internal class CallAvc(
    private val textures: TextureRegistry,
    private val host: () -> Activity?,
) {
    private val main = Handler(Looper.getMainLooper())
    private var thread: HandlerThread? = null
    private var writer: Writer? = null
    private var reader: Reader? = null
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
            return Surface(entry.surfaceTexture()).also { surface = it }
        }
        fun release() {
            surface?.release()
            main.post { entry.release() }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val activity = host()
        val h = worker()
        val front = call.argument<Boolean>("front") == true
        val level = call.argument<Int>("level")
        val rates = call.argument<Boolean>("rates") == true
        val fps = call.argument<Int>("fps") ?: 24
        val ceiling = if (call.argument<Boolean>("fast") == true) 60 else fps
        val profile = AvcProfile.all.firstOrNull { it.level == level }
        val display = activity?.windowManager?.defaultDisplay
        val manager = activity?.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
        val output = if (call.method == "avcStart" || call.method == "avcOpen")
            Output(textures.createSurfaceTexture()) else null
        h.post {
            try {
                when (call.method) {
                    "avcProfiles" -> result.success(if (manager == null) 0 else profiles(manager, front, rates))
                    "avcReceivers" -> result.success(AvcProfile.capabilities(rates) { p, rate ->
                        codec(p, false, rate) != null
                    })
                    "avcLimit" -> result.success(thermalLimit(activity))
                    "avcRate" -> result.success(writer?.changeRate(fps) == true)
                    "avcStart" -> {
                        writer?.close()
                        val w = Writer(output!!, h)
                        writer = w
                        w.open(manager!!, display!!, front, profile!!, fps, ceiling)
                        result.success(output.entry.id())
                    }
                    "avcFrame" -> writer?.next(result) ?: result.success(null)
                    "avcStop" -> { writer?.close(); result.success(null) }
                    "avcOpen" -> {
                        reader?.close()
                        val r = Reader(output!!)
                        reader = r
                        r.open(profile!!, fps, ceiling)
                        result.success(output.entry.id())
                    }
                    "avcDecode" -> result.success(reader?.push(call.argument<ByteArray>("bytes")!!, fps) ?: -1)
                    "avcClose" -> { reader?.close(); result.success(null) }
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

    fun stop() { thread?.let { Handler(it.looper).post { writer?.close() } } }
    fun detach() {
        thread?.let {
            Handler(it.looper).post { writer?.close(); reader?.close() }
            it.quitSafely()
        }
        thread = null
    }

    private inner class Writer(val output: Output, val handler: Handler) {
        var encoder: MediaCodec? = null
        var input: Surface? = null
        var cameraDevice: CameraDevice? = null
        var session: CameraCaptureSession? = null
        var pending: MethodChannel.Result? = null
        var config = ByteArray(0)
        var waitingKey = true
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
            runCatching { cameraDevice?.close() }
            runCatching { encoder?.release() }
            input?.release()
            output.release()
        }

        fun next(result: MethodChannel.Result) {
            if (pending != null) return result.success(null)
            if (queue.isEmpty()) pending = result else result.success(queue.removeFirst())
        }

        @SuppressLint("MissingPermission")
        fun open(manager: CameraManager, display: Display, front: Boolean, p: AvcProfile, fps: Int, ceiling: Int) {
            val id = camera(manager, front)
            val info = manager.getCameraCharacteristics(id)
            val angle = info[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0
            val preview = preview(info, p, ceiling) ?: error("preview")
            val local = output.create(preview.width, preview.height)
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
                            if (meta.size > AvcProfile.MAX_FRAME) { waitingKey = true; return }
                            val data = c.getOutputBuffer(index)!!
                            if (meta.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) {
                                config = ByteArray(meta.size).also { data.get(it) }
                                return
                            }
                            val key = meta.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0
                            if (queue.size >= 4) { queue.clear(); waitingKey = true }
                            if (!key && waitingKey) return
                            val prefix = if (key) config.size else 0
                            if (meta.size + prefix > AvcProfile.MAX_FRAME) { waitingKey = true; return }
                            val bytes = ByteArray(2 + prefix + meta.size)
                            bytes[0] = VideoPlane.turns(angle, display.rotation, front).toByte()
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
            val surface = enc.createInputSurface()
            input = surface
            enc.start()
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    if (writer !== this@Writer) return device.close()
                    cameraDevice = device
                    try {
                        fun request(rate: Int) = device.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                            addTarget(surface)
                            addTarget(local)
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
                override fun onDisconnected(c: CameraDevice) { c.close(); close() }
                override fun onError(c: CameraDevice, error: Int) = onDisconnected(c)
            }, handler)
        }
    }

    private inner class Reader(val output: Output) {
        var decoder: MediaCodec? = null
        var startUs = 0L
        var pictures = 0L
        var rate = 24
        fun open(p: AvcProfile, fps: Int, ceiling: Int) {
            rate = fps
            val dec = MediaCodec.createByCodecName(codec(p, false, ceiling)!!.name)
            decoder = dec
            val format = MediaFormat.createVideoFormat(mime, p.width, p.height).apply {
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, AvcProfile.MAX_FRAME)
                setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                setInteger(MediaFormat.KEY_OPERATING_RATE, ceiling)
                setInteger(MediaFormat.KEY_PRIORITY, 0)
                if (Build.VERSION.SDK_INT >= 30 && codec(p, false, ceiling)!!.getCapabilitiesForType(mime)
                        .isFeatureSupported("low-latency")) setInteger("low-latency", 1)
            }
            dec.configure(format, output.create(p.width, p.height), null, 0)
            dec.start()
        }
        fun push(bytes: ByteArray, fps: Int): Int {
            require(bytes.size in 1..AvcProfile.MAX_FRAME)
            val dec = decoder!!
            val info = MediaCodec.BufferInfo()
            var rendered = 0
            fun drain() {
                while (true) {
                    val out = dec.dequeueOutputBuffer(info, 0)
                    if (out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val format = dec.outputFormat
                        require(format.getInteger(MediaFormat.KEY_WIDTH) in 1..3840 &&
                            format.getInteger(MediaFormat.KEY_HEIGHT) in 1..2176)
                        continue
                    }
                    if (out < 0) return
                    dec.releaseOutputBuffer(out, true)
                    rendered++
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
            dec.queueInputBuffer(index, 0, bytes.size, pts, 0)
            drain()
            return rendered
        }
        fun close() {
            if (reader !== this) return
            reader = null
            runCatching { decoder?.release() }
            output.release()
        }
    }
}
