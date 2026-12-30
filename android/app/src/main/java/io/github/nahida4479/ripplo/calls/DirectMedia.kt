package io.github.nahida4479.ripplo.calls

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.SystemClock
import android.view.Surface
import livekit.org.webrtc.*

/** Only this camera controller can publish pictures into a direct call. */
internal class DirectCamera(
    private val context: Context,
    private val egl: EglBase.Context,
    private val allowed: () -> Boolean,
    private val dispatch: (() -> Unit) -> Unit,
    private val fail: () -> Unit,
) {
    private var observer: CapturerObserver? = null
    private var capture: CameraVideoCapturer? = null
    private var fast: FastCamera? = null
    private var texture: SurfaceTextureHelper? = null
    private val enumerator: CameraEnumerator by lazy {
        if (Camera2Enumerator.isSupported(context)) Camera2Enumerator(context)
        else Camera1Enumerator(true)
    }
    private data class Lens(val name: String, val fps: Int, val fast: android.util.Range<Int>?,
                            val reduced: android.util.Range<Int>?)
    private val names = mutableMapOf<Boolean, Lens>()
    private val pressure = HdCapturePressure()
    @Volatile var captureFps = 0
        private set
    private val conservative = mutableSetOf<Boolean>()
    private var requestedFront = true
    private var currentFront = true
    private var switching = false
    @Volatile private var ticket = 0

    fun initCapturer(observer: CapturerObserver) { this.observer = observer }

    private fun lens(front: Boolean): Lens? {
        names[front]?.let { return it }
        var best: Lens? = null
        for (name in enumerator.deviceNames) {
            val max = runCatching {
                val matches = if (front) enumerator.isFrontFacing(name) else enumerator.isBackFacing(name)
                if (!matches) return@runCatching null
                enumerator.getSupportedFormats(name)?.filter { HdProfile.supports(it.width, it.height) }
                    ?.maxOfOrNull { it.framerate.max }
            }.getOrNull() ?: continue
            val ranges = if (enumerator !is Camera2Enumerator) null else runCatching {
                context.getSystemService(CameraManager::class.java).getCameraCharacteristics(name)
                    .get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
                    ?.map { it.lower to it.upper }
            }.getOrNull()
            val normal = if (enumerator !is Camera2Enumerator) HdProfile.FPS else
                ranges?.maxOfOrNull { HdProfile.normalRate(it.second) } ?: HdProfile.BASE_FPS
            val fps = HdProfile.captureRate(max, normal)
            val chosen = HdProfile.fastRange(fps, ranges.orEmpty())
            if (best == null || fps > best.fps) {
                val lower = chosen?.let { HdProfile.reducedRange(it, ranges.orEmpty()) }
                best = Lens(name, fps,
                    chosen?.let { android.util.Range(it.first, it.second) },
                    lower?.let { android.util.Range(it.first, it.second) })
            }
            if (fps == HdProfile.FPS) break
        }
        if (best != null) names[front] = best
        return best
    }

    private fun rate(lens: Lens, front: Boolean) =
        if (front in conservative) minOf(lens.fps, HdProfile.BASE_FPS) else lens.fps

    // Never use changeCaptureFormat here. Some WebRTC capturers implement
    // it by closing and reopening the camera. Only adjust an existing
    // Camera2 request on this worker, while the user still wants video.
    @Synchronized fun samplePower(now: Long, limited: Boolean) {
        val active = fast ?: return
        if (!allowed() || switching || !pressure.sample(now, limited)) return
        val lens = names[currentFront] ?: return
        val range = (if (pressure.reduced) lens.reduced else lens.fast) ?: return
        val fps = HdProfile.normalRate(range.upper)
        if (captureFps != fps && allowed() && active.adjust(range)) captureFps = fps
    }

    // Some vendor camera HALs advertise 60 Hz but reject it in a call.
    // Retry once at 30 without renegotiating or stopping the voice track.
    private fun recover(id: Int) = dispatch {
        if (id == ticket && allowed()) {
            if (captureFps > HdProfile.BASE_FPS && conservative.add(currentFront)) {
                setEnabled(false)
                if (allowed()) runCatching { setEnabled(true) }.onFailure { fail() }
            } else fail()
        }
    }

    @Synchronized fun select(front: Boolean) {
        requestedFront = front
        val active = capture
        if (active == null && fast == null) return
        if (switching || front == currentFront || !allowed()) return
        val next = lens(front) ?: return fail()
        // switchCamera reuses the previous lens's requested frame rate.
        if (active == null || rate(next, front) != captureFps || (next.fast != null && front !in conservative)) {
            setEnabled(false)
            if (allowed()) setEnabled(true)
            return
        }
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
        }, next.name)
    }

    @Synchronized fun setEnabled(enable: Boolean) {
        if (!enable) {
            ticket++
            switching = false
            pressure.pause()
            captureFps = 0
            fast?.close()
            fast = null
            val old = capture
            capture = null
            runCatching { old?.stopCapture() }
            runCatching { old?.dispose() }
            runCatching { texture?.dispose() }
            texture = null
            return
        }
        if (capture != null || fast != null || !allowed()) return
        val id = ++ticket
        currentFront = requestedFront
        val chosen = lens(currentFront) ?: return fail()
        captureFps = rate(chosen, currentFront)
        if (!allowed()) return
        if (chosen.fast != null && captureFps == HdProfile.FPS) {
            val helper = requireNotNull(SurfaceTextureHelper.create("DirectCamera", egl))
            texture = helper
            try {
                val startRange = if (pressure.reduced) chosen.reduced ?: chosen.fast else chosen.fast
                captureFps = HdProfile.normalRate(startRange.upper)
                val session = FastCamera(context, chosen.name, currentFront, startRange,
                    helper, requireNotNull(observer)) { recover(id) }
                fast = session
                session.start()
            } catch (_: Exception) { recover(id) }
            return
        }
        val capturer = enumerator.createCapturer(chosen.name, object : CameraVideoCapturer.CameraEventsHandler {
            private fun error() { if (id == ticket && allowed()) recover(id) }
            override fun onCameraError(message: String) = error()
            override fun onCameraDisconnected() = error()
            override fun onCameraFreezed(message: String) = error()
            override fun onCameraOpening(cameraName: String) {}
            override fun onFirstFrameAvailable() {}
            override fun onCameraClosed() {}
        }) ?: return fail()
        capture = capturer
        val helper = requireNotNull(SurfaceTextureHelper.create("DirectCamera", egl))
        texture = helper
        capturer.initialize(helper, context, requireNotNull(observer))
        if (allowed()) {
            try { capturer.startCapture(HdProfile.WIDTH, HdProfile.HEIGHT, captureFps) }
            catch (_: RuntimeException) { recover(id) }
        } else setEnabled(false)
    }
}

/** Fixed HD output surfaces. A change in the remote encoder's bandwidth
 * allocation must not reallocate Flutter's buffer or move the picture. */
internal class DirectSink(
    private val surface: Surface,
    private val self: Boolean,
    private val report: (Int, Int, Int?) -> Unit
) : VideoSink {
    private val renderer = EglRenderer(if (self) "DirectPreview" else "DirectRemote")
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
                if (fps >= 0) report(
                    if (vertical) HdProfile.HEIGHT else HdProfile.WIDTH,
                    if (vertical) HdProfile.WIDTH else HdProfile.HEIGHT, fps)
            }
        }
        renderer.createEglSurface(surface)
        enabled = true
    }

    fun consumed() {
        if (enabled && !paused) {
            if (self) timing.consumed(SystemClock.elapsedRealtime()) else gate?.consumed()
        }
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
            report(width, height, null)
            portrait = vertical
        }
        // EglRenderer applies rotation once and replaces pending stale frames.
        renderer.onFrame(frame)
    }

    fun close() {
        enabled = false
        gate?.reset()
        runCatching { renderer.release() }
        surface.release()
    }
}
