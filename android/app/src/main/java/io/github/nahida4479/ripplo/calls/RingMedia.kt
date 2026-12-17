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
    private val dispatch: (() -> Unit) -> Unit,
    private val fail: () -> Unit,
) : CameraControl {
    private var observer: CapturerObserver? = null
    private var capture: CameraVideoCapturer? = null
    private var texture: SurfaceTextureHelper? = null
    private val enumerator: CameraEnumerator by lazy {
        if (Camera2Enumerator.isSupported(context)) Camera2Enumerator(context)
        else Camera1Enumerator(true)
    }
    private val names = mutableMapOf<Boolean, String>()
    private var requestedFront = true
    private var currentFront = true
    private var switching = false
    @Volatile private var ticket = 0

    override fun hasCapturer() = true
    override fun initCapturer(observer: CapturerObserver) { this.observer = observer }
    override fun setOrientation(orientation: Int?) {} // WebRTC reads the display rotation.
    override fun flip() = select(!requestedFront)

    // Choose only an exact HD camera. Prefer a lens capable of 30 fps on
    // devices exposing multiple rear/front cameras, caching within this call.
    private fun lens(front: Boolean): String? {
        names[front]?.let { return it }
        var best: String? = null
        var fastest = -1
        for (name in enumerator.deviceNames) {
            val fps = runCatching {
                val matches = if (front) enumerator.isFrontFacing(name) else enumerator.isBackFacing(name)
                if (!matches) return@runCatching null
                enumerator.getSupportedFormats(name)?.filter { HdProfile.supports(it.width, it.height) }
                    ?.maxOfOrNull { it.framerate.max }
            }.getOrNull() ?: continue
            if (fps > fastest) {
                best = name
                fastest = fps
                if (fps >= HdProfile.FPS * 1000) break
            }
        }
        if (best != null) names[front] = best
        return best
    }

    @Synchronized fun select(front: Boolean) {
        requestedFront = front
        val active = capture ?: return
        if (switching || front == currentFront || !allowed()) return
        val name = lens(front) ?: return fail()
        val id = ticket
        switching = true
        // Keep the track, EGL helper and session alive across a lens change.
        // If the user taps twice while switching, converge on the latest request.
        active.switchCamera(object : CameraVideoCapturer.CameraSwitchHandler {
            override fun onCameraSwitchDone(isFrontCamera: Boolean) = dispatch {
                if (id == ticket && allowed()) {
                    switching = false
                    currentFront = isFrontCamera
                    if (currentFront != front) fail() else select(requestedFront)
                }
            }
            override fun onCameraSwitchError(message: String) {
                if (id == ticket && allowed()) fail()
            }
        }, name)
    }

    @Synchronized override fun setEnabled(enable: Boolean) {
        if (!enable) {
            ticket++
            switching = false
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
        currentFront = requestedFront
        val name = lens(currentFront) ?: return fail()
        if (!allowed()) return
        val capturer = enumerator.createCapturer(name, object : CameraVideoCapturer.CameraEventsHandler {
            private fun error() { if (id == ticket && allowed()) fail() }
            override fun onCameraError(message: String) = error()
            override fun onCameraDisconnected() = error()
            override fun onCameraFreezed(message: String) = error()
            override fun onCameraOpening(cameraName: String) {}
            override fun onFirstFrameAvailable() {}
            override fun onCameraClosed() {}
        }) ?: return fail()
        capture = capturer
        val helper = requireNotNull(SurfaceTextureHelper.create("RingCamera", egl))
        texture = helper
        capturer.initialize(helper, context, requireNotNull(observer))
        if (allowed()) capturer.startCapture(HdProfile.WIDTH, HdProfile.HEIGHT, HdProfile.FPS)
        else setEnabled(false)
    }
}

/** Fixed HD output surfaces. A change in the remote encoder's bandwidth
 * allocation must not reallocate Flutter's buffer or move the picture. */
internal class RingSink(
    val entry: TextureRegistry.SurfaceTextureEntry,
    private val self: Boolean,
    private val report: (Long, Int, Int, Int) -> Unit
) : VideoSink {
    private val renderer = EglRenderer(if (self) "RingPreview" else "RingRemote")
    private val timing = HdPlayout()
    private var gate: HdSwapGate? = null
    @Volatile private var portrait: Boolean? = null
    @Volatile private var enabled = false
    @Volatile private var paused = false

    fun pause() {
        paused = true
        gate?.reset()
    }

    fun resetTiming() {
        gate?.reset()
        timing.restart()
    }

    fun resume() {
        resetTiming()
        paused = false
    }

    fun init(egl: EglBase.Context) {
        if (self) {
            renderer.init(egl, EglBase.CONFIG_PLAIN, GlRectDrawer())
        } else {
            val thread = EglThread.create(null, egl, EglBase.CONFIG_PLAIN)
            // The fourth argument selects a unique key for scheduleRenderUpdate.
            // While the window is closed there can only be one swap per sink.
            renderer.init(thread, GlRectDrawer(), false, true)
            gate = HdSwapGate(
                thread::onRenderWindowClose, thread::onRenderWindowOpen,
                { task, delay -> thread.handler.postDelayed(task, delay) },
                { task -> thread.handler.removeCallbacks(task) },
            )
        }
        renderer.addRenderListener {
            if (enabled && !paused) {
                gate?.swapped()
                val vertical = portrait == true
                val fps = timing.rendered(SystemClock.elapsedRealtime(), vertical)
                if (fps >= 0) report(entry.id(),
                    if (vertical) HdProfile.HEIGHT else HdProfile.WIDTH,
                    if (vertical) HdProfile.WIDTH else HdProfile.HEIGHT, fps)
            }
        }
        entry.setOnFrameConsumedListener {
            if (enabled && !paused) {
                if (self) timing.consumed(SystemClock.elapsedRealtime()) else gate?.consumed()
            }
        }
        renderer.createEglSurface(entry.surfaceTexture())
        enabled = true
    }

    override fun onFrame(frame: VideoFrame) {
        if (!enabled || paused) return
        val w = frame.rotatedWidth
        val h = frame.rotatedHeight
        if (w <= 0 || h <= 0) return
        val vertical = h > w
        if (self && !timing.submitPreview(SystemClock.elapsedRealtime(), vertical)) return
        if (portrait != vertical) {
            val width = if (vertical) HdProfile.HEIGHT else HdProfile.WIDTH
            val height = if (vertical) HdProfile.WIDTH else HdProfile.HEIGHT
            renderer.setLayoutAspectRatio(width.toFloat() / height)
            entry.surfaceTexture().setDefaultBufferSize(width, height)
            portrait = vertical
        }
        // EglRenderer applies rotation once and replaces pending stale frames.
        renderer.onFrame(frame)
    }

    fun close() {
        enabled = false
        entry.setOnFrameConsumedListener(null)
        gate?.reset()
        runCatching { renderer.release() }
    }
}
