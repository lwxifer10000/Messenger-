package io.github.nahida4479.ripplo.calls

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.SurfaceTexture
import android.hardware.camera2.*
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.OrientationEventListener
import android.view.Surface
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/** MediaCodec and Camera2 stay local. Only authenticated Dart packets cross Tor. */
internal class OnionVideoCodec(private val textures: TextureRegistry) {
    data class SurfacePose(val applied: Int = 0, val mirrored: Boolean = false)

    companion object {
        // Camera2 produces sensor-space pixels. Display.rotation is opposite
        // to the physical OrientationEventListener angle. A single clockwise
        // correction is sent in the already authenticated packet metadata.
        fun cameraTurns(sensor: Int, displayDegrees: Int, front: Boolean): Int =
            Math.floorMod(sensor + (if (front) displayDegrees else -displayDegrees), 360) / 90

        fun physicalDisplayDegrees(previous: Int?, physical: Int): Int? {
            if (physical !in 0..359) return previous
            val display = (360 - physical) % 360
            val next = ((display + 45) / 90 * 90) % 360
            if (previous != null && abs(Math.floorMod(display - previous + 180, 360) - 180) <= 55) return previous
            return next
        }

        // The GLConsumer matrix maps rendered coordinates to source lookup
        // coordinates. Remove the standard vertical GL flip, then decompose
        // the inverse sampling transform into a rotation and a possible X
        // reflection. Crop scales do not affect this discrete orientation.
        // Flutter already samples with this matrix (including Impeller).
        fun surfacePose(m: FloatArray): SurfacePose? {
            if (m.size != 16 || m.any { !it.isFinite() }) return null
            var x = m[0]; var y = -m[1]
            val u = m[4]; val v = -m[5]
            val determinant = x * v - y * u
            if (abs(determinant) < 0.0001f) return null
            val axisAligned = (abs(x) > abs(y) * 4f && abs(v) > abs(u) * 4f) ||
                (abs(y) > abs(x) * 4f && abs(u) > abs(v) * 4f)
            if (!axisAligned) return null
            val mirrored = determinant < 0f
            if (mirrored) { x = -x; y = -y }
            val inverse = if (abs(x) > abs(y)) { if (x > 0) 0 else 2 }
                else { if (y > 0) 1 else 3 }
            return SurfacePose((4 - inverse) % 4, mirrored)
        }

        fun readPose(entry: TextureRegistry.SurfaceTextureEntry?): SurfacePose? = runCatching {
            val texture = entry?.surfaceTexture() ?: return@runCatching null
            // Do not call updateTexImage: the Flutter renderer owns it.
            if (texture.timestamp <= 0L) return@runCatching null
            val matrix = FloatArray(16)
            texture.getTransformMatrix(matrix)
            surfacePose(matrix)
        }.getOrNull()

        // Do not let Android's compatibility rotate-and-crop pipeline rotate
        // pixels on top of our protocol metadata. Only set an advertised key.
        fun rawCameraRequest(props: CameraCharacteristics, builder: CaptureRequest.Builder) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                props.get(CameraCharacteristics.SCALER_AVAILABLE_ROTATE_AND_CROP_MODES)
                    ?.contains(CaptureRequest.SCALER_ROTATE_AND_CROP_NONE) == true &&
                props.availableCaptureRequestKeys?.contains(CaptureRequest.SCALER_ROTATE_AND_CROP) == true) {
                builder.set(CaptureRequest.SCALER_ROTATE_AND_CROP, CaptureRequest.SCALER_ROTATE_AND_CROP_NONE)
            }
        }

        fun periodicKeyMs(bitrate: Int): Long = if (bitrate <= 85) 4500L else 3000L

        const val MAX_FRAME = 60000
        fun mime(codec: Int): String? = when (codec) {
            1 -> MediaFormat.MIMETYPE_VIDEO_AVC
            2 -> MediaFormat.MIMETYPE_VIDEO_AV1
            4 -> MediaFormat.MIMETYPE_VIDEO_HEVC
            else -> null
        }
        fun shouldUpdateBitrate(current: Int, requested: Int): Boolean =
            requested < current || requested - current >= maxOf(if (current < 85) 3 else 8, current / 10)

        fun visibleSizeMatches(w: Int, h: Int, rawW: Int, rawH: Int,
                               left: Int, top: Int, right: Int, bottom: Int): Boolean =
            validSize(rawW, rawH) && left >= 0 && top >= 0 && right >= left && bottom >= top &&
                right < rawW && bottom < rawH && right - left + 1 == w && bottom - top + 1 == h

        private fun hardware(codec: Int, encoder: Boolean): List<MediaCodecInfo> {
            val type = mime(codec) ?: return emptyList()
            return runCatching {
                MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { info ->
                    info.isEncoder == encoder && info.isHardwareAccelerated &&
                        info.supportedTypes.any { it.equals(type, ignoreCase = true) } &&
                        (!encoder || info.getCapabilitiesForType(type).colorFormats.contains(
                            MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface))
                }
            }.getOrDefault(emptyList())
        }
        fun capabilities(): Int = listOf(1, 2, 4).fold(0) { bits, codec ->
            if (hardware(codec, true).isNotEmpty() && hardware(codec, false).isNotEmpty())
                bits or codec else bits
        }
        fun validSize(w: Int, h: Int) = w in 144..1280 && h in 144..720 &&
            w % 2 == 0 && h % 2 == 0

        /** No fragmentation or unbounded access units; keys carry bounded CSD. */
        fun packet(codec: Int, key: Boolean, turns: Int, w: Int, h: Int,
                   stream: Int, index: Int, config: List<ByteArray>, data: ByteArray): ByteArray? {
            if (mime(codec) == null || !validSize(w, h) || turns !in 0..3 ||
                stream <= 0 || index < 0 || data.isEmpty() || config.size > 3 ||
                (!key && config.isNotEmpty()) || config.any { it.isEmpty() } ||
                config.sumOf { it.size } > 8192 ||
                18L + config.sumOf { it.size + 2 } + data.size > MAX_FRAME) return null
            return ByteArrayOutputStream().also { out ->
                DataOutputStream(out).use { d ->
                    d.writeByte(246); d.writeByte(1); d.writeByte(codec)
                    d.writeByte(if (key) 1 else 0); d.writeByte(turns)
                    d.writeShort(w); d.writeShort(h); d.writeInt(stream); d.writeInt(index)
                    d.writeByte(config.size)
                    for (csd in config) { d.writeShort(csd.size); d.write(csd) }
                    d.write(data)
                }
            }.toByteArray()
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val txWorker = HandlerThread("MessengerOnionEncoder").apply { start() }
    private val rxWorker = HandlerThread("MessengerOnionDecoder").apply { start() }
    private val txHandler = Handler(txWorker.looper)
    private val rxHandler = Handler(rxWorker.looper)
    private val txEpoch = AtomicInteger()
    private val rxEpoch = AtomicInteger()
    private val serial = AtomicInteger(1)
    private val txBusy = AtomicBoolean()
    private val rxBusy = AtomicBoolean()
    private var tx: Tx? = null // worker-owned
    private var rx: Rx? = null // worker-owned
    private var txTexture: TextureRegistry.SurfaceTextureEntry? = null // main-owned
    private var rxTexture: TextureRegistry.SurfaceTextureEntry? = null
    private var rxKey: List<Int>? = null
    @Volatile private var closed = false
    @Volatile private var physicalDisplay: Int? = null
    private var orientationListener: OrientationEventListener? = null // main-owned

    private class Tx(val codec: Int, val stream: Int, val width: Int, val height: Int,
                     val sensor: Int, val front: Boolean, val encoder: MediaCodec, val input: Surface,
                     val preview: Surface, val texture: Long, val bitrate: Int,
                     val power: PowerManager) {
        var device: CameraDevice? = null
        var session: CameraCaptureSession? = null
        var request: CaptureRequest? = null
        var config = emptyList<ByteArray>()
        var frame = 0
        var needKey = true
        var lastKey = 0L
        var currentRate = bitrate
        var pose = SurfacePose()
        fun release() {
            runCatching { session?.close() }; runCatching { device?.close() }
            runCatching { encoder.stop() }; runCatching { encoder.release() }
            input.release(); preview.release()
        }
    }

    private class Rx(val decoder: MediaCodec, val surface: Surface) {
        var pose = SurfacePose()
        var lastPts = 0L
        // Bounded presentation metadata for delayed decoder output.
        val pendingTurns = linkedMapOf<Long, Int>()
        fun release() {
            runCatching { decoder.stop() }; runCatching { decoder.release() }
            surface.release()
        }
    }

    private fun releaseTx() { tx?.release(); tx = null }
    private fun releaseRx() { rx?.release(); rx = null }
    private fun releaseEntry(entry: TextureRegistry.SurfaceTextureEntry?) {
        main.post { entry?.release() }
    }

    fun stopEncoder(result: MethodChannel.Result? = null) {
        txEpoch.incrementAndGet()
        orientationListener?.disable(); orientationListener = null; physicalDisplay = null
        val entry = txTexture; txTexture = null
        txHandler.post {
            releaseTx(); txBusy.set(false); releaseEntry(entry)
            if (result != null) main.post { result.success(null) }
        }
    }
    fun stopDecoder(result: MethodChannel.Result? = null) {
        rxEpoch.incrementAndGet()
        val entry = rxTexture; rxTexture = null; rxKey = null
        rxHandler.post {
            releaseRx(); rxBusy.set(false); releaseEntry(entry)
            if (result != null) main.post { result.success(null) }
        }
    }
    fun close() {
        closed = true; stopEncoder(); stopDecoder()
        txWorker.quitSafely(); rxWorker.quitSafely()
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun start(activity: Activity, front: Boolean, codec: Int, target: Int,
              bitrate: Int, fps: Int, result: MethodChannel.Result) {
        if (closed || target !in 144..720 || bitrate !in 32..800 || fps !in 6..24 ||
            mime(codec) == null) { result.success(null); return }
        stopEncoder()
        val token = txEpoch.incrementAndGet()
        val entry = textures.createSurfaceTexture()
        txTexture = entry
        val rotation = (activity.display?.rotation ?: Surface.ROTATION_0) * 90
        // Track the actual handset orientation while the requested camera is
        // open, even when Android auto-rotate is locked. Stop on teardown.
        orientationListener = runCatching {
            object : OrientationEventListener(activity.applicationContext) {
                override fun onOrientationChanged(orientation: Int) {
                    if (!closed && txEpoch.get() == token) {
                        physicalDisplay = physicalDisplayDegrees(physicalDisplay, orientation)
                    }
                }
            }.also { if (it.canDetectOrientation()) it.enable() }
        }.getOrNull()
        val manager = activity.getSystemService(CameraManager::class.java)
        val power = activity.getSystemService(PowerManager::class.java)
        val answered = AtomicBoolean()
        fun current() = !closed && token == txEpoch.get()
        fun complete(value: Any?) {
            if (answered.compareAndSet(false, true)) main.post {
                result.success(if (current()) value else null)
            }
        }
        fun fail() {
            if (current()) releaseTx()
            complete(null)
        }
        txHandler.post {
            if (!current()) { complete(null); return@post }
            var encoder: MediaCodec? = null
            var input: Surface? = null
            var preview: Surface? = null
            try {
                val facing = if (front) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
                val id = manager.cameraIdList.first {
                    manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == facing
                }
                val props = manager.getCameraCharacteristics(id)
                val map = props[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]!!
                val limit = minOf(target, CameraDemand.heightLimit(power.currentThermalStatus, power.isPowerSaveMode))
                // Same size for the camera preview and codec. No JPEG conversion.
                val previewSizes = map.getOutputSizes(SurfaceTexture::class.java).toSet()
                val sizes = map.getOutputSizes(MediaCodec::class.java).filter {
                    validSize(it.width, it.height) && it.height <= limit && it in previewSizes
                }.sortedByDescending { it.width * it.height }
                val type = mime(codec)!!
                val encoders = hardware(codec, true)
                val choice = sizes.firstNotNullOfOrNull { size ->
                    encoders.firstOrNull {
                        runCatching { it.getCapabilitiesForType(type).videoCapabilities
                            ?.areSizeAndRateSupported(size.width, size.height, fps.toDouble()) == true }.getOrDefault(false)
                    }?.let { size to it }
                } ?: error("No hardware camera size")
                val (size, info) = choice
                val w = size.width; val h = size.height
                val format = MediaFormat.createVideoFormat(type, w, h).apply {
                    setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                    setInteger(MediaFormat.KEY_BIT_RATE, bitrate * 1000)
                    setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                    // Avoid sending a large IDR on nearly every slow Tor frame.
                    // Explicit recovery requests still force an immediate key.
                    setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 3)
                    setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
                    if (codec == 1) setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline)
                    val caps = info.getCapabilitiesForType(type).encoderCapabilities
                    if (caps?.isBitrateModeSupported(MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR) == true)
                        setInteger(MediaFormat.KEY_BITRATE_MODE, MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR)
                }
                val enc = MediaCodec.createByCodecName(info.name)
                encoder = enc
                enc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                val encSurface = enc.createInputSurface()
                input = encSurface
                enc.start()
                entry.surfaceTexture().setDefaultBufferSize(w, h)
                val prevSurface = Surface(entry.surfaceTexture())
                preview = prevSurface
                val sensor = props[CameraCharacteristics.SENSOR_ORIENTATION]!!
                val state = Tx(codec, serial.incrementAndGet(), w, h, sensor, front, enc,
                    encSurface, prevSurface, entry.id(), bitrate, power)
                tx = state
                encoder = null; input = null; preview = null
                manager.openCamera(id, object : CameraDevice.StateCallback() {
                    override fun onOpened(device: CameraDevice) {
                        if (!current() || tx !== state) { device.close(); complete(null); return }
                        state.device = device
                        try {
                            device.createCaptureSession(listOf(prevSurface, encSurface), object : CameraCaptureSession.StateCallback() {
                                override fun onConfigured(session: CameraCaptureSession) {
                                    if (!current() || tx !== state) { session.close(); complete(null); return }
                                    try {
                                        state.session = session
                                        val ranges = props[CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES] ?: emptyArray()
                                        val range = ranges.filter { it.upper <= 30 && it.lower <= fps && it.upper >= fps }
                                            .minByOrNull { it.upper }
                                        fun request(encode: Boolean) = device.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                                            addTarget(prevSurface)
                                            rawCameraRequest(props, this)
                                            if (encode) addTarget(encSurface)
                                            if (range != null) set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, range)
                                        }.build()
                                        state.request = request(true)
                                        session.setRepeatingRequest(request(false), null, txHandler)
                                        complete(mapOf("texture" to entry.id(), "width" to w, "height" to h,
                                            "turns" to cameraTurns(sensor, physicalDisplay ?: rotation, front),
                                            "applied" to 0, "mirrored" to false))
                                    } catch (_: Exception) { fail() }
                                }
                                override fun onConfigureFailed(session: CameraCaptureSession) { session.close(); fail() }
                            }, txHandler)
                        } catch (_: Exception) { fail() }
                    }
                    override fun onDisconnected(device: CameraDevice) { device.close(); fail() }
                    override fun onError(device: CameraDevice, error: Int) { device.close(); fail() }
                }, txHandler)
                txHandler.postDelayed({ if (!answered.get()) fail() }, 3500)
            } catch (_: Exception) {
                runCatching { encoder?.release() }; input?.release(); preview?.release()
                fail()
            }
        }
    }

    private fun csd(format: MediaFormat): List<ByteArray> = (0..2).mapNotNull { i ->
        val b = format.getByteBuffer("csd-$i")?.duplicate() ?: return@mapNotNull null
        if (b.remaining() !in 1..8192) return@mapNotNull null
        ByteArray(b.remaining()).also { b.get(it) }
    }
    private fun sync(state: Tx) {
        state.needKey = true
        runCatching { state.encoder.setParameters(Bundle().apply {
            putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
        }) }
    }
    fun requestSync() { txHandler.post { tx?.let { sync(it) } } }

    // Local preview orientation is independent of send admission. A query
    // only reads the current texture/camera pose; it never triggers capture.
    fun previewPose(displayDegrees: Int, result: MethodChannel.Result) {
        val entry = txTexture
        val token = txEpoch.get()
        txHandler.post {
            val state = tx
            val value = if (state != null && !closed && token == txEpoch.get()) {
                readPose(entry)?.let { state.pose = it }
                mapOf("turns" to cameraTurns(state.sensor, physicalDisplay ?: displayDegrees, state.front),
                    "applied" to state.pose.applied, "mirrored" to state.pose.mirrored)
            } else null
            main.post { result.success(if (token == txEpoch.get()) value else null) }
        }
    }

    fun next(bitrate: Int, forceKey: Boolean, displayDegrees: Int, result: MethodChannel.Result) {
        if (closed || bitrate !in 32..800 || !txBusy.compareAndSet(false, true)) {
            result.success(null); return
        }
        val token = txEpoch.get()
        val entry = txTexture
        txHandler.post {
            val state = tx
            fun current() = !closed && token == txEpoch.get() && state != null && tx === state
            fun finish(value: Any?) {
                txBusy.set(false)
                main.post { result.success(if (current()) value else null) }
            }
            if (!current() || state == null || state.session == null || state.request == null) {
                finish(null); return@post
            }
            // Do not keep HD running after thermal pressure; Dart can restart
            // the encoder at a smaller size or return to bounded JPEG.
            val limit = CameraDemand.heightLimit(state.power.currentThermalStatus, state.power.isPowerSaveMode)
            if (state.height > limit) {
                finish(mapOf("limitedHeight" to limit)); return@post
            }
            try {
                if (shouldUpdateBitrate(state.currentRate, bitrate)) {
                    state.encoder.setParameters(Bundle().apply {
                        putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, bitrate * 1000)
                    })
                    state.currentRate = bitrate
                }
                if (forceKey || state.needKey || SystemClock.elapsedRealtime() - state.lastKey >= periodicKeyMs(state.currentRate)) sync(state)
                val turns = cameraTurns(state.sensor, physicalDisplay ?: displayDegrees, state.front)
                readPose(entry)?.let { state.pose = it }
                // Exactly one new frame is submitted when the network admits it.
                state.session!!.capture(state.request!!, null, txHandler)
                val start = SystemClock.elapsedRealtime()
                fun poll() {
                    if (!current()) { finish(null); return }
                    try {
                        val info = MediaCodec.BufferInfo()
                        for (i in 0..7) {
                            val n = state.encoder.dequeueOutputBuffer(info, 0)
                            if (n == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                                state.config = csd(state.encoder.outputFormat)
                                continue
                            }
                            if (n < 0) break
                            val flags = info.flags
                            if ((flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                                state.encoder.releaseOutputBuffer(n, false)
                                continue
                            }
                            val key = flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0
                            var bytes: ByteArray? = null
                            try {
                                if (info.size in 1..MAX_FRAME) {
                                    val b = state.encoder.getOutputBuffer(n) ?: error("buffer")
                                    b.position(info.offset); b.limit(info.offset + info.size)
                                    bytes = ByteArray(info.size).also { b.get(it) }
                                }
                            } finally { state.encoder.releaseOutputBuffer(n, false) }
                            val index = state.frame++
                            val packet = if (bytes != null && (!state.needKey || key))
                                packet(state.codec, key, turns, state.width, state.height,
                                    state.stream, index, if (key) state.config else emptyList(), bytes)
                                else null
                            if (packet == null) {
                                // Dependent frames cannot survive a dropped AU.
                                // Caller will request a fresh capture and key.
                                val oversize = info.size > MAX_FRAME ||
                                    (bytes != null && (!state.needKey || key))
                                sync(state)
                                finish(mapOf("dropped" to true, "oversize" to oversize))
                                return
                            }
                            if (key) { state.needKey = false; state.lastKey = SystemClock.elapsedRealtime() }
                            finish(mapOf("bytes" to packet, "turns" to turns,
                                "applied" to state.pose.applied, "mirrored" to state.pose.mirrored))
                            return
                        }
                        if (SystemClock.elapsedRealtime() - start > 1000) {
                            sync(state); finish(null)
                        } else txHandler.postDelayed({ poll() },
                            if (SystemClock.elapsedRealtime() - start < 80) 5 else 12)
                    } catch (_: Exception) { finish(null) }
                }
                poll()
            } catch (_: Exception) { finish(null) }
        }
    }

    fun decode(codec: Int, w: Int, h: Int, stream: Int, key: Boolean, turns: Int,
               config: List<ByteArray>, data: ByteArray, result: MethodChannel.Result) {
        if (closed || mime(codec) == null || !validSize(w, h) || stream <= 0 ||
            data.isEmpty() || data.size > MAX_FRAME || config.size > 3 ||
            config.any { it.isEmpty() } || config.sumOf { it.size } > 8192 ||
            turns !in 0..3 || (!key && config.isNotEmpty()) || !rxBusy.compareAndSet(false, true)) {
            result.error("codec", null, null); return
        }
        val identity = listOf(codec, w, h, stream)
        val fresh = rxKey != identity
        if (fresh && !key) { rxBusy.set(false); result.error("codecSync", null, null); return }
        var previous: TextureRegistry.SurfaceTextureEntry? = null
        if (fresh) {
            rxEpoch.incrementAndGet()
            previous = rxTexture
            rxTexture = textures.createSurfaceTexture()
            rxKey = identity
        }
        val entry = rxTexture!!
        val token = rxEpoch.get()
        rxHandler.post {
            fun current() = !closed && token == rxEpoch.get()
            fun finish(value: Any?, failed: Boolean = false) {
                rxBusy.set(false)
                main.post {
                    if (failed || !current()) {
                        if (current()) stopDecoder()
                        result.error("codec", null, null)
                    } else result.success(value)
                }
            }
            if (!current()) { releaseEntry(previous); finish(null, true); return@post }
            var pendingDecoder: MediaCodec? = null
            var pendingSurface: Surface? = null
            try {
                if (fresh) {
                    releaseRx(); releaseEntry(previous)
                    val type = mime(codec)!!
                    val info = hardware(codec, false).firstOrNull {
                        runCatching { it.getCapabilitiesForType(type).videoCapabilities
                            ?.isSizeSupported(w, h) == true }.getOrDefault(false)
                    } ?: error("No hardware decoder")
                    val decoder = MediaCodec.createByCodecName(info.name)
                    pendingDecoder = decoder
                    val format = MediaFormat.createVideoFormat(type, w, h).apply {
                        setInteger(MediaFormat.KEY_ROTATION, 0)
                        for ((i, bytes) in config.withIndex()) setByteBuffer("csd-$i", ByteBuffer.wrap(bytes))
                        setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, MAX_FRAME)
                        setInteger(MediaFormat.KEY_MAX_WIDTH, w)
                        setInteger(MediaFormat.KEY_MAX_HEIGHT, h)
                    }
                    entry.surfaceTexture().setDefaultBufferSize(w, h)
                    val surface = Surface(entry.surfaceTexture())
                    pendingSurface = surface
                    decoder.configure(format, surface, null, 0)
                    decoder.start()
                    rx = Rx(decoder, surface); pendingDecoder = null; pendingSurface = null
                }
                val state = rx ?: error("Decoder closed")
                val decoder = state.decoder
                val index = decoder.dequeueInputBuffer(30000)
                check(index >= 0)
                val buffer = decoder.getInputBuffer(index) ?: error("No input")
                buffer.clear(); check(buffer.remaining() >= data.size)
                buffer.put(data)
                val pts = maxOf(state.lastPts + 1, SystemClock.elapsedRealtimeNanos() / 1000)
                state.lastPts = pts
                state.pendingTurns[pts] = turns.coerceIn(0, 3)
                while (state.pendingTurns.size > 32) state.pendingTurns.remove(state.pendingTurns.keys.first())
                decoder.queueInputBuffer(index, 0, data.size, pts, 0)
                val info = MediaCodec.BufferInfo()
                var latest = -1
                var latestTurns = turns.coerceIn(0, 3)
                for (i in 0..7) {
                    val out = decoder.dequeueOutputBuffer(info, if (i == 0) 30000 else 0)
                    if (out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val f = decoder.outputFormat
                        val rawW = f.getInteger(MediaFormat.KEY_WIDTH)
                        val rawH = f.getInteger(MediaFormat.KEY_HEIGHT)
                        fun value(k: String, default: Int) = if (f.containsKey(k)) f.getInteger(k) else default
                        check(visibleSizeMatches(w, h, rawW, rawH, value("crop-left", 0),
                            value("crop-top", 0), value("crop-right", rawW - 1), value("crop-bottom", rawH - 1)))
                        continue
                    }
                    if (out < 0) break
                    if (latest >= 0) decoder.releaseOutputBuffer(latest, false)
                    latest = out
                    latestTurns = state.pendingTurns.remove(info.presentationTimeUs) ?: latestTurns
                }
                if (latest >= 0) decoder.releaseOutputBuffer(latest, true)
                readPose(entry)?.let { state.pose = it }
                finish(mapOf("texture" to entry.id(), "rendered" to (latest >= 0),
                    "turns" to latestTurns, "applied" to state.pose.applied, "mirrored" to state.pose.mirrored))
            } catch (_: Exception) {
                runCatching { pendingDecoder?.release() }; pendingSurface?.release()
                releaseRx(); finish(null, true)
            }
        }
    }
}
