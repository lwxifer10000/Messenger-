package io.github.nahida4479.ripplo.calls

internal object HdProfile {
    const val WIDTH = 1280
    const val HEIGHT = 720
    const val FPS = 30

    fun supports(width: Int, height: Int) = width == WIDTH && height == HEIGHT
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

    @Synchronized fun submit(now: Long, vertical: Boolean): Boolean {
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
