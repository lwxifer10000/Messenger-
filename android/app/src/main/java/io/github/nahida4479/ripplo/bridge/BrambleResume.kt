package io.github.nahida4479.ripplo.bridge

import android.util.AtomicFile
import java.io.*
import java.net.*
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.util.encoders.Hex
import org.briarproject.bramble.api.crypto.SecretKey
import org.briarproject.bramble.api.sync.GroupId
import org.briarproject.bramble.api.transport.TransportConstants.*
import org.briarproject.bramble.crypto.*
import org.briarproject.bramble.transport.*

/** Only the current transport keys, never the handshake master key.
 * One writer per slot. Both counters must survive process death. */
internal class BrambleResume(
    val slot: String, private val expected: String, private val load: () -> ByteArray?,
    private val store: (ByteArray) -> Unit,
) {
    class State(val author: String, val versions: GroupId, val messages: GroupId,
        val onion: String, val seed: ByteArray, var period: Long,
        var outgoing: Long, var incoming: Long, val keys: Array<ByteArray>, var ready: Boolean, var minor: Int=0, var privateGroups: Boolean=false,
        var revision: Long = -1)
    @Volatile private var state: State? = null
    private var last: ByteArray? = null
    private var pendingNumber = -1L
    val installed get() = state != null
    val seed = ByteArray(32).also(SecureRandom()::nextBytes)
    val address get() = BramblePending.onion(Ed25519PrivateKeyParameters(seed,0).generatePublicKey().encoded)

    @Volatile var cancelled = false
    fun checkAuthor(id: String) = require(expected.isEmpty() || expected == id)

    fun install(s: State) {
        checkAuthor(s.author)
        synchronized(lock) {
            check(!cancelled)
            last = load()
            if (last != null) require(decode(last!!).author == s.author)
            // The UI can poll concurrently. Publish resumability only after
            // the encrypted store has completed its write and read-back.
            commit(s)
            state = s
        }
    }

    private fun commit(s: State) = synchronized(lock) {
        check(!cancelled && last.contentEquals(load())) { "Stale connection" }
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).use { out ->
            out.writeInt(1)
            out.writeUTF(s.author)
            out.write(s.versions.bytes)
            out.write(s.messages.bytes)
            out.writeUTF(s.onion)
            out.write(s.seed)
            out.writeLong(s.period)
            out.writeLong(s.outgoing)
            out.writeLong(s.incoming)
            s.keys.forEach { out.write(it) }
            out.writeBoolean(s.ready)
            out.writeByte(s.minor)
            out.writeBoolean(s.privateGroups)
            out.writeLong(s.revision)
        }
        val data = bytes.toByteArray()
        check(!cancelled)
        store(data)
        last = data
    }

    private fun decode(raw: ByteArray): State = DataInputStream(raw.inputStream()).use { input ->
        fun bytes() = ByteArray(32).also(input::readFully)
        require(input.readInt()==1)
        State(input.readUTF(),GroupId(bytes()),GroupId(bytes()),input.readUTF(),bytes(),
            input.readLong(),input.readLong(),input.readLong(),Array(4){bytes()},input.readBoolean()).also {
            require(input.available() in listOf(0, 1, 2, 10))
            if(input.available() > 0) it.minor=input.readUnsignedByte().also { n -> require(n in 0..3) }
            // Earlier sessions have no group capability bit. Keep their
            // history and wait for an explicit announcement before sending.
            if(input.available()>0) it.privateGroups=input.readUnsignedByte().also { n -> require(n in 0..1) }==1
            if (input.available() == 8) it.revision = input.readLong().also { n -> require(n >= -1L) }
            check(input.available()==0 && it.incoming>=0 && it.outgoing>=0)
        }
    }

    fun restore(): State = synchronized(lock) {
        // Serialize AtomicFile reads with replacement and deletion.
        check(!cancelled)
        val raw = checkNotNull(load()) { "Pairing required" }
        val s = decode(raw)
        require(expected == s.author && expected.isNotEmpty())
        check(!cancelled)
        last = raw
        state = s
        s
    }

    fun accepted() {
        val s = state ?: return
        if (pendingNumber >= 0) {
            s.incoming = pendingNumber+1
            commit(s)
            pendingNumber = -1
        }
    }

    fun bindNegotiation(chat: BrambleChat) {
        val s = state ?: return
        check(chat.author == s.author)
        chat.restoreNegotiation(s.minor, s.privateGroups, s.revision) { revision, ready, minor, groups ->
            // Persist even a revision-only change. Otherwise a delayed older
            // announcement can roll back group availability on the next stream.
            val previous = s.revision
            val oldReady = s.ready
            val oldMinor = s.minor
            val oldGroups = s.privateGroups
            s.revision = revision
            s.ready = ready
            s.minor = minor
            s.privateGroups = groups
            try {
                commit(s)
            } catch (e: Exception) {
                s.revision = previous
                s.ready = oldReady
                s.minor = oldMinor
                s.privateGroups = oldGroups
                throw e
            }
        }
    }

    // A disconnected or unrelated visitor must not consume the listener.
    // Only this pre-session failure is retryable, before reserving a writer.
    private class UnmatchedStream : IOException("No matching incoming stream")

    fun open(socket: Socket, now: Long, incomingConnection: Boolean): BrambleChat {
        val s = checkNotNull(state)
        val period = now / (MAX_CLOCK_DIFFERENCE+30000L)
        check(period-s.period in 0..3650)
        while (period > s.period) {
            s.period++
            val time = ByteBuffer.allocate(8).putLong(s.period).array()
            for (i in s.keys.indices) {
                val old = s.keys[i]
                s.keys[i] = BrambleHandshake.calculate(old,ROTATE_LABEL,time)
                old.fill(0)
            }
            s.incoming = 0
            s.outgoing = 0
        }
        val n = s.outgoing
        require(n in 0..0xffffffffL)
        val rng = SecureRandom()
        fun start(): StreamWriterImpl {
            s.outgoing++
            commit(s) // Reserve before writing even a single byte of this stream.
            return StreamWriterImpl(StreamEncrypterImpl(socket.getOutputStream(),
                XSalsa20Poly1305AuthenticatedCipher(),n,BramblePending.tag(s.keys[0],n),
                ByteArray(STREAM_HEADER_NONCE_LENGTH).also(rng::nextBytes), SecretKey(s.keys[1].clone()),
                SecretKey(ByteArray(32).also(rng::nextBytes)))).also { it.flush() }
        }
        val writer = if (incomingConnection) null else start()
        val tag = ByteArray(TAG_LENGTH)
        try {
            DataInputStream(socket.getInputStream()).readFully(tag)
        } catch (e: IOException) {
            if (!incomingConnection) throw e
            throw UnmatchedStream()
        }
        val number = (s.incoming..minOf(0xffffffffL,s.incoming+31)).firstOrNull {
            MessageDigest.isEqual(tag,BramblePending.tag(s.keys[2],it))
        } ?: throw UnmatchedStream()
        pendingNumber = number
        val reader = StreamReaderImpl(StreamDecrypterImpl(socket.getInputStream(),
            XSalsa20Poly1305AuthenticatedCipher(),number,SecretKey(s.keys[3].clone())))
        return BrambleChat(reader,writer ?: start(),s.author,s.versions,s.messages,s.ready).also { it.minor=s.minor; it.privateGroups=s.privateGroups }
    }

    fun connect(tor: BrambleTor, live: BrambleLive) {
        val s = restore()
        fun session(socket: Socket, incoming: Boolean) {
            socket.use {
                tor.checkSession()
                live.attach(socket)
                socket.soTimeout = 15000
                live.run(open(socket,System.currentTimeMillis(),incoming))
            }
        }
        if (s.onion.isNotEmpty()) {
            require(BrambleOnion.valid(s.onion))
            val port=tor.briarSocks()
            session(BrambleOnion.awaitService(port,s.onion,live) {
                live.recent() && tor.briarSocks()==port
            },false)
            return
        }
        val blob = MessageDigest.getInstance("SHA-512").digest(s.seed)
        try {
            blob[0] = (blob[0].toInt() and 248).toByte()
            blob[31] = ((blob[31].toInt() and 63) or 64).toByte()
            ServerSocket(0,1,InetAddress.getByName("127.0.0.1")).use { srv ->
                srv.soTimeout = 1000
                val host = tor.publishPending(srv.localPort,blob)
                try {
                    check(host == BramblePending.onion(Ed25519PrivateKeyParameters(s.seed,0).generatePublicKey().encoded))
                    var rejected = 0
                    while (!cancelled && !live.ended && live.recent()) {
                        tor.checkSession()
                        val socket = try { srv.accept() } catch (_: SocketTimeoutException) { continue }
                        try {
                            session(socket,true)
                            break
                        } catch (e: UnmatchedStream) {
                            if (++rejected >= 4) throw e
                        }
                    }
                } finally { tor.removeBriar(host) }
            }
        } finally { blob.fill(0) }
    }

    companion object {
        private val lock = Any()
        fun file(root: File,slot: String) = AtomicFile(File(root,"briar-resume-$slot.bin"))
        fun forget(root: File,slot: String) = synchronized(lock) { file(root,slot).delete() }
        fun encrypted(root: File,slot: String,expected: String): BrambleResume {
            val f = file(root,slot)
            fun crypt(data: ByteArray, encrypt: Boolean): ByteArray {
                val secret = RouteIdentity.resumeKey(root,slot)
                try {
                    val key = SecretKeySpec(secret,"AES")
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    if (encrypt) cipher.init(Cipher.ENCRYPT_MODE,key)
                    else cipher.init(Cipher.DECRYPT_MODE,key,GCMParameterSpec(128,data,0,12))
                    cipher.updateAAD("briar-resume-v1/$slot".encodeToByteArray())
                    return if (encrypt) cipher.iv + cipher.doFinal(data)
                        else cipher.doFinal(data,12,data.size-12)
                } finally { secret.fill(0) }
            }
            return BrambleResume(slot,expected,{
                if (f.baseFile.exists()) crypt(f.readFully(),false) else null
            },{ data ->
                val sealed = crypt(data,true)
                RouteIdentity.write(f,sealed)
                check(sealed.contentEquals(f.readFully()))
            })
        }
    }
}
