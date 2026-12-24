package io.github.nahida4479.ripplo.transport

import android.content.Context
import android.content.pm.PackageManager
import androidx.core.content.ContextCompat
import io.github.nahida4479.ripplo.mesh.MeshEngine
import io.github.nahida4479.ripplo.platform.Diag

// Driven by the existing five-second mesh tick. No extra wakeups.
internal class StartBackoff {
    private var failures = 0
    private var skip = 0
    fun failed(unavailable: Boolean = false) {
        failures = minOf(failures + 1, 7)
        // Permission and radio changes also wake the transport immediately.
        skip = minOf(if (unavailable) 60 else 24, 1 shl (failures - 1)) - 1
    }
    fun reset() { failures = 0; skip = 0 }
    fun due(): Boolean {
        if (skip == 0) return true
        skip--
        return false
    }
}

internal class RadioWake {
    private var seen = false
    fun accept(on: Boolean, permissionGranted: Boolean, allowed: Boolean = true): Boolean {
        if (!allowed) {
            seen = false
            return false
        }
        if (permissionGranted) return on
        val wake = on && !seen
        seen = on
        return wake
    }
}

internal abstract class Transport(val ctx: Context, val engine: MeshEngine) {
    @Volatile
    var running = false

    @Volatile
    private var isUnsupported = false

    private val retry = StartBackoff()
    private var unavailable = false
    private val wake = RadioWake()

    @Synchronized
    fun retryUnavailable(
        medium: String? = null, on: Boolean = true,
        permissionGranted: Boolean = false, allowed: Boolean = true
    ) {
        if (medium != null && medium != name()) return
        if (medium != null && !wake.accept(on, permissionGranted, allowed)) return
        if (!running && unavailable && !isUnsupported) {
            start()
        }
    }
    protected open fun readyToStart(): Boolean = true

    abstract fun name(): String

    @Throws(Exception::class)
    abstract fun startImpl()

    abstract fun stopImpl()

    open fun forceConnect(node: String, option: String): Boolean = false

    open fun tickImpl() {}

    open fun probe() {}

    open fun rescan() {}

    open fun onPeerRequest(kind: Int) {}

    @Synchronized
    fun start() {
        if (running || isUnsupported) return
        var attempted = false
        try {
            unavailable = !readyToStart()
            if (unavailable) {
                retry.failed(unavailable = true)
                return
            }
            attempted = true
            startImpl()
            retry.reset()
            running = true
            log("started")
        } catch (t: Throwable) {
            Diag.w("${name()} start failed: $t")
            if (t is UnsupportedOperationException) isUnsupported = true
            else retry.failed()
            if (!attempted) return
            try {
                stopImpl()
            } catch (ignored: Throwable) {
            }
        }
    }

    @Synchronized
    fun stop() {
        running = false
        try {
            stopImpl()
        } catch (ignored: Throwable) {
        }
    }

    @Synchronized
    fun tick() {
        if (!running) {
            if (!isUnsupported && retry.due()) start()
        } else {
            try {
                tickImpl()
            } catch (ignored: Throwable) {
            }
        }
    }

    fun rescanNow() {
        if (running) {
            try {
                rescan()
            } catch (ignored: Throwable) {
            }
        }
    }

    fun probeNow() {
        if (running) {
            try {
                probe()
            } catch (ignored: Throwable) {
            }
        }
    }

    fun log(m: String) {
        Diag.i("${name()} $m")
    }

    fun unsupported(): Boolean = isUnsupported

    fun has(perm: String): Boolean =
        ContextCompat.checkSelfPermission(ctx, perm) == PackageManager.PERMISSION_GRANTED
}
