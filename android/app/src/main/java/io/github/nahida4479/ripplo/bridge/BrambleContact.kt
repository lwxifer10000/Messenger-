package io.github.nahida4479.ripplo.bridge

import java.net.Socket
import java.nio.ByteBuffer
import java.security.SecureRandom
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import org.bouncycastle.util.encoders.Hex
import org.briarproject.bramble.api.Bytes
import org.briarproject.bramble.api.crypto.SecretKey
import org.briarproject.bramble.api.record.Record
import org.briarproject.bramble.api.sync.GroupId
import org.briarproject.bramble.api.transport.TransportConstants.*
import org.briarproject.bramble.crypto.*
import org.briarproject.bramble.record.*
import org.briarproject.bramble.transport.*

// As in Briar ContactExchangeManagerImpl, skip only unknown v1 records.
// Bound work across both sides of CONTACT_INFO on a pending-contact stream.
internal class BrambleContactRecords(input: java.io.InputStream) {
    private val reader = RecordReaderImpl(input)
    private var remaining = 16

    private fun extension(record: Record): Boolean =
        record.protocolVersion.toInt() == 1 && record.recordType.toInt() != 0 && remaining-- > 0

    @Throws(java.io.IOException::class)
    fun info(): ByteArray = reader.readRecord(
        { it.protocolVersion.toInt() == 1 && it.recordType.toInt() == 0 },
        ::extension
    )?.payload ?: throw java.io.EOFException("Missing contact info")

    @Throws(java.io.IOException::class)
    fun finish() {
        reader.readRecord({ false }, ::extension)
    }
}

/** Bramble ContactExchange v1. The peer key proves ownership, not a binding
 * to any existing Messenger identity. Never export Messenger keys or profile. */
internal class BrambleContact(
    private val h: BrambleHandshake, private val master: ByteArray,
    private val alice: Boolean, private val key: Ed25519PrivateKeyParameters,
    private val resume: BrambleResume? = null,
) {
    private val pub = key.generatePublicKey().encoded
    private val name = "Messenger-"+Hex.toHexString(pub).take(10)
    private fun author(n: String,p: ByteArray) = h.calculate(null,"org.briarproject.bramble/AUTHOR_ID",
        byteArrayOf(0,0,0,1),n.encodeToByteArray(),p)
    private fun binding(a: Boolean): ByteArray {
        val side = if(a) "ALICE" else "BOB"
        val nonce = h.calculate(master,"org.briarproject.bramble.contact/${side}_NONCE",byteArrayOf(1))
        val label = "org.briarproject.briar.contact/EXCHANGE".encodeToByteArray()
        return ByteBuffer.allocate(8+label.size+nonce.size)
            .putInt(label.size).put(label).putInt(nonce.size).put(nonce).array()
    }

    fun payload(now: Long): ByteArray {
        val signer = Ed25519Signer()
        signer.init(true,key)
        val message = binding(alice)
        signer.update(message,0,message.size)
        val props = if (alice && resume!=null) mapOf("org.briarproject.bramble.tor" to
            mapOf("onion3" to resume.address)) else emptyMap()
        return BrambleBdf.encode(listOf(1,name,pub),props,signer.generateSignature(),now)
    }

    class Peer(val id: ByteArray,val timestamp: Long,val onion: String)
    fun parse(raw: ByteArray): Peer {
        val body = BrambleBdf.decode(raw)
        require(body.size == 4)
        val author = body[0] as List<*>
        require(author.size == 3 && author[0] == 1L)
        val n = author[1] as String
        val p = author[2] as ByteArray
        require(n.encodeToByteArray().size in 1..50 && p.size == 32 && !p.contentEquals(pub))
        val props = body[1] as Map<*,*>
        for (v in props.values) {
            require(v is Map<*,*> && v.size <= 100)
            require(v.values.all { it is String && it.encodeToByteArray().size in 1..100 })
        }
        val sig = body[2] as ByteArray
        val ts = body[3] as Long
        require(ts >= 1609459200000 && sig.size == 64)
        val signer = Ed25519Signer()
        signer.init(false,Ed25519PublicKeyParameters(p,0))
        val proof = binding(!alice)
        signer.update(proof,0,proof.size)
        check(signer.verifySignature(sig))
        val onion = (props["org.briarproject.bramble.tor"] as? Map<*,*>)?.get("onion3") as? String ?: ""
        require(onion.isEmpty() || BrambleOnion.valid(onion))
        return Peer(author(n,p),ts,onion)
    }

    private fun group(remote: ByteArray, client: String): GroupId {
        val mine = author(name,pub)
        val descriptor = if(Bytes.compare(mine,remote)<0) BrambleBdf.encode(mine,remote)
            else BrambleBdf.encode(remote,mine)
        return GroupId(h.calculate(null,"org.briarproject.bramble/GROUP_ID",byteArrayOf(1),
            client.encodeToByteArray(),ByteArray(4),descriptor))
    }

    fun exchange(socket: Socket, keys: Pair<SecretKey,SecretKey>, now: Long): BrambleChat {
        val input = StreamReaderImpl(StreamDecrypterImpl(socket.getInputStream(),
            XSalsa20Poly1305AuthenticatedCipher(),0,keys.first))
        val output = stream(socket,null,keys.second)
        fun send() {
            val writer = RecordWriterImpl(output)
            writer.writeRecord(Record(1,0,payload(now)))
            writer.flush()
        }
        if (alice) send()
        val records = BrambleContactRecords(input)
        val remote = parse(records.info())
        resume?.checkAuthor(Hex.toHexString(remote.id))
        if (!alice) send()
        output.sendEndOfStream()
        records.finish()
        val period = now / 86430000
        val first = minOf(now,remote.timestamp) / 86430000
        require(first in period-1..period)
        fun rotated(label: String, end: Long): ByteArray {
            var k = h.calculate(master,label,"org.briarproject.bramble.tor".encodeToByteArray())
            for (p in first..end) {
                val next = h.calculate(k,ROTATE_LABEL,ByteBuffer.allocate(8).putLong(p).array())
                k.fill(0)
                k = next
            }
            return k
        }
        fun tag(a: Boolean,p: Long) = BramblePending.tag(
            rotated(if(a) ALICE_TAG_LABEL else BOB_TAG_LABEL,p),0)
        fun header(a: Boolean,p: Long) = SecretKey(
            rotated(if(a) ALICE_HEADER_LABEL else BOB_HEADER_LABEL,p))
        if (resume != null && (alice || remote.onion.isNotEmpty())) {
            resume.install(BrambleResume.State(Hex.toHexString(remote.id),
                group(remote.id,"org.briarproject.bramble.versioning"),group(remote.id,BrambleChat.CLIENT),
                remote.onion,resume.seed,period,1,1,arrayOf(
                    rotated(if(alice) ALICE_TAG_LABEL else BOB_TAG_LABEL,period),
                    header(alice,period).bytes,
                    rotated(if(!alice) ALICE_TAG_LABEL else BOB_TAG_LABEL,period),
                    header(!alice,period).bytes),false))
        }
        val outgoing = stream(socket,tag(alice,period),header(alice,period))
        outgoing.flush()
        val bytes = ByteArray(TAG_LENGTH)
        java.io.DataInputStream(socket.getInputStream()).readFully(bytes)
        val p = (period-1..period+1).first { java.security.MessageDigest.isEqual(bytes,tag(!alice,it)) }
        val incoming = StreamReaderImpl(StreamDecrypterImpl(socket.getInputStream(),
            XSalsa20Poly1305AuthenticatedCipher(),0,header(!alice,p)))
        return BrambleChat(incoming,outgoing,Hex.toHexString(remote.id),
            group(remote.id,"org.briarproject.bramble.versioning"),
            group(remote.id,BrambleChat.CLIENT))
    }

    private fun stream(s: Socket,tag: ByteArray?,header: SecretKey): StreamWriterImpl {
        val rng = SecureRandom()
        return StreamWriterImpl(StreamEncrypterImpl(s.getOutputStream(),XSalsa20Poly1305AuthenticatedCipher(),
            0,tag,ByteArray(STREAM_HEADER_NONCE_LENGTH).also(rng::nextBytes),header,
            SecretKey(ByteArray(32).also(rng::nextBytes))))
    }
}
