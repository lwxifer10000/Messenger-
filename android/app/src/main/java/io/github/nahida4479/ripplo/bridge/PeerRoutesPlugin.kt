package io.github.nahida4479.ripplo.bridge

import android.util.AtomicFile
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.cert.X509Certificate
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.*
import network.loki.messenger.libsession_util.pro.BackendRequests
import org.bouncycastle.util.encoders.Hex

/** Only public pins and Signal ciphertext cross the Flutter boundary. */
class PeerRoutesPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var root: File
    private lateinit var channel: MethodChannel
    private lateinit var scope: CoroutineScope
    private val handles = ConcurrentHashMap<String, Link>()

    private class Link(val dir: File, val slot: String, val session: String?, val lan: BrambleLan?) {
        @Volatile var closed = false
        val reading = java.util.concurrent.atomic.AtomicBoolean()
        val deferred = ConcurrentHashMap<String,Long>()
        fun close() { closed = true; lan?.close() }

        @Synchronized fun save(route: String, frame: ByteArray): Boolean {
            require(!closed && frame.size in 1..14000 && frame[0] == 1.toByte())
            val f = File(dir, "$route-${NostrTransport.digest(frame)}")
            if (f.exists()) return true
            if (checkNotNull(dir.list()).size >= 256) return false
            RouteIdentity.write(AtomicFile(f),frame)
            return true
        }

        fun mailbox(): SessionMailbox {
            val directory = SessionDirectory.current()
            check(!closed)
            return SessionMailbox(directory, RouteIdentity.session(dir.parentFile!!, slot),
                checkNotNull(session), Hex.decode(BackendRequests.proBackendPubKeyHex()))
        }

        fun poll() {
            val cursor = AtomicFile(File(dir, "cursor"))
            mailbox().read(System.currentTimeMillis(), { node ->
                if (!cursor.baseFile.exists()) null else
                    cursor.readFully().decodeToString().lines().firstOrNull { it.startsWith("$node:") }?.substringAfter(':')
            }) { node, hash, frame ->
                require(hash.matches(Regex("[A-Za-z0-9+/=_-]{1,128}")))
                if (!save("session",frame)) false else {
                    val old = if (cursor.baseFile.exists()) cursor.readFully().decodeToString().lines() else emptyList()
                    val data = old.filterNot { it.startsWith("$node:") }.takeLast(31) + "$node:$hash"
                    RouteIdentity.write(cursor,data.joinToString("\n").toByteArray())
                    true
                }
            }
        }

        @Synchronized fun batch(route: String): List<ByteArray> {
            val now = android.os.SystemClock.elapsedRealtime()
            deferred.entries.removeIf { it.value <= now }
            return checkNotNull(dir.listFiles()).filter {
                it.name.matches(Regex("$route-[a-f0-9]{64}")) && !deferred.containsKey(it.name)
            }.sortedBy { it.lastModified() }.take(8).map { file ->
                AtomicFile(file).readFully().also { check(file.name == "$route-${NostrTransport.digest(it)}") }
            }
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        root = File(binding.applicationContext.noBackupFilesDir, "peers-v1")
        channel = MethodChannel(binding.binaryMessenger, "messenger/peerRoutes")
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        scope.cancel()
        handles.values.forEach { it.close() }
        handles.clear()
    }

    private fun publicId(slot: String, route: String) = when(route) {
        "briar" -> BrambleLan.pin(RouteIdentity.briar(slot).certificate as X509Certificate)
        "session" -> RouteIdentity.sessionId(root,slot)
        else -> throw IllegalArgumentException()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        fun arg(k: String) = call.argument<String>(k).orEmpty()
        val id = arg("handle")
        if (call.method == "close") {
            handles.remove(id)?.close()
            result.success(null)
            return
        }
        scope.launch {
            var pending: Link? = null
            try {
                val route = arg("route")
                require(route == "session" || route == "briar")
                val answer: Any = withContext(Dispatchers.IO) {
                    if (call.method == "public" || call.method == "open") {
                        val slot = arg("slot")
                        require(slot.matches(Regex("[a-f0-9]{64}")))
                        check(root.isDirectory || root.mkdirs())
                        val own = publicId(slot,route)
                        if (call.method == "public") return@withContext own
                        val peer = arg("peer")
                        require(own == arg("own") && peer != own)
                        require(peer.matches(Regex(if (route=="session") "05[a-f0-9]{64}" else "[a-f0-9]{64}")))
                        val dir = File(root,"$slot-$peer")
                        check(dir.isDirectory || dir.mkdirs())
                        val lan = if (route=="briar") BrambleLan(RouteIdentity.briar(slot),peer,arg("ip")) else null
                        pending = Link(dir,slot,peer.takeIf { lan == null },lan)
                        return@withContext UUID.randomUUID().toString()
                    }
                    val h = requireNotNull(handles[id])
                    require(!h.closed && (route=="session") == (h.session != null))
                    when(call.method) {
                        "send" -> {
                            val frame = requireNotNull(call.argument<ByteArray>("frame"))
                            require(frame.size in 1..14000 && frame.first()==1.toByte())
                            if (route=="briar") h.lan!!.send(frame) else h.mailbox().store(frame,System.currentTimeMillis())
                            check(!h.closed)
                            true
                        }
                        "read" -> {
                            val available = h.batch(route)
                            if (route=="briar" || available.isNotEmpty()) return@withContext available
                            check(h.reading.compareAndSet(false,true))
                            try { h.poll() } finally { h.reading.set(false) }
                            h.batch(route)
                        }
                        "consume", "defer" -> {
                            val hash = arg("digest")
                            require(hash.matches(Regex("[a-f0-9]{64}")))
                            val file = File(h.dir,"$route-$hash")
                            if (call.method == "consume") check(file.delete())
                            else h.deferred[file.name] = android.os.SystemClock.elapsedRealtime()+600000
                            true
                        }
                        else -> throw IllegalArgumentException()
                    }
                }
                pending?.let { link ->
                    handles[answer as String] = link
                    pending = null
                    if (link.lan != null) scope.launch(Dispatchers.IO) {
                        while (isActive && !link.closed) {
                            try { link.lan.accept { link.save("briar",it) } }
                            catch (e: Exception) {
                                if (link.closed) break
                                delay(1000)
                            }
                        }
                    }
                }
                result.success(answer)
            } catch (_: LinkageError) {
                result.error("sdkUnavailable",null,null)
            } catch (e: Exception) {
                result.error("routeFailed",e.javaClass.simpleName,null)
            } finally { pending?.close() }
        }
    }
}
