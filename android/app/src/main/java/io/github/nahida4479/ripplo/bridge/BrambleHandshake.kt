package io.github.nahida4479.ripplo.bridge

import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import org.bouncycastle.crypto.digests.Blake2bDigest
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import org.briarproject.bramble.api.Bytes
import org.briarproject.bramble.api.crypto.SecretKey
import org.briarproject.bramble.api.record.Record
import org.briarproject.bramble.record.RecordReaderImpl
import org.briarproject.bramble.record.RecordWriterImpl

/** Adapted from Briar HandshakeManagerImpl, HandshakeCryptoImpl and
 * CryptoComponentImpl. GPL-3.0-or-later, see BRAMBLE_NOTICE.md.
 * Only v0.1. The enclosing transport is Messenger mutual TLS. */
internal class BrambleHandshake(
    private val local: X25519PrivateKeyParameters,
    private val remote: ByteArray,
) {
    private val own = local.generatePublicKey().encoded
    private val alice = Bytes.compare(own,remote) < 0
    init { require(remote.size == 32 && !remote.contentEquals(own)) }

    internal fun calculate(key: ByteArray?, label: String, vararg fields: ByteArray) =
        Companion.calculate(key,label,*fields)

    companion object {
    internal fun calculate(key: ByteArray?, label: String, vararg fields: ByteArray): ByteArray {
        val hash = if (key == null) Blake2bDigest(256) else Blake2bDigest(key,32,null,null)
        for (field in listOf(label.toByteArray(), *fields)) {
            hash.update(ByteBuffer.allocate(4).putInt(field.size).array(),0,4)
            hash.update(field,0,field.size)
        }
        return ByteArray(32).also { hash.doFinal(it,0) }
    }

    }

    private fun master(ephemeral: X25519PrivateKeyParameters, other: ByteArray): ByteArray {
        val shared = Array(3) { ByteArray(32) }
        try {
            val pub = X25519PublicKeyParameters(other,0)
            ephemeral.generateSecret(pub,shared[0],0)
            local.generateSecret(pub,shared[if (alice) 1 else 2],0)
            ephemeral.generateSecret(X25519PublicKeyParameters(remote,0),shared[if (alice) 2 else 1],0)
            val mine = ephemeral.generatePublicKey().encoded
            return calculate(null,"org.briarproject.bramble.handshake/MASTER_KEY_0_1",*shared,
                if (alice) own else remote, if (alice) remote else own,
                if (alice) mine else other, if (alice) other else mine)
        } finally { shared.forEach { it.fill(0) } }
    }

    fun run(input: InputStream, output: OutputStream, completed: ((ByteArray,Pair<SecretKey,SecretKey>) -> Unit)? = null): Pair<SecretKey,SecretKey> {
        val reader = RecordReaderImpl(input)
        val writer = RecordWriterImpl(output)
        fun send(type: Byte, bytes: ByteArray) {
            writer.writeRecord(Record(0,type,bytes))
            writer.flush()
        }
        fun read(type: Byte, length: Int): ByteArray {
            val r = reader.readRecord()
            require(r.protocolVersion == 0.toByte() && r.recordType == type && r.payload.size == length)
            return r.payload
        }
        val ephemeral = X25519PrivateKeyParameters(SecureRandom())
        fun hello() {
            send(2,byteArrayOf(1))
            send(0,ephemeral.generatePublicKey().encoded)
        }
        if (alice) hello()
        require(read(2,1)[0] == 1.toByte())
        val other = read(0,32)
        if (!alice) hello()
        val key = master(ephemeral,other)
        try {
            fun side(a: Boolean) = if (a) "ALICE" else "BOB"
            fun proof(a: Boolean) = calculate(key,"org.briarproject.bramble.handshake/${side(a)}_PROOF")
            if (alice) send(1,proof(true))
            check(MessageDigest.isEqual(read(1,32),proof(!alice)))
            if (!alice) send(1,proof(false))
            fun header(a: Boolean) = SecretKey(calculate(key,
                "org.briarproject.bramble.contact/${side(a)}_HEADER_KEY",byteArrayOf(1)))
            val keys = header(!alice) to header(alice)
            completed?.invoke(key,keys)
            return keys
        } finally { key.fill(0) }
    }
}
