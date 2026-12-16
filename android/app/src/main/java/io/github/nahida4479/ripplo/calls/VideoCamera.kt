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
    // Camera2 can return padded rows and either planar or interleaved chroma.
    fun copy(src: ByteBuffer, row: Int, pixel: Int, step: Int, width: Int, height: Int,
             dst: ByteArray, offset: Int, stride: Int) {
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
internal class VideoCamera(messenger: BinaryMessenger, private val host: () -> Activity?) {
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
                                open(manager, display, call.arguments == true, handler)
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
        val old = reader
        reader = null
        runCatching { session?.close() }
        session = null
        runCatching { device?.close() }
        device = null
        runCatching { old?.close() }
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun open(manager: CameraManager, display: Display, front: Boolean, handler: Handler) {
        val facing = if (front) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
        val id = manager.cameraIdList.first {
            manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == facing
        }
        val info = manager.getCameraCharacteristics(id)
        val sensor = info[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0
        val format = ImageFormat.YUV_420_888
        val size = info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]!!.getOutputSizes(format)
            .filter { it.width <= 1280 && it.height <= 960 }
            .minByOrNull { abs(it.width - 640) + abs(it.height - 480) } ?: error("resolution")
        val source = ImageReader.newInstance(size.width, size.height, format, 3)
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
        var step = 1
        val max = if (level == 2) 640 else 320
        while (image.width / step > max || image.height / step > max * 3 / 4) step *= 2
        val w = image.width / step and -2
        val h = image.height / step and -2
        val data = ByteArray(w * h * 3 / 2)
        val planes = image.planes
        for (i in 0..2) {
            val p = planes[i]
            val stride = if (i == 0) 1 else 2
            VideoPlane.copy(p.buffer, p.rowStride, p.pixelStride, step, w / stride, h / stride,
                data, if (i == 0) 0 else w * h + 2 - i, stride)
        }
        val yuv = YuvImage(data, ImageFormat.NV21, w, h, null)
        val output = ByteArrayOutputStream()
        for (quality in intArrayOf(if (level == 2) 72 else 52, 34)) {
            output.reset()
            output.write(turns)
            if (yuv.compressToJpeg(Rect(0, 0, w, h), quality, output) && output.size() <= 60000)
                return output.toByteArray()
        }
        return byteArrayOf() // Drop oversized frames instead of fragmenting.
    }

    companion object { private const val REQUEST = 7106 }
}
