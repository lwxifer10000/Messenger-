package io.github.nahida4479.ripplo.bridge

import java.io.*
import java.net.*
import java.security.*
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.ConcurrentHashMap
import javax.net.ssl.*
import org.bouncycastle.util.encoders.Hex
import org.briarproject.bramble.api.crypto.SecretKey
import org.briarproject.bramble.api.sync.GroupId

/** Messenger-to-Messenger only. Pinned mutual TLS replaces discovery and supplies
 * fresh one-stream BSP keys. No listener until both sides opt in. */
internal class BrambleLan(entry: KeyStore.PrivateKeyEntry, val peer: String, private val address: InetAddress, bindAddress: InetAddress?) : Closeable {
    constructor(entry: KeyStore.PrivateKeyEntry, peer: String, ip: String) : this(entry, peer, localAddress(ip), null)
    init { require(address.isSiteLocalAddress || (address.isLoopbackAddress && address == bindAddress)) }
    private val random = SecureRandom()
    private val own = pin(entry.certificate as X509Certificate)
    private val sockets = ConcurrentHashMap.newKeySet<Socket>()
    @Volatile private var closed = false
    private val tls = SSLContext.getInstance("TLSv1.3").apply {
        require(peer != own && peer.matches(Regex("[a-f0-9]{64}")))
        val manager = object : X509ExtendedKeyManager() {
            override fun getClientAliases(t: String?, i: Array<out Principal>?) = arrayOf("bsp")
            override fun getServerAliases(t: String?, i: Array<out Principal>?) = arrayOf("bsp")
            override fun chooseClientAlias(t: Array<out String>?, i: Array<out Principal>?, s: Socket?) = "bsp"
            override fun chooseServerAlias(t: String?, i: Array<out Principal>?, s: Socket?) = if (t=="EC") "bsp" else null
            override fun getCertificateChain(alias: String?) = arrayOf(entry.certificate as X509Certificate)
            override fun getPrivateKey(alias: String?) = entry.privateKey
        }
        init(arrayOf(manager), arrayOf(PeerTrust(peer)), random)
    }
    private val server = (tls.serverSocketFactory.createServerSocket() as SSLServerSocket).apply {
        try {
            enabledProtocols = arrayOf("TLSv1.3")
            needClientAuth = true
            bind(InetSocketAddress(bindAddress,port(own)), 4)
        } catch (e: Exception) { close(); throw e }
    }

    private fun exchange(socket: SSLSocket, send: ByteArray?, save: (ByteArray) -> Boolean) {
        socket.use {
            sockets.add(socket)
            try {
                check(!closed)
                if (send != null) socket.connect(InetSocketAddress(address,port(peer)), 3000)
                require(socket.inetAddress == address)
                socket.enabledProtocols = arrayOf("TLSv1.3")
                socket.soTimeout = 8000
                socket.startHandshake()
                PeerTrust(peer).verify(socket.session.peerCertificates.first() as X509Certificate)
                val input = DataInputStream(socket.inputStream)
                val output = socket.outputStream
                val material = ByteArray(96)
                try {
                    if (send != null) {
                        random.nextBytes(material)
                        output.write(material)
                        output.flush()
                    } else input.readFully(material)
                    val a = BrambleExchange.Direction(0, SecretKey(material.copyOfRange(0,32)))
                    val b = BrambleExchange.Direction(0, SecretKey(material.copyOfRange(32,64)))
                    val group = GroupId(material.copyOfRange(64,96))
                    if (send != null) {
                        BrambleExchange(input,output,group,b,a).offer(send,System.currentTimeMillis())
                    } else {
                        BrambleExchange(input,output,group,a,b).receive({ false }) { _, frame -> save(frame) }
                    }
                } finally { material.fill(0) }
            } finally { sockets.remove(socket) }
        }
    }

    fun send(bytes: ByteArray) = exchange(tls.socketFactory.createSocket() as SSLSocket, bytes) { false }
    fun accept(save: (ByteArray) -> Boolean) = exchange(server.accept() as SSLSocket, null, save)

    override fun close() {
        closed = true
        server.close()
        sockets.forEach { it.close() }
    }

    class PeerTrust(private val expected: String) : X509TrustManager {
        fun verify(cert: X509Certificate) {
            cert.checkValidity()
            if (pin(cert) != expected) throw CertificateException("peer mismatch")
        }
        override fun checkClientTrusted(chain: Array<out X509Certificate>, type: String) = verify(chain.first())
        override fun checkServerTrusted(chain: Array<out X509Certificate>, type: String) = verify(chain.first())
        override fun getAcceptedIssuers() = emptyArray<X509Certificate>()
    }

    companion object {
        fun pin(cert: X509Certificate): String =
            Hex.toHexString(MessageDigest.getInstance("SHA-256").digest(cert.publicKey.encoded))
        private fun port(pin: String) = 30000 + pin.take(4).toInt(16) % 30000
        fun localAddress(ip: String): InetAddress {
            val parts = ip.split('.')
            require(parts.size == 4 && parts.all { it.toIntOrNull() in 0..255 && it.toInt().toString() == it })
            return InetAddress.getByAddress(parts.map { it.toInt().toByte() }.toByteArray()).also {
                require(it.isSiteLocalAddress)
            }
        }
    }
}
