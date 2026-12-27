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
import org.bouncycastle.util.encoders.Hex

/** Only public pins and Signal ciphertext cross the Flutter boundary. */
internal class PeerRoutesPlugin(private val tor: BrambleTor) : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var connectivity: android.net.ConnectivityManager
    private lateinit var root: File
    private lateinit var channel: MethodChannel
    private lateinit var scope: CoroutineScope
    private val prepared = ConcurrentHashMap<String,BrambleOnion>()
    private val registration = Any()
    private val chats = ConcurrentHashMap<String,BrambleLive>()
    private val probes = ConcurrentHashMap<String,BramblePending>()
    private val handles = ConcurrentHashMap<String, Link>()

    private class Link(val dir: File, val lan: BrambleLan) {
        @Volatile var closed = false
        val deferred = ConcurrentHashMap<String,Long>()
        fun close() { closed = true; lan.close() }

        @Synchronized fun save(route: String, frame: ByteArray): Boolean {
            require(!closed && frame.size in 1..14000 && frame[0] == 1.toByte())
            val f = File(dir, "$route-${NostrTransport.digest(frame)}")
            if (f.exists()) return true
            if (checkNotNull(dir.list()).size >= 256) return false
            RouteIdentity.write(AtomicFile(f),frame)
            return true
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
        connectivity = binding.applicationContext.getSystemService(android.net.ConnectivityManager::class.java)!!
        root = File(binding.applicationContext.noBackupFilesDir, "peers-v1")
        channel = MethodChannel(binding.binaryMessenger, "messenger/peerRoutes")
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        scope.cancel()
        probes.clear()
        // Detach must retire all writers synchronously, without waiting for
        // socket shutdown or the disk operations performed by briarForget.
        val active = synchronized(registration) {
            val retiring = chats.values.toList()
            retiring.forEach { it.resume?.cancelled = true }
            chats.clear()
            retiring
        }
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
        else -> throw IllegalArgumentException()
    }

    // Only the active physical Wi-Fi link. Do not select VPN or cellular
    // addresses from a list of all interfaces.
    private fun wifiAddress(): android.net.LinkAddress? {
        val network = connectivity.activeNetwork ?: return null
        val caps = connectivity.getNetworkCapabilities(network) ?: return null
        if (!caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN)) return null
        return connectivity.getLinkProperties(network)?.linkAddresses?.firstOrNull {
            it.address is java.net.Inet4Address && it.address.isSiteLocalAddress
        }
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
                require(route == "briar")
                val answer: Any = withContext(Dispatchers.IO) {
                    if (call.method == "wifiAddress") {
                        return@withContext wifiAddress()?.address?.hostAddress.orEmpty()
                    }
                    if (call.method == "briarForget") {
                        val slot = arg("slot")
                        require(slot.matches(Regex("[a-f0-9]{64}")))
                        synchronized(chats) {
                            chats.values.filter { it.slot == slot }.forEach {
                                it.close()
                            }
                            BrambleResume.forget(root,slot)
                        }
                        return@withContext true
                    }
                    if (call.method == "briarClose") {
                        chats[id]?.let { live ->
                            try { live.close() } finally { chats.remove(id, live) }
                        }
                        return@withContext true
                    }
                    if (call.method=="briarEnvelope" || call.method=="briarGroup" || call.method=="briarChunk" || call.method == "briarPoll" || call.method == "briarText" || call.method == "briarOffer") {
                        val live = checkNotNull(chats[id])
                        require(route=="briar" && live.slot == arg("slot"))
                        live.verifyRoute(tor)
                        if (call.method == "briarPoll") return@withContext live.poll(
                            arg("saved"), call.argument<Boolean>("rejected")==true,
                            call.argument<Number>("ackThrough")?.toLong() ?: 0L)
                        if(call.method=="briarEnvelope")return@withContext live.active().envelope(
                            checkNotNull(call.argument<ByteArray>("data")))
                        if (call.method == "briarOffer") return@withContext live.offer(arg("text"),
                            checkNotNull(call.argument<Number>("stamp")).toLong(),arg("mid"))
                        if(call.method=="briarGroup")return@withContext live.active().sendGroup(
                            arg("room"),arg("kind"),checkNotNull(call.argument<Number>("stamp")).toLong(),arg("text"),call.argument<String>("parent"),arg("wire"),arg("expected"),arg("filename").ifEmpty { "attachment.bin" },arg("note"))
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
                        val session = (tor as? BrambleSessionProvider)?.sessionTor() ?: tor
                        val port = session.briarSocks()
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
                            val scopeId=arg("authorScope")
                            require(scopeId.isEmpty() || scopeId.matches(Regex("[a-f0-9]{64}")))
                            val authorSlot=if(scopeId.isEmpty()) slot else "shared-$scopeId"
                            val live = BrambleLive(slot,RouteIdentity.author(root,authorSlot),resume,
                                call.argument<List<String>>("known").orEmpty(),call.argument<List<Map<String,Any>>>("history").orEmpty(),
                                session as? BrambleSession)
                            val token = UUID.randomUUID().toString()
                            val listen = call.argument<Boolean>("listen")==true
                            val peer = arg("peer")
                            val owner = currentCoroutineContext()
                            synchronized(chats) {
                                check(chats.size < 4 && chats.values.none { it.slot == slot && !it.ended })
                                synchronized(registration) {
                                    owner.ensureActive()
                                    chats[token] = live
                                }
                            }
                            scope.launch(Dispatchers.IO) {
                                try {
                                    if (restoring) resume.connect(session,live)
                                    else pendingPeer!!.begin(peer).use { attempt ->
                                        if (listen) attempt.listen(session,live)
                                        else BrambleOnion.awaitService(port,attempt.host,live) {
                                            isActive && port==session.briarSocks()
                                        }.use { socket ->
                                            ensureActive()
                                            check(port == session.briarSocks() && !live.ended)
                                            socket.soTimeout = 15000
                                            attempt.verify(socket,System.currentTimeMillis(),false,live)
                                        }
                                    }
                                } catch (e: CancellationException) { throw e }
                                catch (e: Exception) { live.failure = e.javaClass.simpleName }
                                finally { live.close() }
                            }
                            scope.launch(Dispatchers.IO) {
                                while (!live.ended && live.recent() && live.currentSession()) delay(10000)
                                live.close()
                                delay(60000)
                                chats.remove(token,live)
                            }
                            return@withContext token
                        }
                        pendingPeer!!.begin(arg("peer")).use { attempt ->
                            if (call.argument<Boolean>("listen")==true) attempt.listen(session)
                            else BrambleOnion.awaitService(port,attempt.host,null) {
                                isActive && port == session.briarSocks()
                            }.use { socket ->
                                currentCoroutineContext().ensureActive()
                                check(port == session.briarSocks())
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
                        if (onionMode) prepared[key]?.let { cached ->
                            if (!cached.current() && prepared.remove(key,cached)) cached.close()
                        }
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
                        if (service != null) check(service.current())
                        val own = if (service != null) "$base.${service.host}" else base
                        if (call.method == "public") return@withContext own
                        val peer = arg("peer")
                        require(own == arg("own") && peer != own)
                        val suffix = if (onionMode) "[.][a-z2-7]{56}" else ""
                        require(peer.matches(Regex("[a-f0-9]{64}[.][a-f0-9]{64}$suffix")))
                        val dir = File(root,"$slot-${peer.take(129)}")
                        check(dir.isDirectory || dir.mkdirs())
                        val lan = run {
                            val parts = peer.split('.')
                            val agreement = BrambleHandshake(RouteIdentity.handshake(root,slot),Hex.decode(parts[1]))
                            val loop = java.net.InetAddress.getByName("127.0.0.1")
                            val address = if (service!=null) loop else BrambleLan.localAddress(arg("ip"))
                            if (service == null && call.argument<Boolean>("automatic") == true) {
                                val local = checkNotNull(wifiAddress())
                                val a = local.address.address
                                val b = address.address
                                require(local.address != address && local.prefixLength in 1..32)
                                require((0 until local.prefixLength).all { bit ->
                                    val mask = 128 ushr (bit % 8)
                                    (a[bit / 8].toInt() and mask) == (b[bit / 8].toInt() and mask)
                                })
                            }
                            if (service != null) {
                                check(prepared.remove(key,service))
                                publishing = service
                            }
                            BrambleLan(RouteIdentity.briar(slot),parts[0],address,if(service!=null) loop else null,
                                agreement,service,parts.getOrNull(2))
                        }
                        pending = Link(dir,lan)
                        publishing = null
                        return@withContext UUID.randomUUID().toString()
                    }
                    val h = requireNotNull(handles[id])
                    require(!h.closed)
                    when(call.method) {
                        "moveOnion" -> {
                            h.lan.moveOnion(arg("host"))
                            true
                        }
                        "send" -> {
                            val frame = requireNotNull(call.argument<ByteArray>("frame"))
                            require(frame.size in 1..14000 && frame.first()==1.toByte())
                            h.lan.send(frame)
                            check(!h.closed)
                            true
                        }
                        "read" -> h.batch(route)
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
                    scope.launch(Dispatchers.IO) {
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
