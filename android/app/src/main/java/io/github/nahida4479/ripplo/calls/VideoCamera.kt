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
import android.view.Display
import androidx.core.app.ActivityCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import kotlin.math.abs

internal object VideoPlane {
    const val MAX_BYTES = 60000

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
             dst: ByteArray, offset: Int, stride: Int) {
        // Camera2 luma is contiguous within each row. Avoid a JNI read per pixel.
        if (pixel == 1 && stride == 1 && step == 1) {
            val view = src.duplicate()
            for (y in 0 until height) {
                view.position(src.position() + y * row)
                view.get(dst, offset + y * width, width)
            }
            return
        }
        var i = offset
        for (y in 0 until height) {
            var p = src.position() + y * step * row
            for (x in 0 until width) {
                dst[i] = src.get(p)
                p += pixel * step
                i += stride
            }
        }
    }

    fun turns(sensor: Int, display: Int, front: Boolean) =
        (sensor + (if (front) display else -display) * 90 + 360) % 360 / 90
}

/** No capture on negotiation. Dart requests at most one frame at a time. */
@Suppress("DEPRECATION")
internal class VideoCamera(
    messenger: BinaryMessenger,
    private val transmit: (String, ByteArray) -> Boolean,
    private val host: () -> Activity?,
) {
    private val channel = MethodChannel(messenger, "messenger/callVideo")
    private var thread: HandlerThread? = null
    private var worker: Handler? = null
    private var permission: MethodChannel.Result? = null
    private var grantPending = false

    // These fields are confined to the camera thread.
    private var reader: ImageReader? = null
    private var device: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var pending: MethodChannel.Result? = null
    private var level = 1
    private var pixels = ByteArray(0)
    private var output = ByteArrayOutputStream()
    private var hdQuality = 68

    init {
        channel.setMethodCallHandler { call, result ->
            val activity = host()
            try {
                when (call.method) {
                    "permission" -> when {
                        activity == null || permission != null -> result.success(false)
                        granted(activity) -> result.success(true)
                        else -> {
                            permission = result
                            ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.CAMERA), REQUEST)
                        }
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
                            close()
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
                                level = call.arguments as? Int ?: 1
                            }
                        }
                    }
                    "stop" -> {
                        stop()
                        result.success(null)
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

    fun stop() { worker?.post { close() } }

    fun detach() {
        channel.setMethodCallHandler(null)
        permissionResult(REQUEST, intArrayOf())
        stop()
        thread?.quitSafely()
    }

    private fun close() {
        pending?.success(null)
        pending = null
        pixels = ByteArray(0)
        output = ByteArrayOutputStream()
        hdQuality = 68
        val old = reader
        reader = null
        runCatching { session?.close() }
        session = null
        runCatching { device?.close() }
        device = null
        runCatching { old?.close() }
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun open(manager: CameraManager, display: Display, front: Boolean, hd: Boolean, handler: Handler) {
        val facing = if (front) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
        val id = manager.cameraIdList.first {
            manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == facing
        }
        val info = manager.getCameraCharacteristics(id)
        val sensor = info[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0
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
                    val frame = encode(image, VideoPlane.turns(sensor, display.rotation, front))
                    pending = null
                    reply.success(frame)
                }
            } catch (_: Exception) {
                close()
            }
        }, handler)
        manager.openCamera(id, object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                if (reader !== source) return camera.close()
                device = camera
                try {
                    val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                        addTarget(source.surface)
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
            override fun onDisconnected(camera: CameraDevice) {
                camera.close()
                if (reader === source) close()
            }
            override fun onError(camera: CameraDevice, error: Int) = onDisconnected(camera)
        }, handler)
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
                    pixels, if (i == 0) 0 else w * h + 2 - i, stride)
            }
            val hd = w > 640 || h > 480
            val yuv = YuvImage(pixels, ImageFormat.NV21, w, h, null)
            val quality = if (hd) hdQuality else if (level >= 2) 72 else 52
            for (q in intArrayOf(quality, if (hd) 40 else 34)) {
                output.reset()
                output.write(turns)
                if (!yuv.compressToJpeg(Rect(0, 0, w, h), q, output)) continue
                val size = output.size()
                if (hd) {
                    hdQuality = when {
                        size > VideoPlane.MAX_BYTES -> maxOf(44, q - 12)
                        size < 43000 -> minOf(72, hdQuality + 2)
                        else -> hdQuality
                    }
                }
                if (size <= VideoPlane.MAX_BYTES) return output.toByteArray()
            }
            step *= 2
        }
        return byteArrayOf()
    }

    companion object { private const val REQUEST = 7106 }
}
