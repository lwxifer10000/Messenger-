package io.github.nahida4479.ripplo.calls

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import io.flutter.view.TextureRegistry
import java.nio.ByteBuffer

/** The local Binder channel carries control data only. Pixels stay in the
 * Surface queue and the encrypted Messenger wire protocol is unchanged. */
internal object DirectIpc {
    fun encode(call: MethodCall): ByteArray {
        val buf = StandardMethodCodec.INSTANCE.encodeMethodCall(call)
        require(buf.position() in 1..65536)
        return ByteArray(buf.position()).also { buf.flip(); buf.get(it) }
    }

    fun decode(bytes: ByteArray): MethodCall {
        require(bytes.size in 1..65536)
        return StandardMethodCodec.INSTANCE.decodeMethodCall(ByteBuffer.wrap(bytes))
    }

    fun message(call: MethodCall, reply: Messenger? = null): Message =
        Message.obtain().apply {
            data.putByteArray("control", encode(call))
            replyTo = reply
        }

    fun read(msg: Message): MethodCall = decode(requireNotNull(msg.data.getByteArray("control")))
}

/** Flutter and the existing audio fallback stay in the application process.
 * Each binding owns its own reply binder. A dead service must never reconnect
 * automatically or take ownership of another call's microphone. */
internal class DirectHost(
    private val context: Context,
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
    private val audio: CallAudio,
    private val visible: () -> Boolean,
) {
    private val main = Handler(Looper.getMainLooper())
    private val bridge = MethodChannel(messenger, "messenger/directRtc")
    private var active: Client? = null
    private var detached = false

    init {
        bridge.setMethodCallHandler(::handle)
        audio.onVoiceStop = { active?.finish(false) }
    }

    fun pauseCamera() {
        val client = active ?: return
        if (!client.cameraWanted) return
        client.cameraWanted = false
        if (client.send("camera", mapOf("on" to false))) client.emit("cameraOff")
    }

    fun detach() {
        detached = true
        active?.finish(false)
        audio.onVoiceStop = null
        bridge.setMethodCallHandler(null)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val token = call.argument<String>("token")
        if (token.isNullOrEmpty() || detached) return result.success(false)
        val current = active
        val ok = try {
            if (call.method == "start") {
                if (current != null || !audio.hasVoice) return result.success(false)
                val client = Client(token, call)
                active = client
                client.bind()
            } else {
                val client = current?.takeIf { it.token == token } ?: return result.success(false)
                when (call.method) {
                    "end" -> { client.finish(false); true }
                    "signal" -> return client.acceptRemote(call, result)
                    "camera" -> {
                        val on = call.argument<Boolean>("on") == true
                        if (on && (!client.connected || !visible() ||
                            context.checkSelfPermission(Manifest.permission.CAMERA) !=
                                PackageManager.PERMISSION_GRANTED)) return result.success(false)
                        client.cameraWanted = on
                        client.forward(call)
                    }
                    else -> return result.notImplemented()
                }
            }
        } catch (_: RuntimeException) {
            active?.takeIf { it.token == token }?.finish(true)
            false
        }
        result.success(ok)
    }

    private inner class Client(val token: String, val start: MethodCall) : ServiceConnection {
        var connected = false
        var cameraWanted = false
        private var bound = false
        private var service: Messenger? = null
        private val entries = mutableListOf<TextureRegistry.SurfaceTextureEntry>()
        private val queued = ArrayDeque<MethodCall>()
        private val timeout = Runnable { if (service == null) finish(true) }
        private val reply = Messenger(Handler(Looper.getMainLooper()) { msg ->
            if (active === this) try {
                receive(DirectIpc.read(msg))
            } catch (_: RuntimeException) {
                finish(true)
            }
            true
        })

        fun bind(): Boolean {
            bound = context.bindService(Intent(context, DirectMediaService::class.java), this,
                Context.BIND_AUTO_CREATE)
            if (bound) main.postDelayed(timeout, 5000) else finish(false)
            return bound
        }

        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            if (active !== this || service != null) return
            main.removeCallbacks(timeout)
            service = Messenger(binder)
            val surfaces = mutableListOf<Surface>()
            try {
                val message = DirectIpc.message(start, reply)
                for (i in 0..1) {
                    val entry = textures.createSurfaceTexture()
                    entries.add(entry)
                    val texture = entry.surfaceTexture()
                    texture.setDefaultBufferSize(HdProfile.HEIGHT, HdProfile.WIDTH)
                    val surface = Surface(texture)
                    surfaces.add(surface)
                    message.data.putParcelable("surface$i", surface)
                    entry.setOnFrameConsumedListener {
                        main.post {
                            if (active === this) send("consumed", mapOf("self" to (i == 0)))
                        }
                    }
                }
                service!!.send(message)
                while (queued.isNotEmpty()) if (!forward(queued.removeFirst())) break
            } catch (_: RemoteException) {
                finish(true)
            } catch (_: RuntimeException) {
                finish(true)
            } finally {
                // Binder duplicated each producer handle into the service.
                surfaces.forEach { it.release() }
            }
        }

        override fun onNullBinding(name: ComponentName) = finish(true)
        override fun onBindingDied(name: ComponentName) = finish(true)
        override fun onServiceDisconnected(name: ComponentName) = finish(true)

        fun send(method: String, fields: Map<String, Any> = emptyMap()) =
            forward(MethodCall(method, fields + ("token" to token)))

        // Each session accepts one remote description. IPC delivery is not
        // proof that PeerConnection has accepted it.
        private var pendingRemote: MethodChannel.Result? = null
        private val remoteTimeout = Runnable { finish(true, "sdp") }

        fun acceptRemote(call: MethodCall, result: MethodChannel.Result) {
            if (pendingRemote != null) return result.success(false)
            pendingRemote = result
            main.postDelayed(remoteTimeout, 2800)
            if (!forward(call)) completeRemote(false)
        }

        private fun completeRemote(ok: Boolean) {
            main.removeCallbacks(remoteTimeout)
            val result = pendingRemote ?: return
            pendingRemote = null
            result.success(ok)
        }

        fun forward(call: MethodCall): Boolean {
            if (active !== this) return false
            val endpoint = service
            if (endpoint == null) {
                if (call.method != "signal" || queued.size >= 12) return false
                queued.addLast(call)
                return true
            }
            return try {
                endpoint.send(DirectIpc.message(call, reply))
                true
            } catch (_: RemoteException) {
                finish(true)
                false
            } catch (_: RuntimeException) {
                finish(true)
                false
            }
        }

        fun emit(method: String, data: Any? = null, result: MethodChannel.Result? = null) {
            if (!detached) bridge.invokeMethod(method, mapOf("token" to token, "data" to data), result)
        }

        private fun receive(call: MethodCall) {
            if (call.argument<String>("token") != token) return
            val data = call.argument<Any>("data")
            when (call.method) {
                "remoteApplied" -> completeRemote(true)
                "failed" -> finish(true, data as? String ?: "engine")
                "connected" -> {
                    if (connected || !audio.hasVoice) return
                    connected = true
                    audio.useDirectAudio { muted -> send("mute", mapOf("muted" to muted)) }
                    if (active === this) emit("connected")
                }
                "signal" -> {
                    val id = (data as Map<*, *>)["id"] as Number
                    emit("signal", data, object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            send("sent", mapOf("id" to id.toLong(), "ok" to (result == true)))
                        }
                        override fun error(code: String, message: String?, details: Any?) = success(false)
                        override fun notImplemented() = success(false)
                    })
                }
                "size", "frame" -> {
                    val fields = data as Map<*, *>
                    val self = fields["self"] == true
                    if (self && !cameraWanted) return
                    val entry = entries[if (self) 0 else 1]
                    if (call.method == "size") {
                        entry.surfaceTexture().setDefaultBufferSize(fields["width"] as Int, fields["height"] as Int)
                    } else {
                        emit("frame", fields + ("texture" to entry.id()))
                    }
                }
                "cameraError" -> { cameraWanted = false; emit("cameraError") }
                "remoteOff", "reconnecting", "mediaStall", "videoStats", "voiceStats", "mediaRoute", "viaTurn", "uploadLimited" -> emit(call.method, data)
            }
        }

        fun finish(notify: Boolean, stage: String = "engine") {
            if (active !== this) return
            active = null
            main.removeCallbacks(timeout)
            queued.clear()
            completeRemote(false)
            runCatching { service?.send(DirectIpc.message(MethodCall("end", mapOf("token" to token)), reply)) }
            service = null
            if (bound) runCatching { context.unbindService(this) }
            bound = false
            for (entry in entries) {
                runCatching { entry.setOnFrameConsumedListener(null) }
                runCatching { entry.release() }
            }
            entries.clear()
            if (connected && !detached) audio.restoreVoice()
            if (notify) emit("failed", stage)
        }
    }
}
