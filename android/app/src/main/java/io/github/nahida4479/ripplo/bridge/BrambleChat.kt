package io.github.nahida4479.ripplo.bridge

import java.io.InputStream
import java.io.OutputStream
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.util.encoders.Hex
import org.briarproject.bramble.api.sync.*
import org.briarproject.bramble.record.*
import org.briarproject.bramble.sync.*

/** Duplex stream after signed contact exchange. Sealed Messenger packets
 * use a separately negotiated BSP group, never the Briar text client. */
internal class BrambleChat(input: InputStream, output: OutputStream, val author: String,
    private val versions: GroupId, private val group: GroupId, private val resumed: Boolean = false) {
    companion object {
        const val CLIENT = "org.briarproject.briar.messaging"
        fun text(raw: ByteArray): String {
            val body = BrambleBdf.decode(raw)
            val text = if (body.size == 1) body[0] else {
                require(body.size in 3..4 && body[0] == 0L && body[2] == emptyList<Any>())
                require(body.size == 3 || body[3] == Unit)
                body[1]
            }
            require(text is String && text.encodeToByteArray().size in 1..30720)
            return text
        }
    }
    private var groups: BrambleGroups?=null
    @Volatile var envelopes=false
    @Volatile var privateGroups=false
    @Volatile var groupFiles=false
    @Volatile var chunks=false
        private set
    fun configure(key: Ed25519PrivateKeyParameters, history:List<Map<String,Any>>){
        groups=BrambleGroups(key,author).also { it.restore(history) }
    }
    private val media = BrambleMedia()
    @Volatile var minor = 0
    private val dependencies = mutableMapOf<MessageId,MessageId>()
    private val factory = MessageFactoryImpl()
    private val reader = SyncRecordReaderImpl(factory,RecordReaderImpl(input))
    private val writer = SyncRecordWriterImpl(factory,RecordWriterImpl(output))
    private val sent = ConcurrentHashMap<MessageId,Message>()
    // Briar TorPluginFactory sets MAX_IDLE_TIME to 30 seconds. As in
    // DuplexOutgoingSession, flush the encrypted stream without a BSP record.
    private var lastWrite = System.nanoTime()

    private fun flushStream() {
        writer.flush()
        lastWrite = System.nanoTime()
    }

    @Synchronized fun keepAlive() {
        if (System.nanoTime() - lastWrite >= 30_000_000_000L) flushStream()
    }

    private val saved = ConcurrentHashMap.newKeySet<MessageId>()
    fun remember(ids: List<String>) {
        // 256 private messages with up to 10 parts each, plus 256 expired IDs.
        require(ids.size <= 3072)
        for (id in ids) {
            require(id.matches(Regex("[a-f0-9]{64}")))
            saved.add(MessageId(Hex.decode(id)))
        }
    }

    // Only re-offer a message when the exact original ID can be reconstructed.
    @Synchronized fun offer(text: String, stamp: Long, expected: String): String {
        check(ready && sent.size < 64)
        require(stamp > 0 && text.encodeToByteArray().size in 1..30720)
        val message = factory.createMessage(group,stamp,BrambleBdf.encode(text))
        require(Hex.toHexString(message.id.bytes) == expected)
        confirmed.remove(expected)
        sent[message.id] = message
        writer.writeOffer(Offer(listOf(message.id)))
        flushStream()
        return expected
    }

    private var revision = -1L
    private var restoredRevision = -1L
    private var persistNegotiation: ((Long, Boolean, Int, Boolean) -> Unit)? = null

    fun restoreNegotiation(savedMinor: Int, groups: Boolean, version: Long,
                           persist: (Long, Boolean, Int, Boolean) -> Unit) {
        check(revision == -1L && persistNegotiation == null)
        minor = savedMinor
        privateGroups = groups
        restoredRevision = version
        persistNegotiation = persist
    }

    private var announced = resumed
    private val confirmed = linkedMapOf<String, Long>()
    private var sequence = 0L
    private var exposed = 0L

    private fun confirm(id: MessageId) {
        val hex = Hex.toHexString(id.bytes)
        confirmed.remove(hex)
        confirmed[hex] = ++sequence
    }

    // Flutter returns this cursor only after local persistence. A repeated
    // poll or an ACK arriving during persistence must not lose a receipt.
    @Synchronized fun receipts(through: Long): Pair<Long, List<String>> {
        require(through in 0..exposed)
        val iterator = confirmed.entries.iterator()
        while (iterator.hasNext()) {
            if (iterator.next().value > through) break
            iterator.remove()
        }
        val page = confirmed.entries.take(128)
        exposed = page.lastOrNull()?.value ?: exposed
        return exposed to page.map { it.key }
    }
    @Volatile var unsupported = false
        private set
    private var timestamp = 0L
    @Volatile var ready = resumed
        private set

    @Synchronized private fun send(g: GroupId, bytes: ByteArray, fixed: Long = 0): String {
        check(sent.size < 64)
        timestamp = maxOf(System.currentTimeMillis(),timestamp+1)
        val m = factory.createMessage(g,if(fixed>0) fixed else timestamp,bytes)
        sent[m.id] = m
        writer.writeMessage(m)
        flushStream()
        return Hex.toHexString(m.id.bytes)
    }

    fun submit(value: String, stamp: Long = 0): String {
        check(ready && value.isNotBlank() && value.encodeToByteArray().size <= 30720)
        return send(group,BrambleBdf.encode(value),stamp)
    }

    @Synchronized fun submitRich(value: String, stamp: Long, ttl: Long, type: String, data: ByteArray?): String {
        check(ready && stamp>0 && sent.size<=62)
        require(value.isNotBlank() || data!=null)
        require(value.encodeToByteArray().size<=30720)
        if(ttl!=0L) { BrambleMedia.timer(ttl); check(minor>=3) }
        val headers=mutableListOf<List<Any>>()
        var part: String?=null
        if(data!=null) {
            check(minor>=1)
            require(data.size in 1..BrambleMedia.SEND_LIMIT)
            val bytes=BrambleMedia.descriptor(type)+data
            part=send(group,bytes,stamp)
            headers.add(listOf(Hex.decode(part),type))
        }
        val text: Any=if(value.isEmpty()) Unit else value
        val body=if(ttl==0L) BrambleBdf.encode(0,text,headers) else BrambleBdf.encode(0,text,headers,ttl)
        val id=send(group,body,stamp)
        if(part!=null) dependencies[MessageId(Hex.decode(id))]=MessageId(Hex.decode(part))
        return id
    }

    @Synchronized fun sendGroup(room:String,kind:String,stamp:Long,text:String,parent:String?=null,wire:String="",expected:String="",filename:String="attachment.bin",note:String=""):Map<String,Any> {
        check(ready && privateGroups && sent.size<64)
        require(kind!="piece" || groupFiles)
        val manager=checkNotNull(groups)
        val (m,event)=if(wire.isEmpty()) manager.create(room,kind,stamp,text,parent,filename,note)
            else manager.forward(room,kind,stamp,wire,expected)
        sent[m.id]=m
        writer.writeMessage(m)
        flushStream()
        return event
    }
    @Synchronized fun chunk(stamp:Long,data:ByteArray):String {
        check(ready && chunks && stamp>0 && data.size in 1..32768)
        return send(checkNotNull(groups).files,data,stamp)
    }
    @Synchronized fun envelope(data:ByteArray):String {
        check(ready && envelopes && data.size in 1..14000 && data[0]==1.toByte())
        return send(checkNotNull(groups).sealedGroup,data)
    }
    private fun announce(active: Boolean) {
        val clients=listOf(listOf(CLIENT,0,3,active),
            listOf(BrambleGroups.CLIENT,0,0,active),listOf(BrambleGroups.INVITATIONS,0,1,active),
            listOf(BrambleGroups.SEALED,0,0,active),
            listOf(BrambleGroups.FILES,0,0,active),listOf(BrambleGroups.GROUP_FILES,0,0,active))
        send(versions,BrambleBdf.encode(clients,if(active) 12 else 11))
    }

    fun start() {
        writer.writeVersions(Versions(SyncConstants.SUPPORTED_VERSIONS))
        flushStream()
        check(reader.hasVersions() && SyncConstants.PROTOCOL_VERSION in reader.readVersions().supportedVersions)
        announce(resumed)
    }

    private data class Capabilities(val revision: Long, val messaging: Boolean,
        val minor: Int, val ready: Boolean, val active: Set<String>)

    private fun capabilities(m: Message): Capabilities {
        val fields = BrambleBdf.decode(m.body)
        require(fields.size == 2)
        val version = fields[1] as Long
        require(version >= 0)
        val states = fields[0] as List<*>
        // A private messaging client alone does not imply support for
        // either private groups or the separate invitation protocol.
        val seen = mutableSetOf<Pair<String, Long>>()
        val active = mutableSetOf<String>()
        var state: List<*>? = null
        for (row in states) {
            require(row is List<*> && row.size == 4 && row[3] is Boolean)
            val client = row[0] as String
            val major = row[1] as Long
            val minorVersion = row[2] as Long
            require(client.encodeToByteArray().size in 1..100 &&
                major in 0L..Int.MAX_VALUE.toLong() && minorVersion in 0L..Int.MAX_VALUE.toLong())
            require(seen.add(client to major))
            if (major != 0L) continue
            if (row[3] == true) active.add(client)
            if (client == CLIENT) state = row
        }
        val nextMinor = (state?.get(2) as? Long ?: 0L).coerceIn(0L,3L).toInt()
        val nextReady = state?.get(3) == true
        return Capabilities(version, state != null, nextMinor, nextReady, active)
    }

    @Synchronized private fun update(m: Message) {
        // The BSP reader has already consumed this record. Isolate decoding
        // errors here, never storage or socket failures, and never ACK bad data.
        val parsed = try {
            capabilities(m)
        } catch (e: Exception) {
            if (e !is IllegalArgumentException && e !is IllegalStateException &&
                e !is IndexOutOfBoundsException && e !is java.nio.BufferUnderflowException &&
                e !is ClassCastException && e !is java.nio.charset.CharacterCodingException) throw e
            unsupported = true
            return
        }
        val (version, messaging, nextMinor, nextReady, active) = parsed
        if (version <= revision || version < restoredRevision) {
            ack(m.id, false)
            return
        }
        val supportsGroups = BrambleGroups.CLIENT in active && BrambleGroups.INVITATIONS in active
        // A replay of the current revision may confirm session-only extensions
        // but must not change previously stored standard capabilities.
        if (version == restoredRevision) {
            if (ready != nextReady || minor != nextMinor || privateGroups != supportsGroups) {
                ack(m.id, false)
                return
            }
        } else {
            persistNegotiation?.invoke(version, nextReady, nextMinor, supportsGroups)
        }
        if (messaging && !announced) { announce(true); announced = true }
        privateGroups = supportsGroups
        envelopes = BrambleGroups.SEALED in active
        groupFiles = privateGroups && BrambleGroups.GROUP_FILES in active
        chunks = BrambleGroups.FILES in active
        minor = nextMinor
        ready = nextReady
        revision = version
        ack(m.id, false)
    }

    @Synchronized fun ack(id: MessageId, durable: Boolean = true) {
        if (durable) {
            // Cache saturation must not block an ACK after durable storage.
            if (saved.size < 3072) saved.add(id)
        }
        writer.writeAck(Ack(listOf(id)))
        flushStream()
    }

    fun next(save: (MessageId,BrambleMedia.Body) -> Unit): Boolean {
        if (reader.eof()) return false
        when {
            reader.hasPriority() -> reader.readPriority()
            reader.hasOffer() -> {
                val ids = reader.readOffer().messageIds.distinct()
                require(ids.size in 1..SyncConstants.MAX_MESSAGE_IDS)
                synchronized(this) {
                    val (known, missing) = ids.partition(saved::contains)
                    if (known.isNotEmpty()) writer.writeAck(Ack(known))
                    if (missing.isNotEmpty()) writer.writeRequest(Request(missing))
                    flushStream()
                }
            }
            reader.hasRequest() -> {
                val ids = reader.readRequest().messageIds.distinct()
                require(ids.size in 1..SyncConstants.MAX_MESSAGE_IDS)
                synchronized(this) {
                    for (id in ids) sent[id]?.let(writer::writeMessage)
                    flushStream()
                }
            }
            reader.hasAck() -> synchronized(this) {
                for (id in reader.readAck().messageIds) {
                    val message = sent.remove(id) ?: continue
                    // A part is not a separate user-visible message.
                    if (message.groupId != versions && id !in dependencies &&
                        id !in dependencies.values) confirm(id)
                }
                // Headers and attachments may be acknowledged in either order.
                // Only outstanding dependencies need revisiting, never history.
                dependencies.entries.removeAll { (header, part) ->
                    val complete = !sent.containsKey(header) && !sent.containsKey(part)
                    if (complete) confirm(header)
                    complete
                }
            }
            reader.hasMessage() -> {
                val m = reader.readMessage()
                // This BSP record has already been consumed. Reject a bad
                // clock without losing subsequent messages on the stream.
                if (m.timestamp !in 0..System.currentTimeMillis() +
                    org.briarproject.bramble.api.transport.TransportConstants.MAX_CLOCK_DIFFERENCE) {
                    unsupported = true
                    return true
                }
                // Like an OFFER, a direct retry can refer to any group.
                // Only IDs already committed for this contact may bypass
                // decoding. Version replays still negotiate session features.
                if (m.groupId != versions && m.id in saved) {
                    ack(m.id, false)
                    return true
                }
                when (m.groupId) {
                    versions -> update(m)
                    group -> {
                        // A peer can replay history before its version record
                        // after reconnecting. Leave it unacknowledged for BSP
                        // retry, without aborting the subsequent negotiation.
                        if (!announced) return true
                        // A media record or timed message must not prevent later
                        // plain texts from syncing. Never ACK an unreadable body.
                        val bodies = try { media.receive(m) } catch (e: Exception) {
                            if (e !is IllegalArgumentException && e !is IllegalStateException &&
                                e !is IndexOutOfBoundsException && e !is java.nio.BufferUnderflowException &&
                                e !is ClassCastException && e !is java.nio.charset.CharacterCodingException) throw e
                            unsupported = true
                            return true
                        }
                        if (media.rejectedDependency) unsupported = true
                        for ((mid,body) in bodies) save(mid,body)
                    }
                    else -> {
                        val manager=groups ?: return true
                        val extra=if(m.groupId==manager.sealedGroup) {
                            if(!ready || !envelopes || m.body.size !in 1..14000 || m.body[0]!=1.toByte())return true
                            mapOf("envelope" to m.body)
                        } else if(m.groupId==manager.files) {
                            if(!chunks || !ready)return true
                            mapOf("chunk" to m.body)
                        } else {
                            val batch=try {manager.incoming(m,ready && groupFiles)} catch(e:Exception) {
                                if(e !is RuntimeException && e !is java.nio.charset.CharacterCodingException)throw e
                                unsupported=true
                                return true
                            }
                            if(manager.rejectedDependency)unsupported=true
                            for((message,event) in batch) {
                                save(message.id,BrambleMedia.Body("",0,emptyMap(),mapOf("event" to event)))
                            }
                            return true
                        }
                        save(m.id,BrambleMedia.Body("",0,emptyMap(),extra))
                    }
                }
            }
            else -> error("Unexpected BSP record")
        }
        return true
    }
}

internal class BrambleLive(val slot: String, val key: Ed25519PrivateKeyParameters, val resume: BrambleResume? = null, private val known: List<String> = emptyList(), private val history: List<Map<String,Any>> = emptyList(),
    private val session: BrambleSession? = null) {
    // A replacement service may reuse the same loopback port. An existing
    // Bramble stream remains owned by the session that negotiated it.
    fun currentSession(): Boolean = session?.current() != false
    fun verifyRoute(controller: BrambleTor) {
        if (ended) return
        if (!currentSession()) {
            close()
            return
        }
        try {
            (session ?: controller).briarSocks()
        } catch (e: Exception) {
            if (currentSession()) throw e
            close()
        }
        if (!currentSession()) close()
    }
    @Volatile var failure = ""
    @Volatile private var last = System.nanoTime()
    fun recent() = System.nanoTime()-last < 30000000000L
    @Volatile private var socket: Socket? = null
    @Volatile private var chat: BrambleChat? = null
    @Volatile var ended = false
        private set
    private val queue = linkedMapOf<MessageId,BrambleMedia.Body>()
    private val room = java.lang.Object()
    @Synchronized fun attach(s: Socket) { check(!ended); socket = s; s.soTimeout = 90000 }
    fun run(c: BrambleChat) {
        check(!ended)
        resume?.bindNegotiation(c)
        c.configure(key,history)
        c.remember(known)
        c.start()
        resume?.accepted()
        socket?.soTimeout = 90000
        chat = c
        while (!ended && c.next { id,text ->
            synchronized(room) {
                while (!ended && queue.size >= 32 && id !in queue) room.wait()
                if (!ended) queue.putIfAbsent(id,text)
            }
        }) { /* next() persists negotiation before ACK */ }
    }
    fun submit(text: String,stamp: Long = 0): String { check(!ended); return checkNotNull(chat).submit(text,stamp) }
    fun offer(text: String, stamp: Long, expected: String): String {
        check(!ended)
        return checkNotNull(chat).offer(text,stamp,expected)
    }
    fun submitRich(text:String,stamp:Long,timer:Long,type:String,data:ByteArray?):String {
        check(!ended)
        return checkNotNull(chat).submitRich(text,stamp,timer,type,data)
    }
    fun active():BrambleChat {check(!ended);return checkNotNull(chat)}
    fun poll(saved: String, rejected:Boolean=false, ackThrough:Long=0): Map<String,Any> {
        last = System.nanoTime()
        val c = chat
        if (saved.isNotEmpty()) {
            require(saved.matches(Regex("[0-9a-f]{64}")))
            val id = MessageId(Hex.decode(saved))
            val removed = synchronized(room) {
                queue.remove(id).also { room.notifyAll() }
            }
            if (removed != null && !ended && !rejected) {
                val active=checkNotNull(c)
                for (part in removed.parts.keys) active.ack(part)
                active.ack(id)
            }
        }
        // Poll runs on the existing IO dispatcher. No extra wakeup or timer.
        if (!ended && c != null) {
            try {
                c.keepAlive()
            } catch (e: java.io.IOException) {
                failure = e.javaClass.simpleName
                close()
            }
        }
        val entry = synchronized(room) { queue.entries.firstOrNull() }
        val receipts = c?.receipts(ackThrough)
        return mapOf("privateGroups" to (c?.privateGroups==true),"groupFiles" to (c?.groupFiles==true),"envelopes" to (c?.envelopes==true),"unsupported" to (c?.unsupported==true),"resumable" to (resume?.installed==true),"acks" to receipts?.second.orEmpty(),"ackThrough" to (receipts?.first ?: 0L),"failure" to failure,"author" to c?.author.orEmpty(),"ready" to (!ended && c?.ready==true),
            "ended" to ended,"mid" to (entry?.let { Hex.toHexString(it.key.bytes) } ?: ""),
            "minor" to (c?.minor?:0), "timer" to (entry?.value?.timer?:0L),
            "parts" to entry?.value?.parts?.map { (id,part) -> mapOf("id" to Hex.toHexString(id.bytes),
                "type" to part.type,"data" to part.data) }.orEmpty(),
            "text" to entry?.value?.text.orEmpty(),"chunks" to (c?.chunks==true)) + entry?.value?.extra.orEmpty()
    }
    @Synchronized fun close() {
        // Retire this writer before a new chat may claim the same slot.
        // Leave the last committed pairing available to the next session.
        resume?.cancelled = true
        ended = true
        synchronized(room) { room.notifyAll() }
        socket?.close()
    }
}
