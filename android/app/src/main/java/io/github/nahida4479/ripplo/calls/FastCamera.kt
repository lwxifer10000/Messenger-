package io.github.nahida4479.ripplo.calls

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Matrix
import android.hardware.camera2.*
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Range
import android.view.Surface
import android.view.WindowManager
import livekit.org.webrtc.CapturerObserver
import livekit.org.webrtc.SurfaceTextureHelper
import livekit.org.webrtc.TextureBufferImpl
import livekit.org.webrtc.VideoFrame

/**
 * Only for a normal Camera2 session with a verified HD/60 range. The
 * generic WebRTC range selector can prefer 15–30 over fixed 60 for exposure.
 * Keep using the WebRTC texture and capture observer, with no CPU pixel copy.
 */
internal class FastCamera(
    private val context: Context,
    private val name: String,
    private val front: Boolean,
    private val full: Boolean,
    private val startRange: Range<Int>,
    private val helper: SurfaceTextureHelper,
    private val target: CapturerObserver,
    private val fallback: () -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private var device: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var surface: Surface? = null
    private var listening = false
    private var continuous = false
    @Volatile private var closed = false
    @Volatile private var lastFrame = 0L
    @Volatile private var failed = false

    private val watchdog = object : Runnable {
        override fun run() {
            if (closed || failed) return
            if (SystemClock.elapsedRealtime() - lastFrame >= 3500L) error()
            else main.postDelayed(this, 1000)
        }
    }

    private fun error() {
        if (!failed && !closed) {
            failed = true
            fallback()
        }
    }

    @SuppressLint("MissingPermission")
    fun start() {
        val manager = context.getSystemService(CameraManager::class.java)
        val info = manager.getCameraCharacteristics(name)
        val sensor = requireNotNull(info.get(CameraCharacteristics.SENSOR_ORIENTATION))
        continuous = info.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
            ?.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO) == true
        val display = context.getSystemService(WindowManager::class.java).defaultDisplay
        // Match Camera2Session's sensor correction. The call UI controls
        // mirroring of the local preview separately.
        val transform = Matrix().apply {
            preTranslate(.5f, .5f)
            if (front) preScale(-1f, 1f)
            preRotate(-sensor.toFloat())
            preTranslate(-.5f, -.5f)
        }
        if (full) helper.setTextureSize(HdDefinition.WIDTH, HdDefinition.HEIGHT)
        else helper.setTextureSize(HdProfile.WIDTH, HdProfile.HEIGHT)
        val output = Surface(helper.surfaceTexture)
        surface = output
        val configured = object : CameraCaptureSession.StateCallback() {
            override fun onConfigureFailed(s: CameraCaptureSession) {
                s.close()
                error()
            }
            override fun onConfigured(s: CameraCaptureSession) {
                synchronized(this@FastCamera) {
                    if (closed || failed) { s.close(); return }
                    session = s
                    try {
                        s.setRepeatingRequest(request(s.device, output, startRange), null, main)
                        target.onCapturerStarted(true)
                        listening = true
                        helper.startListening { frame ->
                            if (closed || failed) return@startListening
                            val buffer = frame.buffer as? TextureBufferImpl
                                ?: return@startListening error()
                            lastFrame = SystemClock.elapsedRealtime()
                            try {
                                val angle = HdProfile.orientation(sensor, display.rotation, front)
                                val texture = buffer.applyTransformMatrix(transform, buffer.width, buffer.height)
                                val adjusted = VideoFrame(texture, angle, frame.timestampNs)
                                try { target.onFrameCaptured(adjusted) } finally { adjusted.release() }
                            } catch (_: RuntimeException) { error() }
                        }
                    } catch (_: Exception) { error() }
                }
            }
        }
        lastFrame = SystemClock.elapsedRealtime()
        main.postDelayed(watchdog, 3700)
        manager.openCamera(name, object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                synchronized(this@FastCamera) {
                    if (closed || failed) { camera.close(); return }
                    device = camera
                    try {
                        val config = SessionConfiguration(SessionConfiguration.SESSION_REGULAR,
                            listOf(OutputConfiguration(output)), context.mainExecutor, configured)
                        config.sessionParameters = request(camera, output, startRange)
                        camera.createCaptureSession(config)
                    } catch (_: Exception) { error() }
                }
            }
            override fun onDisconnected(camera: CameraDevice) { camera.close(); error() }
            override fun onError(camera: CameraDevice, code: Int) { camera.close(); error() }
        }, main)
    }

    // A vendor can reject a range change on a running session. In that case
    // the sender's output limit still applies. Never recreate the device or
    // renegotiate the media tracks just to save power.
    @Synchronized fun adjust(range: Range<Int>): Boolean {
        if (closed || failed || !listening) return false
        val current = session ?: return false
        val output = surface ?: return false
        return try {
            current.setRepeatingRequest(request(current.device, output, range), null, main)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun request(device: CameraDevice, output: Surface, range: Range<Int>) =
        device.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
            addTarget(output)
            set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
            set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, range)
            if (continuous) set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
        }.build()

    @Synchronized fun close() {
        if (closed) return
        closed = true
        main.removeCallbacks(watchdog)
        runCatching { session?.close() }
        runCatching { device?.close() }
        if (listening) {
            runCatching { helper.stopListening() }
            runCatching { target.onCapturerStopped() }
        }
        surface?.release()
    }
}
