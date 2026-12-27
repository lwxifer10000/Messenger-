package io.github.nahida4479.ripplo.bridge

import java.io.DataInputStream
import java.net.Socket
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.atomic.AtomicBoolean
import org.bouncycastle.crypto.digests.Blake2bDigest
import org.bouncycastle.crypto.digests.SHA3Digest
import org.bouncycastle.crypto.engines.Salsa20Engine
import org.bouncycastle.crypto.params.*
import org.bouncycastle.util.encoders.Base32
import org.briarproject.bramble.api.Bytes
import org.briarproject.bramble.api.crypto.SecretKey
import org.briarproject.bramble.api.transport.TransportConstants.*
import org.briarproject.bramble.crypto.*
import org.briarproject.bramble.transport.StreamReaderImpl
import org.briarproject.bramble.transport.StreamWriterImpl

/** One-shot Briar pending-contact handshake. Does not grant contact permissions.
 * Adapted from Briar Bramble, GPL-3.0-or-later. See BRAMBLE_NOTICE.md. */
internal class BramblePending {
    private val random = SecureRandom()
    private val local = X25519PrivateKeyParameters(random)
    private val own = local.generatePublicKey().encoded
    private val used = AtomicBoolean()
    val link = "briar://" + encode(byteArrayOf(0) + own)

    fun begin(value: String): Attempt {
        val remote = decode(value)
        require(!remote.contentEquals(own))
        check(used.compareAndSet(false,true))
        val shared = ByteArray(32)
        val alice = Bytes.compare(own,remote) < 0
        val handshake = BrambleHandshake(local,remote)
        val master = try {
            local.generateSecret(X25519PublicKeyParameters(remote,0),shared,0)
            handshake.calculate(null,STATIC_MASTER_KEY_LABEL,shared,
                if (alice) own else remote, if (alice) remote else own)
        } finally { shared.fill(0) }
        return try {
            val label = "org.briarproject.bramble.rendezvous/"
            val key = handshake.calculate(master,label+"RENDEZVOUS_KEY",byteArrayOf(0))
            val source = handshake.calculate(key,label+"KEY_MATERIAL",tor)
            key.fill(0)
            val seeds = ByteArray(64)
            try {
                Salsa20Engine().apply {
                    init(true,ParametersWithIV(KeyParameter(source),ByteArray(8)))
                    processBytes(ByteArray(64),0,64,seeds,0)
                }
                val other = Ed25519PrivateKeyParameters(seeds,if (alice) 32 else 0)
                Attempt(handshake,alice,handshake.calculate(master,PENDING_CONTACT_ROOT_KEY_LABEL),
                    onion(other.generatePublicKey().encoded),seeds.copyOfRange(if(alice) 0 else 32,if(alice) 32 else 64))
            } finally { source.fill(0); seeds.fill(0) }
        } finally { master.fill(0) }
    }

    class Attempt internal constructor(private val handshake: BrambleHandshake,
        private val alice: Boolean, private val root: ByteArray, val host: String, private val seed: ByteArray) : AutoCloseable {
        private val used = AtomicBoolean()
        override fun close() { used.set(true); root.fill(0); seed.fill(0) }
        val localHost = onion(Ed25519PrivateKeyParameters(seed,0).generatePublicKey().encoded)
        fun listen(torService: BrambleTor, live: BrambleLive? = null) {
            check(!used.get())
            val blob = MessageDigest.getInstance("SHA-512").digest(seed)
            try {
                // Expanded Ed25519 service key as required by Tor ADD_ONION.
                blob[0] = (blob[0].toInt() and 248).toByte()
                blob[31] = ((blob[31].toInt() and 63) or 64).toByte()
                java.net.ServerSocket(0,1,java.net.InetAddress.getByName("127.0.0.1")).use { srv ->
                    srv.soTimeout = 1000
                    val address = torService.publishPending(srv.localPort,blob)
                    try {
                        check(address == localHost)
                        val deadline = System.nanoTime() + BrambleOnion.LISTEN_MS * 1_000_000L
                        var incoming: Socket? = null
                        while (incoming == null) {
                            torService.checkSession()
                            check(live?.ended != true && System.nanoTime()<deadline)
                            try { incoming = srv.accept() }
                            catch (_: java.net.SocketTimeoutException) { continue }
                        }
                        incoming.use { socket ->
                            torService.checkSession()
                            live?.attach(socket)
                            socket.soTimeout = 15000
                            verify(socket,System.currentTimeMillis(),true,live)
                        }
                    } finally { torService.removeBriar(address) }
                }
            } finally { blob.fill(0) }
        }

        private fun derive(a: Boolean, period: Long, tag: Boolean): ByteArray {
            val label = if (tag) {
                if (a) ALICE_HANDSHAKE_TAG_LABEL else BOB_HANDSHAKE_TAG_LABEL
            } else if (a) ALICE_HANDSHAKE_HEADER_LABEL else BOB_HANDSHAKE_HEADER_LABEL
            return handshake.calculate(root,label,tor,ByteBuffer.allocate(8).putLong(period).array())
        }

        fun verify(socket: Socket, now: Long, incomingConnection: Boolean = false, live: BrambleLive? = null) {
            check(used.compareAndSet(false,true))
            val period = now / (MAX_CLOCK_DIFFERENCE + 30000L)
            val rng = SecureRandom()
            // Stream zero is safe only because each test uses a new static key.
            val writer = StreamWriterImpl(StreamEncrypterImpl(socket.getOutputStream(),
                XSalsa20Poly1305AuthenticatedCipher(),0,tag(derive(alice,period,true),0),
                ByteArray(STREAM_HEADER_NONCE_LENGTH).also(rng::nextBytes),
                SecretKey(derive(alice,period,false)),SecretKey(ByteArray(32).also(rng::nextBytes))))
            if (!incomingConnection) writer.flush()
            val input = DataInputStream(socket.getInputStream())
            val incoming = ByteArray(TAG_LENGTH).also(input::readFully)
            for (p in period-1..period+1) {
                val key = derive(!alice,p,true)
                val n = (0L..31L).firstOrNull { MessageDigest.isEqual(incoming,tag(key,it)) } ?: continue
                if (incomingConnection) writer.flush()
                val reader = StreamReaderImpl(StreamDecrypterImpl(input,
                    XSalsa20Poly1305AuthenticatedCipher(),n,SecretKey(derive(!alice,p,false))))
                var chat: BrambleChat? = null
                handshake.run(reader,writer) { master,keys ->
                    try {
                        writer.sendEndOfStream()
                        check(reader.read() == -1)
                        if (live != null) {
                            live.attach(socket)
                            chat = BrambleContact(handshake,master,alice,live.key,live.resume)
                                .exchange(socket,keys,System.currentTimeMillis())
                        }
                    } finally {
                        keys.first.bytes.fill(0)
                        keys.second.bytes.fill(0)
                    }
                }
                if (live != null) live.run(checkNotNull(chat))
                return
            }
            error("Unrecognised handshake stream")
        }
    }

    companion object {
        fun tag(key: ByteArray, number: Long): ByteArray {
            val data = ByteBuffer.allocate(10).putShort(PROTOCOL_VERSION.toShort()).putLong(number).array()
            val hash = Blake2bDigest(key,32,null,null)
            hash.update(data,0,data.size)
            return ByteArray(32).also { hash.doFinal(it,0) }.copyOf(TAG_LENGTH)
        }


        private val tor = "org.briarproject.bramble.tor".encodeToByteArray()
        private fun encode(raw: ByteArray) = String(Base32.encode(raw),Charsets.US_ASCII).trimEnd('=').lowercase()
        fun decode(link: String): ByteArray {
            val text = link.removePrefix("briar://")
            require(text.matches(Regex("[a-z2-7]{53}")))
            val raw = Base32.decode(text.uppercase()+"===")
            require(raw.size == 33 && raw[0] == 0.toByte() && encode(raw) == text)
            return raw.copyOfRange(1,33).also { bytes -> require(bytes.any { it != 0.toByte() }) }
        }
        fun onion(pub: ByteArray): String {
            require(pub.size == 32)
            val input = ".onion checksum".encodeToByteArray() + pub + byteArrayOf(3)
            val digest = SHA3Digest(256)
            digest.update(input,0,input.size)
            val checksum = ByteArray(32).also { digest.doFinal(it,0) }
            return encode(pub + checksum.copyOf(2) + byteArrayOf(3))
        }
    }
}
