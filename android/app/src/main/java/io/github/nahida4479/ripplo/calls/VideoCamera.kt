package io.github.nahida4479.ripplo.calls

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicInteger

// Only encrypted envelopes go to the network. Camera frames remain local until sealed.
internal class VideoCamera(
    messenger: BinaryMessenger,
    private val transmit: (String, ByteArray) -> Boolean,
    private val checkPath: (String, Boolean) -> Unit,
    private val host: () -> Activity?,
) {
    private val reserve = lazy { GroupMedia() }
    private val group = lazy { GroupMedia() }
    private val channel = MethodChannel(messenger, "messenger/callVideo")
    private var permission: MethodChannel.Result? = null
    private var grantPending = false

    private val main = Handler(Looper.getMainLooper())
    private val inFlight = AtomicInteger()
    private var detached = false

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
    init {
        channel.setMethodCallHandler { call, result ->
            val activity = host()
            try {
                when (call.method) {
                    "keepCamera" -> {
                        val label = call.argument<String>("label")
                        val token = call.argument<String>("session")
                        val eligible = label == null || (activity != null && activity.hasWindowFocus()
                            && granted(activity) && group.isInitialized() && label.isNotBlank())
                        result.success(eligible && token != null && VoiceService.camera(token, label))
                    }
                    "reserveStart" -> {
                        if (activity == null || !activity.hasWindowFocus() || !granted(activity)) {
                            result.success(false)
                        } else {
                            reserve.value.start(activity, call.arguments == true, adaptive = true)
                            result.success(true)
                        }
                    }
                    "reserveNext" -> reserve.value.reserveImage(call.arguments as Int, result)
                    "reserveStop" -> {
                        if (reserve.isInitialized()) reserve.value.stop()
                        result.success(null)
                    }
                    "groupCamera" -> {
                        if (activity == null || !granted(activity)) result.success(false)
                        else { group.value.start(activity, call.arguments == true); result.success(true) }
                    }
                    "groupCameraOff" -> { if (group.isInitialized()) group.value.stop(); result.success(null) }
                    "groupCompact" -> group.value.compact(call.arguments as ByteArray, result)
                    "groupImage" -> group.value.next(result)
                    "groupPlay" -> group.value.play(call.argument<Int>("source")!!, call.argument<ByteArray>("pcm")!!, result)
                    "groupSilence" -> { if (group.isInitialized()) group.value.silence(); result.success(null) }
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
                        result.success(bytes != null && bytes.size in 31..60030 &&
                            bytes[0].toInt() == 4 && bytes[1].toInt() == 1 &&
                            !node.isNullOrEmpty() &&
                            transmit(node, bytes))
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

    fun pauseGroup() { if (reserve.isInitialized()) reserve.value.stop(); if (group.isInitialized() && !VoiceService.keepsCamera()) group.value.stop() }

    fun resume() {
        if (grantPending) permissionResult(REQUEST, intArrayOf(PackageManager.PERMISSION_GRANTED))
    }

    fun detach() {
        detached = true
        if (reserve.isInitialized()) reserve.value.close()
        if (group.isInitialized()) group.value.close()
        channel.setMethodCallHandler(null)
        permissionResult(REQUEST, intArrayOf())
    }

    companion object { private const val REQUEST = 7106 }
}
