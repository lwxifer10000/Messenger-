package io.github.nahida4479.ripplo.calls

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.hardware.camera2.*
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import java.util.concurrent.atomic.AtomicInteger
import android.view.Display
import androidx.core.app.ActivityCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import kotlin.math.abs

internal object VideoPlane {
    const val MAX_BYTES = 60000

    // Track the quality actually encoded, including the fallback attempt.
    // Avoid oscillating between a large JPEG and very low quality.
    fun nextQuality(quality: Int, bytes: Int): Int = when {
        bytes > MAX_BYTES -> maxOf(44, quality - 12)
        bytes > 57000 -> maxOf(44, quality - 3)
        bytes < 40000 -> minOf(85, quality + 3)
        bytes < 50000 -> minOf(85, quality + 1)
        else -> quality
    }

    // Aim just below the per-frame network allowance. Use a soft target:
    // keep detail in difficult scenes and let the sender space frames out.
    fun pacedQuality(quality: Int, bytes: Int, target: Int, hd: Boolean): Int {
        val budget = target.coerceIn(4000, MAX_BYTES)
        val adjustment = when {
            bytes > MAX_BYTES -> -12
            bytes > budget * 5 / 4 -> -5
            bytes > budget -> -2
            bytes < budget * 2 / 3 -> 3
            bytes < budget * 9 / 10 -> 1
            else -> 0
        }
        return (quality + adjustment).coerceIn(if (hd) 44 else 38, if (hd) 85 else 80)
    }

    fun retryQuality(quality: Int, bytes: Int): Int =
        (quality * 52000L / maxOf(1, bytes)).toInt().coerceIn(40, 62)


    fun choose(sizes: List<Pair<Int, Int>>, hd: Boolean): Pair<Int, Int>? {
        if (hd && (1280 to 720) in sizes) return 1280 to 720
        return sizes.filter { (w, h) -> w in 2..1280 && h in 2..960 }
            .minByOrNull { (w, h) -> abs(w - 640) + abs(h - 480) }
    }

    fun sample(width: Int, height: Int, level: Int): Int {
        val maxWidth = when (level) { 3 -> 1280; 2 -> 640; else -> 320 }
        val maxHeight = when (level) { 3 -> 720; 2 -> 480; else -> 240 }
        var step = 1
        while (width / step > maxWidth || height / step > maxHeight) step *= 2
        return step
    }

    // Camera2 can return padded rows and either planar or interleaved chroma.
    fun copy(src: ByteBuffer, row: Int, pixel: Int, step: Int, width: Int, height: Int,
             dst: ByteArray, offset: Int, stride: Int, scratch: ByteArray? = null) {
        // Camera2 luma is contiguous within each row. Avoid a JNI read per pixel.
        if (pixel == 1 && stride == 1 && step == 1) {
            val view = src.duplicate()
            for (y in 0 until height) {
                view.position(src.position() + y * row)
                view.get(dst, offset + y * width, width)
            }
            return
        }
        // A bulk read per row also avoids direct-buffer calls on every
        // chroma or downsampled pixel. The final row may have no padding.
        val count = (width - 1) * pixel * step + 1
        val line = scratch?.takeIf { it.size >= count } ?: ByteArray(count)
        val view = src.duplicate()
        var i = offset
        for (y in 0 until height) {
            view.position(src.position() + y * step * row)
            view.get(line, 0, count)
            var p = 0
            for (x in 0 until width) {
                dst[i] = line[p]
                p += pixel * step
                i += stride
            }
        }
    }

    // Camera2 reports sensor orientation relative to the natural display. Both
    // preview and receiver apply this metadata, independent of mirroring.
    fun turns(sensor: Int, display: Int, front: Boolean) =
        (sensor + (if (front) display else -display) * 90 + 360) % 360 / 90
}

// A single lens and coordinate system for the whole camera-on interval.
// Only its capture session changes when the output moves between JPEG and
// MediaCodec. All access (including Camera2 callbacks) uses one handler.
internal class CallLens {
    private var device: CameraDevice? = null
    private var generation = 0L
    private var failure: (() -> Unit)? = null
    private var sensor = 0
    private var front = false

    fun turns(display: Display) = VideoPlane.turns(sensor, display.rotation, front)

    fun close() {
        generation++
        failure = null
        val old = device
        device = null
        runCatching { old?.close() }
    }

    @android.annotation.SuppressLint("MissingPermission")
    fun use(manager: CameraManager, id: String, handler: Handler, failed: () -> Unit,
            ready: (CameraDevice) -> Unit) {
        val current = device
        if (current != null && current.id == id) {
            failure = failed
            ready(current)
            return
        }
        close()
        val info = manager.getCameraCharacteristics(id)
        sensor = info[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0
        front = info[CameraCharacteristics.LENS_FACING] == CameraCharacteristics.LENS_FACING_FRONT
        failure = failed
        val ticket = generation
        manager.openCamera(id, object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                if (ticket != generation) return camera.close()
                device = camera
                ready(camera)
            }
            override fun onDisconnected(camera: CameraDevice) {
                if (ticket != generation) return camera.close()
                val notify = failure
                if (device == null) camera.close()
                close()
                notify?.invoke()
            }
            override fun onError(camera: CameraDevice, error: Int) = onDisconnected(camera)
        }, handler)
    }

    companion object {
        // Do the display rotation once, in the renderer. Camera2 AUTO can
        // change its crop/rotation when switching from PREVIEW to RECORD.
        fun rawSensor(request: CaptureRequest.Builder, info: CameraCharacteristics) {
            if (android.os.Build.VERSION.SDK_INT >= 31) {
                val none = CameraMetadata.SCALER_ROTATE_AND_CROP_NONE
                if (info[CameraCharacteristics.SCALER_AVAILABLE_ROTATE_AND_CROP_MODES]?.contains(none) == true) {
                    request.set(CaptureRequest.SCALER_ROTATE_AND_CROP, none)
                }
            }
        }
    }
}

/** No capture on negotiation. Dart requests at most one frame at a time. */
@Suppress("DEPRECATION")
internal class VideoCamera(
    messenger: BinaryMessenger,
    textures: io.flutter.view.TextureRegistry,
    private val transmit: (String, ByteArray) -> Boolean,
    private val checkPath: (String, Boolean) -> Unit,
    private val host: () -> Activity?,
) {
    private val channel = MethodChannel(messenger, "messenger/callVideo")
    private var thread: HandlerThread? = null
    private var worker: Handler? = null
    private var permission: MethodChannel.Result? = null
    private var grantPending = false

    // These fields are confined to the camera thread.
    private var reader: ImageReader? = null
    private val lens = CallLens()
    private var session: CameraCaptureSession? = null
    private var pending: MethodChannel.Result? = null
    private var level = 1
    private var pixels = ByteArray(0)
    private val scratch = ByteArray(1280)
    private val main = Handler(Looper.getMainLooper())
    private val inFlight = AtomicInteger()
    private val avc = CallAvc(textures, host, lens, { worker }, ::closeSession)
    private var detached = false

    // LAN video goes to Flutter as binary, without JSON/base64 expansion.
    // A single AVC access unit can arrive as eight authenticated fragments.
    // Bound the handoff while preserving order across the main looper.
    fun inbound(packet: ByteArray) {
        if (inFlight.incrementAndGet() > 10) {
            inFlight.decrementAndGet()
            return
        }
        main.post {
            inFlight.decrementAndGet()
            if (!detached) channel.invokeMethod("incomingVideo",
                packet.copyOfRange(io.github.nahida4479.ripplo.mesh.Packet.HEADER, packet.size))
        }
    }
    private var output = ByteArrayOutputStream()
    private var hdQuality = 76
    private var targetBytes = 0
    // Keep distinct estimates across resolution changes and LAN handover.
    private val paced = intArrayOf(52, 80, 76)

    init {
        channel.setMethodCallHandler { call, result ->
            val activity = host()
            try {
                if (call.method.startsWith("avc")) {
                    if ((call.method == "avcStart" || call.method == "avcPrepare") &&
                        (activity == null || !granted(activity))) {
                        result.error("permission", null, null)
                    } else avc.handle(call, result)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "permission" -> when {
                        activity == null || permission != null -> result.success(false)
                        granted(activity) -> result.success(true)
                        else -> {
                            permission = result
                            ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.CAMERA), REQUEST)
                        }
                    }
                    "checkVideoPath" -> {
                        val node = call.argument<String>("node")
                        if (!node.isNullOrEmpty()) checkPath(node, call.argument<Boolean>("discover") == true)
                        result.success(null)
                    }
                    "sendVideo" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val node = call.argument<String>("node")
                        // Only accept the encrypted video envelope. The mesh checks the
                        // active Wi-Fi link again before adding it to the writer queue.
                        result.success(bytes != null && bytes.size in 31..(VideoPlane.MAX_BYTES + 30) &&
                            bytes[0].toInt() == 4 && bytes[1].toInt() == 1 &&
                            !node.isNullOrEmpty() && (activity != null || bytes.size == 31) &&
                            transmit(node, bytes))
                    }
                    "start" -> {
                        if (activity == null || !granted(activity)) {
                            result.error("permission", null, null)
                            return@setMethodCallHandler
                        }
                        val manager = activity.getSystemService(Activity.CAMERA_SERVICE) as CameraManager
                        val display = activity.windowManager.defaultDisplay
                        val handler = worker ?: HandlerThread("MessengerVideo").let {
                            thread = it
                            it.start()
                            Handler(it.looper).also { h -> worker = h }
                        }
                        handler.post {
                            closeSession()
                            try {
                                open(manager, display, call.argument<Boolean>("front") == true,
                                    call.argument<Boolean>("hd") == true, handler)
                                result.success(null)
                            } catch (_: Exception) {
                                close()
                                result.error("camera", null, null)
                            }
                        }
                    }
                    "frame" -> {
                        val h = worker
                        if (h == null || activity == null) result.success(null)
                        else h.post {
                            if (reader == null || pending != null) result.success(null)
                            else {
                                pending = result
                                val options = call.arguments as? Map<*, *>
                                level = (options?.get("level") as? Int ?: call.arguments as? Int ?: 1).coerceIn(1, 3)
                                targetBytes = options?.get("targetBytes") as? Int ?: 0
                            }
                        }
                    }
                    "stop" -> {
                        avc.stop()
                        val handler = worker
                        if (handler == null) result.success(null)
                        else handler.post { close(); result.success(null) }
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                if (permission === result) permission = null
                result.error("camera", null, null)
            }
        }
    }

    private fun granted(a: Activity) =
        ActivityCompat.checkSelfPermission(a, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    fun permissionResult(code: Int, grants: IntArray): Boolean {
        if (code != REQUEST) return false
        val allowed = grants.firstOrNull() == PackageManager.PERMISSION_GRANTED
        // Android may deliver the grant before the host resumes.
        if (allowed && host() == null) {
            grantPending = true
            return true
        }
        grantPending = false
        permission?.success(allowed)
        permission = null
        return true
    }

    fun resume() {
        if (grantPending) permissionResult(REQUEST, intArrayOf(PackageManager.PERMISSION_GRANTED))
    }

    fun stop() { avc.stop(); worker?.post { close() } }

    fun detach() {
        detached = true
        avc.detach()
        channel.setMethodCallHandler(null)
        permissionResult(REQUEST, intArrayOf())
        stop()
        thread?.quitSafely()
    }

    private fun close() {
        closeSession()
        lens.close()
    }

    private fun closeSession() {
        pending?.success(null)
        pending = null
        pixels = ByteArray(0)
        output = ByteArrayOutputStream()
        hdQuality = 76
        paced[0] = 52
        paced[1] = 80
        paced[2] = 76
        targetBytes = 0
        val old = reader
        reader = null
        runCatching { session?.close() }
        session = null
        runCatching { old?.close() }
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun open(manager: CameraManager, display: Display, front: Boolean, hd: Boolean, handler: Handler) {
        val facing = if (front) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
        val id = manager.cameraIdList.first {
            manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == facing
        }
        val info = manager.getCameraCharacteristics(id)
        val format = ImageFormat.YUV_420_888
        val sizes = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]!!.getOutputSizes(format)
        val (width, height) = VideoPlane.choose(sizes.map { it.width to it.height }, hd) ?: error("resolution")
        val source = ImageReader.newInstance(width, height, format, 3)
        reader = source
        source.setOnImageAvailableListener({
            if (source !== reader) return@setOnImageAvailableListener
            try {
                source.acquireLatestImage()?.use { image ->
                    val reply = pending ?: return@use
                    val frame = encode(image, lens.turns(display))
                    pending = null
                    reply.success(frame)
                }
            } catch (_: Exception) {
                close()
            }
        }, handler)
        lens.use(manager, id, handler, ::close) { camera ->
            try {
                val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                    addTarget(source.surface)
                    CallLens.rawSensor(this, info)
                    val rates = info[CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES]
                    rates?.filter { it.upper == 30 && it.lower in 15..30 }?.minByOrNull { it.lower }?.let {
                        set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, it)
                    }
                }.build()
                camera.createCaptureSession(listOf(source.surface), object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(s: CameraCaptureSession) {
                        if (reader !== source) return s.close()
                        session = s
                        try { s.setRepeatingRequest(request, null, handler) }
                        catch (_: Exception) { close() }
                    }
                    override fun onConfigureFailed(s: CameraCaptureSession) {
                        s.close()
                        if (reader === source) close()
                    }
                }, handler)
            } catch (_: Exception) { close() }
        }
    }

    private fun encode(image: Image, turns: Int): ByteArray {
        val planes = image.planes
        var step = VideoPlane.sample(image.width, image.height, level)
        // Keep a single authenticated packet per frame. If even the lower JPEG
        // quality is too large, sample again at half size instead of freezing.
        while (image.width / step >= 2 && image.height / step >= 2) {
            val w = image.width / step and -2
            val h = image.height / step and -2
            val required = w * h * 3 / 2
            if (pixels.size < required) pixels = ByteArray(required)
            for (i in 0..2) {
                val p = planes[i]
                val stride = if (i == 0) 1 else 2
                VideoPlane.copy(p.buffer, p.rowStride, p.pixelStride, step, w / stride, h / stride,
                    pixels, if (i == 0) 0 else w * h + 2 - i, stride, scratch)
            }
            val hd = w > 640 || h > 480
            val yuv = YuvImage(pixels, ImageFormat.NV21, w, h, null)
            val profile = if (hd) 2 else if (level >= 2) 1 else 0
            var q = if (targetBytes > 0) paced[profile] else if (hd) hdQuality else if (level >= 2) 80 else 52
            for (attempt in 0..1) {
                output.reset()
                output.write(turns)
                if (!yuv.compressToJpeg(Rect(0, 0, w, h), q, output)) continue
                val size = output.size()
                if (targetBytes > 0) {
                    paced[profile] = VideoPlane.pacedQuality(q, size, targetBytes, hd)
                } else if (hd) hdQuality = VideoPlane.nextQuality(q, size)
                if (size <= VideoPlane.MAX_BYTES) return output.toByteArray()
                q = if (hd) VideoPlane.retryQuality(q, size) else 34
            }
            step *= 2
        }
        return byteArrayOf()
    }

    companion object { private const val REQUEST = 7106 }
}
