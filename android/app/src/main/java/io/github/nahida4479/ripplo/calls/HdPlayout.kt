package io.github.nahida4479.ripplo.calls

internal object HdProfile {
    const val WIDTH = 1280
    const val HEIGHT = 720
    const val FPS = 30

    fun supports(width: Int, height: Int) = width == WIDTH && height == HEIGHT
}

/**
 * For the remote surface, leave the last drawn picture in EGL's back buffer
 * until Flutter samples the front buffer. The keyed swap in RingRTC replaces
 * earlier pending swaps. We never keep a decoder buffer or copy pixels here.
 * The callbacks below only enqueue work on the EGL handler.
 */
internal class HdSwapGate(
    private val hold: () -> Unit,
    private val release: () -> Unit,
    private val schedule: (Runnable, Long) -> Unit,
    private val cancel: (Runnable) -> Unit,
) {
    companion object {
        const val WAIT_MS = (1000L + HdProfile.FPS - 1) / HdProfile.FPS
    }

    private var ready = false
    private var pending: Runnable? = null

    @Synchronized fun consumed() {
        ready = true
        open()
    }

    @Synchronized fun swapped() {
        // No callback on some Flutter engines, or while the view is hidden.
        // Start pacing only after seeing a real consumption on this surface.
        if (!ready || pending != null) return
        ready = false
        hold()
        val timeout = object : Runnable {
            override fun run() = expire(this)
        }
        pending = timeout
        schedule(timeout, WAIT_MS)
    }

    @Synchronized private fun expire(task: Runnable) {
        if (task === pending) {
            pending = null
            release()
        }
    }

    @Synchronized fun reset() {
        ready = false
        open()
    }

    private fun open() {
        val task = pending ?: return
        pending = null
        cancel(task)
        release()
    }
}

/** Independent per sink. No frame references, copying, or waits on the camera
 * or decoder thread. EGL keeps its own latest-frame slot. */
internal class HdPlayout {
    private var lastConsumed = -1L
    private var submitted = 0
    private var portrait: Boolean? = null

    // Only throttle when this Flutter engine actually signals consumption.
    // A hidden texture or a missed callback must never wedge the next frame.
    @Synchronized fun consumed(now: Long) {
        lastConsumed = now
        submitted = 0
    }

    @Synchronized fun submitPreview(now: Long, vertical: Boolean): Boolean {
        if (portrait != vertical) {
            portrait = vertical
            submitted = 0
        }
        if (lastConsumed < 0 || now - lastConsumed !in 0L..100L) {
            lastConsumed = -1L
            submitted = 0
            return true
        }
        // Leave space for the frame being drawn and the next frame only.
        if (submitted >= 2) return false
        submitted++
        return true
    }

    private var start = -1L
    private var previous = -1L
    private var rendered = 0
    private var lastPortrait: Boolean? = null
    private var fps = 0

    // A quick camera restart can reuse the same texture and orientation.
    // Report its first rendered frame without waiting another sampling window.
    @Synchronized fun restart() {
        previous = -1L
        lastConsumed = -1L
        submitted = 0
    }

    /** Returns -1 between reports. Use the actual elapsed time so Flutter's
     * independent call timer cannot turn a steady 30 fps into 15/45 spikes. */
    @Synchronized fun rendered(now: Long, vertical: Boolean): Int {
        val changed = lastPortrait != vertical
        lastPortrait = vertical
        val restart = previous < 0 || now - previous !in 0L..1500L
        previous = now
        if (restart) {
            start = now
            rendered = 0
            fps = 0
            return fps
        }
        rendered++
        val elapsed = now - start
        if (elapsed < 950) return if (changed) fps else -1
        fps = ((rendered * 1000L + elapsed / 2) / elapsed).toInt()
        start = now
        rendered = 0
        return fps
    }
}
