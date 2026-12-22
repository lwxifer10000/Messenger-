package io.github.nahida4479.ripplo.bridge

import java.io.*
import java.net.*
import java.security.SecureRandom

internal interface BrambleTor {
    fun publishBriar(port: Int): String
    fun publishPending(port: Int, blob: ByteArray): String
    fun removeBriar(host: String)
    fun briarSocks(): Int
}

/** One isolated, ephemeral onion per verified contact. Never resolve .onion with DNS. */
internal class BrambleOnion(private val controller: BrambleTor) : Closeable {
    val server = ServerSocket(0,4,InetAddress.getByName("127.0.0.1"))
    val host = try { controller.publishBriar(server.localPort).also { require(valid(it)) } }
        catch (e: Exception) { server.close(); throw e }
    @Synchronized override fun close() {
        if (server.isClosed) return
        try { controller.removeBriar(host) } finally { server.close() }
    }

    fun connect(peer: String): Socket {
        check(!server.isClosed)
        return dial(controller.briarSocks(),peer)
    }

    companion object {
        fun valid(host: String) = host.matches(Regex("[a-z2-7]{56}"))
        fun dial(port: Int, host: String, target: Int = 443): Socket {
            require((target == 443 || target == 80) && valid(host) && port in 1..65535)
            val s = Socket(Proxy.NO_PROXY)
            try {
                s.connect(InetSocketAddress("127.0.0.1",port),2000)
                s.soTimeout = 18000
                val out = DataOutputStream(s.getOutputStream())
                val input = DataInputStream(s.getInputStream())
                out.write(byteArrayOf(5,1,2))
                check(input.readUnsignedShort() == 0x0502)
                val token = ByteArray(16).also(SecureRandom()::nextBytes)
                out.write(byteArrayOf(1,16) + token + byteArrayOf(1,65))
                check(input.readUnsignedShort() == 0x0100)
                val name = "$host.onion".toByteArray()
                out.write(byteArrayOf(5,1,0,3,name.size.toByte()) + name)
                out.writeShort(target)
                check(input.readUnsignedShort()==0x0500 && input.readUnsignedByte()==0)
                val size = when(input.readUnsignedByte()) {
                    1 -> 4
                    4 -> 16
                    3 -> input.readUnsignedByte()
                    else -> throw IOException("SOCKS address")
                }
                input.readFully(ByteArray(size+2))
                return s
            } catch (e: Exception) { s.close(); throw e }
        }
    }
}
