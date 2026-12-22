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

/** Initial duplex stream after a signed contact exchange. No Messenger
 * ciphertext, existing conversation history or private profile is bridged. */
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
    private val factory = MessageFactoryImpl()
    private val reader = SyncRecordReaderImpl(factory,RecordReaderImpl(input))
    private val writer = SyncRecordWriterImpl(factory,RecordWriterImpl(output))
    private val sent = ConcurrentHashMap<MessageId,Message>()
    private var revision = 0L
    private var announced = resumed
    val confirmed = ConcurrentHashMap.newKeySet<String>()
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

    private fun announce(active: Boolean) {
        send(versions,BrambleBdf.encode(listOf(listOf(CLIENT,0,0,active)),if(active) 2 else 1))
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
        val state = states.map {
            require(it is List<*> && it.size == 4 && it[0] is String && it[1] is Long &&
                it[2] is Long && it[3] is Boolean)
            it
        }.singleOrNull { it[0] == CLIENT && it[1] == 0L }
        if (state != null && !announced) { announce(true); announced = true }
        ready = state?.get(3) == true
        revision = version
    }

    @Synchronized fun ack(id: MessageId) {
        writer.writeAck(Ack(listOf(id)))
        writer.flush()
    }

    fun next(save: (MessageId,String) -> Unit): Boolean {
        if (reader.eof()) return false
        when {
            reader.hasPriority() -> reader.readPriority()
            reader.hasOffer() -> {
                val ids = reader.readOffer().messageIds.toList()
                require(ids.size in 1..128)
                synchronized(this) { writer.writeRequest(Request(ids)); writer.flush() }
            }
            reader.hasRequest() -> {
                val ids = reader.readRequest().messageIds
                require(ids.size in 1..128)
                synchronized(this) {
                    for (id in ids) sent[id]?.let(writer::writeMessage)
                    writer.flush()
                }
            }
            reader.hasAck() -> for (id in reader.readAck().messageIds) {
                if (sent.remove(id)?.groupId == group) confirmed.add(Hex.toHexString(id.bytes))
            }
            reader.hasMessage() -> {
                val m = reader.readMessage()
                check(m.timestamp in 1..System.currentTimeMillis()+86400000L)
                when (m.groupId) {
                    versions -> { update(m); ack(m.id) }
                    group -> { check(announced); save(m.id,text(m.body)) }
                    else -> Unit // Unsupported groups are never acknowledged.
                }
            }
            else -> error("Unexpected BSP record")
        }
        return true
    }
}

internal class BrambleLive(val slot: String, val key: Ed25519PrivateKeyParameters, val resume: BrambleResume? = null) {
    @Volatile var failure = ""
    @Volatile private var last = System.nanoTime()
    fun recent() = System.nanoTime()-last < 30000000000L
    @Volatile private var socket: Socket? = null
    @Volatile private var chat: BrambleChat? = null
    @Volatile var ended = false
        private set
    private val queue = linkedMapOf<MessageId,String>()
    @Synchronized fun attach(s: Socket) { check(!ended); socket = s; s.soTimeout = 90000 }
    fun run(c: BrambleChat) {
        check(!ended)
        c.start()
        resume?.accepted()
        socket?.soTimeout = 90000
        chat = c
        while (!ended && c.next { id,text ->
            synchronized(queue) {
                check(queue.size < 32 || id in queue)
                queue.putIfAbsent(id,text)
            }
        }) { resume?.negotiated(c.ready) }
    }
    fun submit(text: String,stamp: Long = 0): String { check(!ended); return checkNotNull(chat).submit(text,stamp) }
    fun poll(saved: String): Map<String,Any> {
        last = System.nanoTime()
        val c = chat
        if (saved.isNotEmpty()) {
            require(saved.matches(Regex("[0-9a-f]{64}")))
            val id = MessageId(Hex.decode(saved))
            if (synchronized(queue) { queue.remove(id) } != null && !ended) checkNotNull(c).ack(id)
        }
        val entry = synchronized(queue) { queue.entries.firstOrNull() }
        return mapOf("resumable" to (resume?.installed==true),"acks" to c?.confirmed?.toList().orEmpty(),"failure" to failure,"author" to c?.author.orEmpty(),"ready" to (!ended && c?.ready==true),
            "ended" to ended,"mid" to (entry?.let { Hex.toHexString(it.key.bytes) } ?: ""),
            "text" to entry?.value.orEmpty())
    }
    @Synchronized fun close() { ended = true; socket?.close() }
}
