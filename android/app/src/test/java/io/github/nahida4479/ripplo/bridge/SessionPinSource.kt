package io.github.nahida4479.ripplo.bridge

import android.util.AtomicFile
import java.io.File
import java.net.URI
import javax.net.ssl.HttpsURLConnection
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import org.bouncycastle.util.encoders.Hex

/** Manual fingerprint or opt-in signed rotation document. The fragment is
 * the expected node identity, never an identity supplied by the download. */
internal class SessionPinSource(value: String, private val root: File) {
    private val fixed = if (value.startsWith("https://")) null else SessionGuard(value)
    private val node = value.substringAfterLast('#')
    private val url = if (fixed != null) null else URI(value.substringBefore('#')).also {
        require(value.length <= 512 && value.count { c -> c == '#' } == 1)
        require(node.matches(Regex("[0-9a-f]{64}")) && node.any { c -> c != '0' })
        require(it.scheme == "https" && it.port in listOf(-1,443) && it.host != null &&
            it.host.matches(Regex("[a-zA-Z0-9.-]+[.][a-zA-Z]{2,63}")) &&
            it.userInfo == null && it.query == null && it.fragment == null)
    }.toURL()
    private var next = 0L
    private var retry = 0L
    private var cached: Proof? = null

    class Proof(val issued: Long, val expires: Long, val guard: SessionGuard)

    fun verify(raw: ByteArray): Proof {
        require(raw.size in 1..512 && raw.all { it.toInt() in 32..126 || it.toInt() == 10 })
        val lines = raw.decodeToString().split('\n')
        require(lines.size == 6 && lines[0] == "Messenger-Session-TLS-v1" && lines[5].isEmpty())
        val body = lines.take(4).joinToString("\n",postfix="\n").encodeToByteArray()
        require(lines[4].matches(Regex("[0-9a-f]{128}")))
        val signer = Ed25519Signer()
        signer.init(false,Ed25519PublicKeyParameters(Hex.decode(node),0))
        signer.update(body,0,body.size)
        check(signer.verifySignature(Hex.decode(lines[4])))
        val issued = lines[1].toLong()
        val expires = lines[2].toLong()
        require(issued in 1..9999999999L && expires in issued+1..issued+86400)
        return Proof(issued,expires,SessionGuard(lines[3]).also { require(it.ed == node) })
    }

    private fun fetch(): ByteArray {
        val c = requireNotNull(url).openConnection() as HttpsURLConnection
        try {
            c.connectTimeout = 4000
            c.readTimeout = 5000
            c.instanceFollowRedirects = false
            c.useCaches = false
            c.setRequestProperty("Accept-Encoding","identity")
            check(c.responseCode == 200 && c.contentLength <= 512)
            return c.inputStream.use { input ->
                val data = ByteArray(513)
                var n = 0
                while (n < data.size) {
                    val count = input.read(data,n,data.size-n)
                    if (count < 0) break
                    n += count
                }
                check(n in 1..512)
                data.copyOf(n)
            }
        } finally { c.disconnect() }
    }

    @Synchronized fun current(): SessionGuard {
        fixed?.let { return it }
        val tick = android.os.SystemClock.elapsedRealtime()
        val now = System.currentTimeMillis()/1000
        cached?.let { if (tick < next && now >= it.issued && now < it.expires) return it.guard }
        check(tick >= retry)
        retry = tick + 60000
        val raw = fetch()
        val proof = verify(raw)
        synchronized(lock) {
            val file = AtomicFile(File(root,"guard-$node.proof"))
            val prior = if (file.baseFile.exists()) file.readFully() else null
            validate(proof,System.currentTimeMillis()/1000,prior?.let(::verify),prior.contentEquals(raw))
            if (!prior.contentEquals(raw)) {
                val stream = file.startWrite()
                try { stream.write(raw); file.finishWrite(stream) }
                catch (e: Exception) { file.failWrite(stream); throw e }
            }
        }
        next = tick + 900000
        cached = proof
        return proof.guard
    }

    companion object {
        private val lock = Any()
        fun validate(proof: Proof, now: Long, previous: Proof?, identical: Boolean) {
            check(now >= proof.issued && now < proof.expires)
            check(previous == null || proof.issued > previous.issued || identical)
        }
    }
}
