package io.github.nahida4479.ripplo.transport.lora

import io.github.nahida4479.ripplo.platform.Diag
import java.io.IOException
import java.security.SecureRandom
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

internal class LoraSession(
    private val own: Boolean,
    private val onReady: () -> Unit,
    private val onPacket: (ByteArray) -> Unit,
    private val onEnd: () -> Unit,
    private val onNodes: () -> Unit = {},
    private val history: RadioHistory? = null,
    private val configId: Long = SecureRandom().nextInt(Int.MAX_VALUE - 1).toLong() + 1,
    private val photoPacer: PhotoPacer = PhotoPacer(),
    onArrival: (RadioEvent) -> Unit = {},
) : LoraRadioListener {
    companion object {
        const val PACE_MS = 1500L
        const val BEAT_MS = 5000L
        const val QUEUE_MAX = 16
        const val HEARD_MS = 2L * 60L * 60L * 1000L
        const val MIN_VALID_MS = 1577836800000L
    }

    private val inbox = RadioInbox(onArrival = onArrival)
    private val editor = ChannelEditor()
    @Volatile private var editing: ((String) -> Unit)? = null
    private val nodes = java.util.concurrent.ConcurrentHashMap<Long, Long>()
    @Volatile var nodesAt = 0L
        private set

    fun heard(now: Long): Int = nodes.values.count { it < MIN_VALID_MS || it > now || now - it <= HEARD_MS }

    private fun note(num: Long, ms: Long) {
        if (num !in 1 until LoraProto.BROADCAST || num == myNode) return
        if (!nodes.containsKey(num) && nodes.size >= 512) {
            nodes.entries.minByOrNull { it.value }?.let { nodes.remove(it.key) }
        }
        nodes[num] = ms
        nodesAt = System.currentTimeMillis()
        if (done) onNodes()
    }

    private val rng = SecureRandom()
    private val reasm = LoraFragments.Reassembler()
    private val sender = Executors.newSingleThreadExecutor { r -> Thread(r, "ripplo-lora-tx").also { it.isDaemon = true } }
    private val beat = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "ripplo-lora-beat").also { it.isDaemon = true } }
    private val queued = AtomicInteger()
    @Volatile private var radio: LoraRadio? = null
    @Volatile private var myNode = 0L
    @Volatile private var lora: ByteArray? = null
    @Volatile private var done = false
    @Volatile private var ended = false

    val ready: Boolean get() = done && !ended

    @Volatile private var chatAllowed = false

    fun attach(r: LoraRadio, selectedId: String? = null) {
        synchronized(this) {
            check(!ended && radio == null)
            // A name-based Wi-Fi fallback does not authorize ordinary radio chat.
            chatAllowed = own && selectedId == r.id
            radio = r
        }
        Diag.i("lora handshake: asking ${r.name} for its config")
        r.write(LoraProto.wantConfig(configId))
    }

    override fun onFromRadio(message: ByteArray) {
        if (radio == null || ended) return
        Diag.i("lora rx ${message.size}B from radio")
        val m = try {
            LoraProto.parse(message)
        } catch (e: IllegalArgumentException) {
            Diag.w("lora rx ${message.size}B could not be parsed: $e")
            return
        }
        try {
            accept(m)
        } catch (_: IllegalArgumentException) {
            Diag.w("lora malformed nested message")
        }
    }

    private fun accept(m: LoraProto.In?) {
        when (m) {
            is LoraProto.InMyNode -> {
                if (done && myNode != m.num) {
                    end()
                    return
                }
                myNode = m.num
                nodes.remove(myNode)
                Diag.i("lora handshake: radio node ${java.lang.Long.toHexString(m.num)}")
            }
            is LoraProto.InLora -> {
                LoraProto.hopLimit(m.raw)
                lora = m.raw
                Diag.i("lora handshake: lora config received, hop limit ${LoraProto.hopLimit(m.raw)}")
            }
            is LoraProto.InDone -> synchronized(this) {
                // A buffered completion from the previous client cannot activate this link.
                if (ended || done || m.id != configId || myNode !in 1 until LoraProto.BROADCAST) return
                if (chatAllowed && history != null) inbox.restore(history, myNode)
                done = true
                Diag.i("lora handshake: complete, ${nodes.size} other nodes in the radio's node list")
                beat.scheduleWithFixedDelay({
                    if (!ended) {
                        write(LoraProto.heartbeat(rng.nextInt().toLong()))
                        if (inbox.expire()) onNodes()
                        pumpPhoto()
                    }
                }, BEAT_MS, BEAT_MS, java.util.concurrent.TimeUnit.MILLISECONDS)
                onReady()
            }
            is LoraProto.InChannel -> {
                inbox.channel(m, done)
                if (done) onNodes()
            }
            is LoraProto.InNode -> if (m.viaMqtt) nodes.remove(m.num) else {
                inbox.remember(m)
                note(m.num, m.lastHeard * 1000L)
            }
            is LoraProto.InPacket -> packet(m)
            null -> Unit
        }
    }

    fun atlas(): org.json.JSONObject = inbox.snapshot(myNode, chatAllowed && ready, atlas = true)

    // Provide a local snapshot only on request. Do not write radio configuration.
    fun addSurvey(result: org.json.JSONObject) {
        val known = org.json.JSONObject()
        for ((num, heard) in nodes) known.put(num.toString(), heard)
        result.put("nodeTimes", known)
        result.put("meshtastic", inbox.snapshot(myNode, chatAllowed && ready).put("canEdit", canEdit()))
        lora?.let { result.put("radioHops", LoraProto.hopLimit(it)) }
    }

    private fun packet(m: LoraProto.InPacket) {
        if (m.port == LoraProto.PORT_ADMIN) {
            editor.receive(m)
            return
        }
        if (m.port == LoraProto.PORT_APP && RadioPhotos.matches(m.payload)) {
            if (!m.viaMqtt && chatAllowed && ready && m.to == myNode && m.from != myNode) {
                inbox.receive(m, myNode, System.currentTimeMillis())
                note(m.from,System.currentTimeMillis())
            }
            return
        }
        if (!m.viaMqtt) {
            if (chatAllowed || (m.port != LoraProto.PORT_TEXT && m.port != LoraProto.PORT_POSITION)) inbox.receive(m, myNode, System.currentTimeMillis())
            if (m.from != 0L && m.from != myNode) note(m.from, System.currentTimeMillis())
            else if (done && (m.port == LoraProto.PORT_ROUTING || m.port == LoraProto.PORT_TELEMETRY)) onNodes()
        }
        when {
            m.port == LoraProto.PORT_APP && m.from != myNode -> {
                val whole = reasm.add(m.from, m.payload, System.currentTimeMillis())
                if (whole == null) {
                    Diag.i("lora rx fragment ${m.payload.size}B from ${java.lang.Long.toHexString(m.from)}")
                    return
                }
                Diag.i("lora rx packet ${whole.size}B from ${java.lang.Long.toHexString(m.from)}")
                onPacket(whole)
            }

        }
    }

    private fun write(message: ByteArray) {
        val r = radio ?: return
        try {
            r.write(message)
        } catch (_: SecurityException) {
            // Android can revoke nearby device access during an active link.
            // A thrown periodic task would otherwise silently stop the heartbeat.
            Diag.w("lora radio permission revoked")
            end()
        } catch (e: IOException) {
            Diag.w("lora write failed: $e")
            end()
        }
    }

    private fun canEdit() = chatAllowed && ready && radio?.link in setOf("ble", "usb") &&
        myNode in 1 until LoraProto.BROADCAST && editing == null

    @Synchronized
    fun editChannel(token: String, index: Int, name: String, stopUplink: Boolean, callback: (String) -> Unit): Boolean {
        val local = radio ?: return false
        if (!canEdit() || queued.get() != 0) return false
        val old = inbox.editable(token, index, name, stopUplink) ?: return false
        val self = myNode
        editing = callback
        sender.execute {
            var result = "unverified"
            try {
                result = editor.edit(local, self, old, name, stopUplink,
                    { ready && chatAllowed && self == myNode && local === radio && inbox.current(token) },
                    { inbox.commit(token, it) })
            } finally {
                synchronized(this) {
                    val reply = editing
                    editing = null
                    if (result == "unverified") end()
                    reply?.invoke(result)
                }
                if (ready) onNodes()
            }
        }
        return true
    }

    @Synchronized fun clearHistory(node: Long): Boolean {
        val store = history ?: return false
        if (!ready || editing != null || queued.get() != 0) return false
        if (myNode == node && chatAllowed) {
            if (!inbox.clear(store, node)) return false
            onNodes()
        } else store.clear(node)
        return true
    }

    private fun available() = chatAllowed && ready && editing == null && queued.get() < QUEUE_MAX
    private fun messageId() = (rng.nextInt().toLong() and 0xffffffffL).coerceAtLeast(1L)
    private fun hops() = lora?.let { LoraProto.hopLimit(it).coerceIn(0, 7).toInt() } ?: 0

    @Synchronized
    fun sendText(token: String, channel: Int, to: Long, text: String): Boolean {
        if (!available()) return false
        val id = messageId()
        val packet = LoraProto.textPacket(channel, to, id, text, hops())
        inbox.enqueue(token, myNode, to, channel, id, text)
        return queue(token, id, packet)
    }

    @Synchronized
    fun retryText(token: String, channel: Int, to: Long, id: Long): Boolean {
        if (!available()) return false
        val text = inbox.retry(token, myNode, to, channel, id) ?: return false
        return queue(token, id, LoraProto.textPacket(channel, to, id, text, hops()))
    }

    @Synchronized
    fun sendPoint(token: String, channel: Int, to: Long, lat: Int, lon: Int): Boolean {
        if (!available()) return false
        val id = messageId()
        val position = LoraProto.positionBytes(lat, lon, System.currentTimeMillis() / 1000)
        val packet = LoraProto.userPacket(channel, to, id, LoraProto.PORT_POSITION, position, hops())
        inbox.enqueue(token, myNode, to, channel, id, requireNotNull(LoraProto.coordinates(position)), true)
        return queue(token, id, packet)
    }

    fun unreadCount() = if (ready && chatAllowed) inbox.unreadCount() else 0

    @Synchronized fun markRead(token: String, ids: Set<String>): Boolean {
        if (!ready || !chatAllowed || editing != null || !inbox.markRead(token, ids)) return false
        onNodes()
        return true
    }

    @Synchronized
    fun photo(token: String, channel: Int, peer: Long, action: String, id: String, data: String, original: String): Boolean {
        if (!ready || !chatAllowed || editing != null) return false
        val ok = inbox.photo(token,channel,peer,action,id,data,original)
        onNodes()
        return ok
    }

    // One frame per free slot, never a burst of queued fragments. Re-read state on
    // the sender thread so a pause, channel edit or disconnect invalidates work.
    @Synchronized private fun pumpPhoto() {
        if (!available() || queued.get() != 0 || inbox.nextPhoto() == null) return
        queued.incrementAndGet()
        sender.execute {
            try {
                if (!ready || queued.get() != 1) return@execute
                val frame = inbox.nextPhoto() ?: return@execute
                if (!photoPacer.take(System.nanoTime()/1_000_000L)) return@execute
                write(LoraProto.userPacket(frame.channel, frame.peer, messageId(), LoraProto.PORT_APP, frame.bytes, hops()))
                if (ready) {
                    inbox.photoWritten(frame)
                    onNodes()
                }
            } finally { queued.decrementAndGet() }
        }
    }

    private fun queue(token: String, id: Long, packet: ByteArray): Boolean {
        queued.incrementAndGet()
        sender.execute {
            try {
                if (!ready) return@execute
                if (!inbox.current(token)) {
                    inbox.written(id, false)
                    onNodes()
                    return@execute
                }
                if (!inbox.sending(id)) return@execute
                write(packet)
                inbox.written(id, ready)
                onNodes()
                Thread.sleep(PACE_MS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            } finally {
                queued.decrementAndGet()
            }
        }
        return true
    }

    @Synchronized
    fun send(packet: ByteArray): Boolean {
        if (!ready || editing != null) return false
        val frags = LoraFragments.split(packet, rng.nextInt()) ?: run {
            Diag.w("lora tx dropped: ${packet.size}B packet does not fit the LoRa fragment limit")
            return false
        }
        if (queued.incrementAndGet() > QUEUE_MAX) {
            queued.decrementAndGet()
            Diag.w("lora tx dropped: send queue full")
            return false
        }
        Diag.i("lora tx ${packet.size}B in ${frags.size} fragment(s)")
        sender.execute {
            try {
                for (f in frags) {
                    if (ended) return@execute
                    write(LoraProto.appPacket(f, rng.nextInt().toLong() and 0xFFFFFFFFL))
                    Thread.sleep(PACE_MS)
                }
            } catch (e: InterruptedException) {
            } finally {
                queued.decrementAndGet()
            }
        }
        return true
    }

    override fun onClosed() {
        Diag.i("lora radio link closed")
        end()
    }

    @Volatile var timedOut = false
        private set

    @Synchronized
    fun expireHandshake() {
        if (!done && !ended) {
            timedOut = true
            end()
        }
    }

    @Synchronized
    fun end() {
        if (ended) return
        ended = true
        inbox.detach()
        editing?.invoke("unverified")
        editing = null
        Diag.i("lora session ended (handshake done=$done, own=$own, ready=$done) from ${Thread.currentThread().name}")
        sender.shutdownNow()
        beat.shutdownNow()
        try {
            radio?.close()
        } catch (ignored: Exception) {
        }
        onEnd()
    }
}
