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
    @Volatile var chunks=false
        private set
    fun configure(key: Ed25519PrivateKeyParameters, history:List<Map<String,Any>>){
        groups=BrambleGroups(key,author).also { it.restore(history) }
    }
    private val media = BrambleMedia()
    @Volatile var minor = 0
    private val dependencies = ConcurrentHashMap<String,String>()
    private val receivedAcks = ConcurrentHashMap.newKeySet<String>()
    private val factory = MessageFactoryImpl()
    private val reader = SyncRecordReaderImpl(factory,RecordReaderImpl(input))
    private val writer = SyncRecordWriterImpl(factory,RecordWriterImpl(output))
    private val sent = ConcurrentHashMap<MessageId,Message>()
    private val saved = ConcurrentHashMap.newKeySet<MessageId>()
    fun remember(ids: List<String>) {
        require(ids.size <= 2816)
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
        receivedAcks.remove(expected)
        sent[message.id] = message
        writer.writeOffer(Offer(listOf(message.id)))
        writer.flush()
        return expected
    }

    private var revision = -1L
    private var announced = resumed
    val confirmed = ConcurrentHashMap.newKeySet<String>()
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
        writer.flush()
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
            require(data.size in 1..BrambleMedia.LIMIT)
            val bytes=BrambleMedia.descriptor(type)+data
            part=send(group,bytes,stamp)
            headers.add(listOf(Hex.decode(part),type))
        }
        val text: Any=if(value.isEmpty()) Unit else value
        val body=if(ttl==0L) BrambleBdf.encode(0,text,headers) else BrambleBdf.encode(0,text,headers,ttl)
        val id=send(group,body,stamp)
        if(part!=null) dependencies[id]=part
        return id
    }

    @Synchronized fun sendGroup(room:String,kind:String,stamp:Long,text:String):Map<String,Any> {
        check(ready && sent.size<64)
        val (m,event)=checkNotNull(groups).create(room,kind,stamp,text)
        sent[m.id]=m
        writer.writeMessage(m)
        writer.flush()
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
            listOf(BrambleGroups.CLIENT,0,0,active),listOf(BrambleGroups.INVITATIONS,0,0,active),
            listOf(BrambleGroups.SEALED,0,0,active),
            listOf(BrambleGroups.FILES,0,0,active))
        send(versions,BrambleBdf.encode(clients,if(active) 8 else 7))
    }

    fun start() {
        writer.writeVersions(Versions(SyncConstants.SUPPORTED_VERSIONS))
        writer.flush()
        check(reader.hasVersions() && SyncConstants.PROTOCOL_VERSION in reader.readVersions().supportedVersions)
        announce(resumed)
    }

    private fun update(m: Message) {
        val fields = BrambleBdf.decode(m.body)
        require(fields.size == 2)
        val version = fields[1] as Long
        if (version <= revision) return
        val states = fields[0] as List<*>
        val validated = states.map {
            require(it is List<*> && it.size == 4 && it[0] is String && it[1] is Long &&
                it[2] is Long && it[3] is Boolean)
            it
        }
        envelopes=validated.any { it[0]==BrambleGroups.SEALED && it[1]==0L && it[3]==true }
        chunks=validated.any { it[0]==BrambleGroups.FILES && it[1]==0L && it[3]==true }
        val state=validated.singleOrNull { it[0] == CLIENT && it[1] == 0L }
        if (state != null && !announced) { announce(true); announced = true }
        minor = (state?.get(2) as? Long ?: 0L).coerceIn(0L,3L).toInt()
        ready = state?.get(3) == true
        revision = version
    }

    @Synchronized fun ack(id: MessageId, durable: Boolean = true) {
        if (durable) {
            check(saved.size < 2816 || saved.contains(id))
            saved.add(id)
        }
        writer.writeAck(Ack(listOf(id)))
        writer.flush()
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
                    writer.flush()
                }
            }
            reader.hasRequest() -> {
                val ids = reader.readRequest().messageIds.distinct()
                require(ids.size in 1..SyncConstants.MAX_MESSAGE_IDS)
                synchronized(this) {
                    for (id in ids) sent[id]?.let(writer::writeMessage)
                    writer.flush()
                }
            }
            reader.hasAck() -> synchronized(this) {
                for (id in reader.readAck().messageIds) {
                    if (sent.remove(id)?.let { it.groupId!=versions }==true) receivedAcks.add(Hex.toHexString(id.bytes))
                }
                for (id in receivedAcks) {
                    val part = dependencies[id]
                    if (part==null || part in receivedAcks) confirmed.add(id)
                }
            }
            reader.hasMessage() -> {
                val m = reader.readMessage()
                check(m.timestamp in 1..System.currentTimeMillis()+86400000L)
                when (m.groupId) {
                    versions -> { update(m); ack(m.id,false) }
                    group -> {
                        check(announced)
                        // A media record or timed message must not prevent later
                        // plain texts from syncing. Never ACK an unreadable body.
                        val bodies = try { media.receive(m) } catch (e: Exception) {
                            if (e !is IllegalArgumentException && e !is IllegalStateException &&
                                e !is IndexOutOfBoundsException && e !is java.nio.BufferUnderflowException &&
                                e !is ClassCastException && e !is java.nio.charset.CharacterCodingException) throw e
                            unsupported = true
                            return true
                        }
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
                            val batch=try {manager.incoming(m)} catch(e:Exception) {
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

internal class BrambleLive(val slot: String, val key: Ed25519PrivateKeyParameters, val resume: BrambleResume? = null, private val known: List<String> = emptyList(), private val history: List<Map<String,Any>> = emptyList()) {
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
        }) { resume?.negotiated(c.ready,c.minor) }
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
    fun poll(saved: String, rejected:Boolean=false): Map<String,Any> {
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
        val entry = synchronized(room) { queue.entries.firstOrNull() }
        return mapOf("envelopes" to (c?.envelopes==true),"unsupported" to (c?.unsupported==true),"resumable" to (resume?.installed==true),"acks" to c?.confirmed?.toList().orEmpty(),"failure" to failure,"author" to c?.author.orEmpty(),"ready" to (!ended && c?.ready==true),
            "ended" to ended,"mid" to (entry?.let { Hex.toHexString(it.key.bytes) } ?: ""),
            "minor" to (c?.minor?:0), "timer" to (entry?.value?.timer?:0L),
            "parts" to entry?.value?.parts?.map { (id,part) -> mapOf("id" to Hex.toHexString(id.bytes),
                "type" to part.type,"data" to part.data) }.orEmpty(),
            "text" to entry?.value?.text.orEmpty(),"chunks" to (c?.chunks==true)) + entry?.value?.extra.orEmpty()
    }
    @Synchronized fun close() {
        ended = true
        synchronized(room) { room.notifyAll() }
        socket?.close()
    }
}
