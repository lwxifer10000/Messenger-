package io.github.nahida4479.ripplo.bridge

import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager
import org.bouncycastle.util.encoders.Hex

/** Explicit out-of-band binding. Never learn pins from the server being authenticated. */
internal class SessionGuard(value: String) {
    val ed = value.substringBefore(':')
    private val digest: ByteArray
    init {
        require(value.matches(Regex("[a-f0-9]{64}:[a-f0-9]{64}")))
        digest = Hex.decode(value.substringAfter(':'))
        require(digest.any { it != 0.toByte() } && ed.any { it != '0' })
    }

    fun verify(cert: X509Certificate) {
        cert.checkValidity()
        if (!MessageDigest.isEqual(digest, MessageDigest.getInstance("SHA-256").digest(cert.encoded))) {
            throw CertificateException("Guard certificate mismatch")
        }
        if (cert.issuerX500Principal != cert.subjectX500Principal) throw CertificateException("Not self-signed")
        cert.verify(cert.publicKey)
    }

    fun configure(c: HttpsURLConnection, node: SessionSwarm.Node) {
        require(node.ed == ed && c.url.host == node.ip && c.url.port == node.port)
        val trust = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>, type: String) =
                throw CertificateException("Server only")
            override fun checkServerTrusted(chain: Array<out X509Certificate>, type: String) {
                if (chain.size != 1) throw CertificateException("Expected pinned leaf")
                verify(chain.single())
            }
            override fun getAcceptedIssuers() = emptyArray<X509Certificate>()
        }
        c.sslSocketFactory = SSLContext.getInstance("TLS").apply {
            init(null, arrayOf(trust), null)
        }.socketFactory
        // The authenticated directory binds this exact endpoint to the pinned node ID.
        c.setHostnameVerifier { host, session ->
            host == node.ip && runCatching {
                verify(session.peerCertificates.single() as X509Certificate)
            }.isSuccess
        }
    }
}
