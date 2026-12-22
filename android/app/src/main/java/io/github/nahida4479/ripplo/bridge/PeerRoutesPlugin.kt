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
internal class PeerRoutesPlugin(private val tor: BrambleTor) : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var root: File
    private lateinit var channel: MethodChannel
    private lateinit var scope: CoroutineScope
    private val prepared = ConcurrentHashMap<String,BrambleOnion>()
    private val chats = ConcurrentHashMap<String,BrambleLive>()
    private val probes = ConcurrentHashMap<String,BramblePending>()
    private val handles = ConcurrentHashMap<String, Link>()

    private class Link(val dir: File, val slot: String, val session: String?, val lan: BrambleLan?, val pin: SessionPinSource?) {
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
            val pool = SessionDirectory.current()
            val directory = pin?.current()?.let(pool::pinned) ?: pool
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
        probes.clear()
        val active = chats.values.toList()
        chats.clear()
        CoroutineScope(Dispatchers.IO).launch { active.forEach { it.close() } }
        val abandoned = handles.values.toList()
        val pending = prepared.values.toList()
        prepared.clear()
        CoroutineScope(Dispatchers.IO).launch {
            abandoned.forEach { it.close() }
            pending.forEach { it.close() }
        }
        handles.clear()
    }

    private fun publicId(slot: String, route: String) = when(route) {
        "briar" -> BrambleLan.pin(RouteIdentity.briar(slot).certificate as X509Certificate) + "." +
            Hex.toHexString(RouteIdentity.handshake(root,slot).generatePublicKey().encoded)
        "session" -> RouteIdentity.sessionId(root,slot)
        else -> throw IllegalArgumentException()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        fun arg(k: String) = call.argument<String>(k).orEmpty()
        val id = arg("handle")
        if (call.method == "close") {
            val old = handles.remove(id)
            if (old != null) {
                old.closed = true
                CoroutineScope(Dispatchers.IO).launch { old.close() }
            }
            result.success(null)
            return
        }
        scope.launch {
            var pending: Link? = null
            var publishing: BrambleOnion? = null
            try {
                val route = arg("route")
                require(route == "session" || route == "briar")
                val answer: Any = withContext(Dispatchers.IO) {
                    if (call.method == "briarForget") {
                        val slot = arg("slot")
                        require(slot.matches(Regex("[a-f0-9]{64}")))
                        synchronized(chats) {
                            chats.values.filter { it.slot == slot }.forEach {
                                it.resume?.cancelled = true
                                it.close()
                            }
                            BrambleResume.forget(root,slot)
                        }
                        return@withContext true
                    }
                    if (call.method == "briarClose") {
                        chats.remove(id)?.close()
                        return@withContext true
                    }
                    if (call.method=="briarEnvelope" || call.method=="briarGroup" || call.method=="briarChunk" || call.method == "briarPoll" || call.method == "briarText" || call.method == "briarOffer") {
                        val live = checkNotNull(chats[id])
                        require(route=="briar" && live.slot == arg("slot"))
                        if (!live.ended) tor.briarSocks()
                        if (call.method == "briarPoll") return@withContext live.poll(arg("saved"),call.argument<Boolean>("rejected")==true)
                        if(call.method=="briarEnvelope")return@withContext live.active().envelope(
                            checkNotNull(call.argument<ByteArray>("data")))
                        if (call.method == "briarOffer") return@withContext live.offer(arg("text"),
                            checkNotNull(call.argument<Number>("stamp")).toLong(),arg("mid"))
                        if(call.method=="briarGroup")return@withContext live.active().sendGroup(
                            arg("room"),arg("kind"),checkNotNull(call.argument<Number>("stamp")).toLong(),arg("text"))
                        if(call.method=="briarChunk")return@withContext live.active().chunk(
                            checkNotNull(call.argument<Number>("stamp")).toLong(),checkNotNull(call.argument<ByteArray>("data")))
                        val ttl = call.argument<Number>("timer")?.toLong() ?: 0L
                        val data = call.argument<ByteArray>("data")
                        if(data!=null || ttl!=0L) return@withContext live.submitRich(arg("text"),
                            checkNotNull(call.argument<Number>("stamp")).toLong(),ttl,arg("type"),data)
                        return@withContext live.submit(arg("text"),checkNotNull(call.argument<Number>("stamp")).toLong())
                    }
                    if (call.method == "briarStart" || call.method == "briarLink" || call.method == "briarCheck") {
                        val slot = arg("slot")
                        require(route=="briar" && call.argument<Boolean>("tor")==true &&
                            slot.matches(Regex("[a-f0-9]{64}")))
                        val port = tor.briarSocks()
                        if (call.method=="briarLink") {
                            check(probes.size < 12 || probes.containsKey(slot))
                            val fresh = BramblePending()
                            probes[slot] = fresh
                            scope.launch(Dispatchers.IO, start = CoroutineStart.UNDISPATCHED) {
                                try { delay(300000) } finally { probes.remove(slot,fresh) }
                            }
                            return@withContext fresh.link
                        }
                        val restoring = call.method=="briarStart" && call.argument<Boolean>("resume")==true
                        val pendingPeer = if (restoring) null else checkNotNull(probes.remove(slot))
                        if (!restoring) require(pendingPeer!!.link == arg("own"))
                        if (call.method == "briarStart") {
                            check(root.isDirectory || root.mkdirs())
                            val resume = BrambleResume.encrypted(root,slot,arg("expected"))
                            if (restoring && !BrambleResume.file(root,slot).baseFile.exists()) {
                                throw MissingPairing()
                            }
                            val live = BrambleLive(slot,RouteIdentity.author(root,slot),resume,
                                call.argument<List<String>>("known").orEmpty(),call.argument<List<Map<String,Any>>>("history").orEmpty())
                            val token = UUID.randomUUID().toString()
                            val listen = call.argument<Boolean>("listen")==true
                            val peer = arg("peer")
                            synchronized(chats) {
                                check(chats.size < 4 && chats.values.none { it.slot == slot && !it.ended })
                                chats[token] = live
                            }
                            scope.launch(Dispatchers.IO) {
                                try {
                                    if (restoring) resume.connect(tor,live)
                                    else pendingPeer!!.begin(peer).use { attempt ->
                                        if (listen) attempt.listen(tor,live)
                                        else BrambleOnion.dial(port,attempt.host,80).use { socket ->
                                            ensureActive()
                                            check(port == tor.briarSocks() && !live.ended)
                                            socket.soTimeout = 15000
                                            attempt.verify(socket,System.currentTimeMillis(),false,live)
                                        }
                                    }
                                } catch (e: CancellationException) { throw e }
                                catch (e: Exception) { live.failure = e.javaClass.simpleName }
                                finally { live.close() }
                            }
                            scope.launch(Dispatchers.IO) {
                                while (!live.ended && live.recent()) delay(10000)
                                live.close()
                                delay(60000)
                                chats.remove(token,live)
                            }
                            return@withContext token
                        }
                        pendingPeer!!.begin(arg("peer")).use { attempt ->
                            if (call.argument<Boolean>("listen")==true) attempt.listen(tor)
                            else BrambleOnion.dial(port,attempt.host,80).use { socket ->
                                currentCoroutineContext().ensureActive()
                                check(port == tor.briarSocks())
                                socket.soTimeout = 15000
                                attempt.verify(socket,System.currentTimeMillis())
                            }
                        }
                        return@withContext true
                    }
                    if (call.method == "public" || call.method == "open") {
                        val slot = arg("slot")
                        require(slot.matches(Regex("[a-f0-9]{64}")))
                        check(root.isDirectory || root.mkdirs())
                        val onionMode = route=="briar" && call.argument<Boolean>("tor")==true
                        val base = publicId(slot,route)
                        val key = "$slot:$route"
                        val service = if (!onionMode) null else prepared[key] ?: run {
                            check(call.method=="public" && prepared.size < 12)
                            val fresh = BrambleOnion(tor)
                            publishing = fresh
                            val existing = prepared.putIfAbsent(key,fresh)
                            if (existing != null) fresh.close()
                            if (existing == null) {
                                val expiry = scope.launch(Dispatchers.IO, start = CoroutineStart.UNDISPATCHED) {
                                    try { delay(300000) }
                                    finally { if (prepared.remove(key,fresh)) fresh.close() }
                                }
                                check(!expiry.isCancelled)
                            }
                            publishing = null
                            existing ?: fresh
                        }
                        val own = if (service != null) "$base.${service.host}" else base
                        if (call.method == "public") return@withContext own
                        val peer = arg("peer")
                        require(own == arg("own") && peer != own)
                        val suffix = if (onionMode) "[.][a-z2-7]{56}" else ""
                        require(peer.matches(Regex(if (route=="session") "05[a-f0-9]{64}" else "[a-f0-9]{64}[.][a-f0-9]{64}$suffix")))
                        val dir = File(root,"$slot-${peer.take(129)}")
                        check(dir.isDirectory || dir.mkdirs())
                        val lan = if (route=="briar") {
                            val parts = peer.split('.')
                            val agreement = BrambleHandshake(RouteIdentity.handshake(root,slot),Hex.decode(parts[1]))
                            val loop = java.net.InetAddress.getByName("127.0.0.1")
                            val address = if (service!=null) loop else BrambleLan.localAddress(arg("ip"))
                            if (service != null) {
                                check(prepared.remove(key,service))
                                publishing = service
                            }
                            BrambleLan(RouteIdentity.briar(slot),parts[0],address,if(service!=null) loop else null,
                                agreement,service,parts.getOrNull(2))
                        } else null
                        val pin = if (route=="session" && arg("guard").isNotEmpty()) SessionPinSource(arg("guard"),root) else null
                        pending = Link(dir,slot,peer.takeIf { lan == null },lan,pin)
                        publishing = null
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
            } catch (_: MissingPairing) {
                result.error("pairingRequired",null,null)
            } catch (e: Exception) {
                result.error("routeFailed",e.javaClass.simpleName,null)
            } finally {
                val leftover = publishing
                val unused = pending
                if (leftover!=null || unused!=null) withContext(NonCancellable + Dispatchers.IO) {
                    leftover?.close()
                    unused?.close()
                }
            }
        }
    }
}
private class MissingPairing : Exception()
