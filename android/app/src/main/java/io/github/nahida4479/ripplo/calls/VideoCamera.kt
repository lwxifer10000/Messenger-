package io.github.nahida4479.ripplo.calls

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.view.Surface
import androidx.core.app.ActivityCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.atomic.AtomicInteger

// Only encrypted envelopes go to the network. Camera frames remain local until sealed.
internal class VideoCamera(
    messenger: BinaryMessenger,
    private val transmit: (String, ByteArray) -> Boolean,
    private val checkPath: (String, Boolean) -> Unit,
    textures: TextureRegistry,
    private val host: () -> Activity?,
) {
    private val reserve = lazy { GroupMedia() }
    private val codec = lazy { OnionVideoCodec(textures) }
    private val group = lazy { GroupMedia() }
    private val channel = MethodChannel(messenger, "messenger/callVideo")
    private var permission: MethodChannel.Result? = null
    private var grantPending = false

    private val main = Handler(Looper.getMainLooper())
    private val inFlight = AtomicInteger()
    private var detached = false
    private var reserveEpoch = 0
    private var codecEpoch = 0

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
                    "codecCapabilities" -> {
                        Thread {
                            val mask = OnionVideoCodec.capabilities()
                            main.post { result.success(if (detached) 0 else mask) }
                        }.start()
                    }
                    "codecStart" -> {
                        val epoch = ++codecEpoch
                        val front = call.argument<Boolean>("front") == true
                        val choice = call.argument<Int>("codec") ?: 0
                        val height = call.argument<Int>("height") ?: 0
                        val kbps = call.argument<Int>("kbps") ?: 0
                        val fps = call.argument<Int>("fps") ?: 0
                        fun start(remaining: Int) {
                            if (detached || codecEpoch != epoch || activity == null ||
                                host() !== activity || !granted(activity)) {
                                result.success(null); return
                            }
                            if (!activity.hasWindowFocus()) {
                                if (remaining > 0) main.postDelayed({ start(remaining - 1) }, 100)
                                else result.success(null)
                                return
                            }
                            try {
                                reserveEpoch++
                                if (reserve.isInitialized()) reserve.value.stop()
                                codec.value.start(activity, front, choice, height, kbps, fps, result)
                            } catch (_: Exception) { result.success(null) }
                        }
                        start(8)
                    }
                    "codecNext" -> if (codec.isInitialized() && activity != null && granted(activity)) {
                        codec.value.next(call.argument<Int>("kbps") ?: 0,
                            call.argument<Boolean>("key") == true,
                            (activity.display?.rotation ?: Surface.ROTATION_0) * 90, result)
                    } else result.success(null)
                    "codecPose" -> if (!detached && codec.isInitialized() && activity != null && granted(activity)) {
                        codec.value.previewPose((activity.display?.rotation ?: Surface.ROTATION_0) * 90, result)
                    } else result.success(null)
                    "codecSync" -> { if (codec.isInitialized()) codec.value.requestSync(); result.success(null) }
                    "codecStop" -> {
                        codecEpoch++
                        if (codec.isInitialized()) codec.value.stopEncoder(result) else result.success(null)
                    }
                    "codecDecode" -> {
                        // Only the Dart call manager supplies decrypted authenticated frames.
                        if (detached || activity == null) result.error("codec", null, null)
                        else codec.value.decode(call.argument<Int>("codec") ?: 0,
                            call.argument<Int>("width") ?: 0, call.argument<Int>("height") ?: 0,
                            call.argument<Int>("stream") ?: 0, call.argument<Boolean>("key") == true,
                            call.argument<Int>("turns") ?: 0,
                            call.argument<List<ByteArray>>("config") ?: emptyList(),
                            call.argument<ByteArray>("bytes") ?: byteArrayOf(), result)
                    }
                    "codecDecodeStop" -> if (codec.isInitialized()) codec.value.stopDecoder(result) else result.success(null)
                    "reserveStart" -> {
                        val args = call.arguments
                        val front = (args as? Map<*, *>)?.get("front") == true || args == true
                        val smaller = (args as? Map<*, *>)?.get("smaller") == true
                        val epoch = ++reserveEpoch
                        codecEpoch++
                        // A permission sheet/lock-screen transition can briefly
                        // steal focus. Wait only for this same foreground host.
                        fun start(remaining: Int) {
                            if (detached || reserveEpoch != epoch || activity == null ||
                                host() !== activity || !granted(activity) ||
                                (smaller && (!reserve.isInitialized() || !reserve.value.retryable()))) {
                                result.success(false)
                                return
                            }
                            if (!activity.hasWindowFocus()) {
                                if (remaining > 0) main.postDelayed({ start(remaining - 1) }, 100)
                                else result.success(false)
                                return
                            }
                            try {
                                reserve.value.start(activity, front, adaptive = true, smaller = smaller)
                                result.success(true)
                            } catch (_: Exception) { result.error("camera", "start", null) }
                        }
                        start(12)
                    }
                    "reserveNext" -> if (reserve.isInitialized()) {
                        val args = call.arguments
                        val height = if (args is Map<*, *>) args["height"] as Int else args as Int
                        val maxBytes = if (args is Map<*, *>) args["maxBytes"] as Int else 60000
                        reserve.value.reserveImage(height, result, maxBytes)
                    } else result.error("cameraCancelled", null, null)
                    "reserveStop" -> {
                        reserveEpoch++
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

    fun pauseGroup() { reserveEpoch++; codecEpoch++; if (codec.isInitialized()) { codec.value.stopEncoder(); codec.value.stopDecoder() }; if (reserve.isInitialized()) reserve.value.stop(); if (group.isInitialized() && !VoiceService.keepsCamera()) group.value.stop() }

    fun resume() {
        if (grantPending) permissionResult(REQUEST, intArrayOf(PackageManager.PERMISSION_GRANTED))
    }

    fun detach() {
        detached = true
        codecEpoch++
        reserveEpoch++
        if (reserve.isInitialized()) reserve.value.close()
        if (group.isInitialized()) group.value.close()
        if (codec.isInitialized()) codec.value.close()
        channel.setMethodCallHandler(null)
        permissionResult(REQUEST, intArrayOf())
    }

    companion object { private const val REQUEST = 7106 }
}
