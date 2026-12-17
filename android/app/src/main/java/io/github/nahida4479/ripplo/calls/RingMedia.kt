package io.github.nahida4479.ripplo.calls

import android.content.Context
import android.os.SystemClock
import io.flutter.view.TextureRegistry
import org.signal.ringrtc.CameraControl
import org.webrtc.*

/** Only this camera controller can publish pictures into a direct call. */
internal class RingCamera(
    private val context: Context,
    private val egl: EglBase.Context,
    private val allowed: () -> Boolean,
    private val fail: () -> Unit,
) : CameraControl {
    private var observer: CapturerObserver? = null
    private var capture: CameraVideoCapturer? = null
    private var texture: SurfaceTextureHelper? = null
    var front = true
    private var ticket = 0

    override fun hasCapturer() = true
    override fun initCapturer(observer: CapturerObserver) { this.observer = observer }
    override fun setOrientation(orientation: Int?) {} // WebRTC reads the display rotation.
    override fun flip() { front = !front; capture?.switchCamera(null) }

    @Synchronized override fun setEnabled(enable: Boolean) {
        if (!enable) {
            ticket++
            val old = capture
            capture = null
            runCatching { old?.stopCapture() }
            runCatching { old?.dispose() }
            runCatching { texture?.dispose() }
            texture = null
            return
        }
        if (capture != null || !allowed()) return
        val id = ++ticket
        val enumerator: CameraEnumerator = if (Camera2Enumerator.isSupported(context))
            Camera2Enumerator(context) else Camera1Enumerator(true)
        val name = enumerator.deviceNames.firstOrNull {
            if (front) enumerator.isFrontFacing(it) else enumerator.isBackFacing(it)
        } ?: error("No camera")
        val capturer = enumerator.createCapturer(name, object : CameraVideoCapturer.CameraEventsHandler {
            private fun error() { if (id == ticket && allowed()) fail() }
            override fun onCameraError(message: String) = error()
            override fun onCameraDisconnected() = error()
            override fun onCameraFreezed(message: String) = error()
            override fun onCameraOpening(cameraName: String) {}
            override fun onFirstFrameAvailable() {}
            override fun onCameraClosed() {}
        }) ?: error("No capturer")
        capture = capturer
        val helper = requireNotNull(SurfaceTextureHelper.create("RingCamera", egl))
        texture = helper
        capturer.initialize(helper, context, requireNotNull(observer))
        if (allowed()) capturer.startCapture(1280, 720, 30) else setEnabled(false)
    }
}

/** Render on the GPU. Only texture metadata and frame counts reach Dart. */
internal class RingSink(
    val entry: TextureRegistry.SurfaceTextureEntry,
    name: String,
    private val report: (Long, Int, Int, Int) -> Unit
) : VideoSink {
    private val renderer = EglRenderer(name)
    private var width = 0
    private var height = 0
    private var count = 0
    private var previous = 0L
    @Volatile private var enabled = false

    fun init(egl: EglBase.Context) {
        renderer.init(egl, EglBase.CONFIG_PLAIN, GlRectDrawer())
        renderer.createEglSurface(entry.surfaceTexture())
        enabled = true
    }

    override fun onFrame(frame: VideoFrame) {
        if (!enabled) return
        val w = frame.rotatedWidth
        val h = frame.rotatedHeight
        if (w !in 1..3840 || h !in 1..3840) return
        val changed = width != w || height != h
        if (changed) {
            width = w
            height = h
            entry.surfaceTexture().setDefaultBufferSize(w, h)
        }
        // EglRenderer already applies VideoFrame.rotation. Mirroring is
        // restricted to the optional local preview in Flutter.
        renderer.onFrame(frame)
        val now = SystemClock.elapsedRealtime()
        count++
        if (changed || now - previous >= 450L) {
            report(entry.id(), w, h, count)
            previous = now
            count = 0
        }
    }

    fun close() {
        enabled = false
        runCatching { renderer.release() }
    }
}
