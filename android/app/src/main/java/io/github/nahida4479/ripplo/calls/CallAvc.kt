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
    companion object {
        const val MAX_FRAME = 448000
        val all = listOf(
            AvcProfile(4, 1920, 1080, 3_000_000),
            AvcProfile(5, 2560, 1440, 5_000_000),
            AvcProfile(6, 3840, 2160, 8_500_000),
        )
        fun mask(available: (AvcProfile) -> Boolean) =
            all.filter(available).fold(0) { bits, p -> bits or (1 shl p.level) }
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

    private fun codec(p: AvcProfile, encode: Boolean) = codecs.firstOrNull {
        it.isEncoder == encode && runCatching {
            val cap = it.getCapabilitiesForType(mime)
            val video = cap.videoCapabilities!!
            video.areSizeAndRateSupported(p.width, p.height, 24.0) &&
                (!encode || video.bitrateRange.contains(p.bitrate) &&
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface in cap.colorFormats)
        }.getOrDefault(false)
    }

    private fun camera(manager: CameraManager, front: Boolean): String {
        val lens = if (front) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
        return manager.cameraIdList.first {
            manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == lens
        }
    }

    private fun profiles(manager: CameraManager, front: Boolean): Int {
        val info = manager.getCameraCharacteristics(camera(manager, front))
        val map = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]!!
        val sizes = map.getOutputSizes(MediaCodec::class.java) ?: return 0
        return AvcProfile.mask { p ->
            sizes.any { size ->
                size.width == p.width && size.height == p.height &&
                    map.getOutputMinFrameDuration(MediaCodec::class.java, size) <= 42_000_000L
            } && codec(p, true) != null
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
        val profile = AvcProfile.all.firstOrNull { it.level == level }
        val display = activity?.windowManager?.defaultDisplay
        val manager = activity?.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
        val output = if (call.method == "avcStart" || call.method == "avcOpen")
            Output(textures.createSurfaceTexture()) else null
        h.post {
            try {
                when (call.method) {
                    "avcProfiles" -> result.success(if (manager == null) 0 else profiles(manager, front))
                    "avcReceivers" -> result.success(AvcProfile.mask { codec(it, false) != null })
                    "avcStart" -> {
                        writer?.close()
                        val w = Writer(output!!, h)
                        writer = w
                        w.open(manager!!, display!!, front, profile!!)
                        result.success(output.entry.id())
                    }
                    "avcFrame" -> writer?.next(result) ?: result.success(null)
                    "avcStop" -> { writer?.close(); result.success(null) }
                    "avcOpen" -> {
                        reader?.close()
                        val r = Reader(output!!)
                        reader = r
                        r.open(profile!!)
                        result.success(output.entry.id())
                    }
                    "avcDecode" -> result.success(reader?.push(call.argument<ByteArray>("bytes")!!) ?: -1)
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

        fun close() {
            if (writer !== this) return
            writer = null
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
        fun open(manager: CameraManager, display: Display, front: Boolean, p: AvcProfile) {
            val id = camera(manager, front)
            val info = manager.getCameraCharacteristics(id)
            val angle = info[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0
            val map = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]!!
            val preview = map.getOutputSizes(SurfaceTexture::class.java)
                .filter { it.width <= 1280 && it.width * 9 == it.height * 16 }.maxByOrNull { it.width }!!
            val local = output.create(preview.width, preview.height)
            val enc = MediaCodec.createByCodecName(codec(p, true)!!.name)
            encoder = enc
            val format = MediaFormat.createVideoFormat(mime, p.width, p.height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                setInteger(MediaFormat.KEY_BIT_RATE, p.bitrate)
                setInteger(MediaFormat.KEY_FRAME_RATE, 24)
                setFloat("max-fps-to-encoder", 24f)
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
                        val request = device.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                            addTarget(surface)
                            addTarget(local)
                            info[CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES]
                                ?.filter { it.upper in 24..30 && it.lower >= 15 }
                                ?.minByOrNull { it.upper * 100 - it.lower }?.let {
                                    set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, it)
                                }
                        }.build()
                        device.createCaptureSession(listOf(surface, local), object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(s: CameraCaptureSession) {
                                if (writer !== this@Writer) return s.close()
                                session = s
                                try { s.setRepeatingRequest(request, null, handler) }
                                catch (_: Exception) { close() }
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
        var pts = 0L
        fun open(p: AvcProfile) {
            val dec = MediaCodec.createByCodecName(codec(p, false)!!.name)
            decoder = dec
            val format = MediaFormat.createVideoFormat(mime, p.width, p.height).apply {
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, AvcProfile.MAX_FRAME)
                setInteger(MediaFormat.KEY_PRIORITY, 0)
                if (Build.VERSION.SDK_INT >= 30 && codec(p, false)!!.getCapabilitiesForType(mime)
                        .isFeatureSupported("low-latency")) setInteger("low-latency", 1)
            }
            dec.configure(format, output.create(p.width, p.height), null, 0)
            dec.start()
        }
        fun push(bytes: ByteArray): Int {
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
            dec.queueInputBuffer(index, 0, bytes.size, pts, 0)
            pts += 41667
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
