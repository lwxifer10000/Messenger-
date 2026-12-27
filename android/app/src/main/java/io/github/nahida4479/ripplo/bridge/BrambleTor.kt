package io.github.nahida4479.ripplo.bridge

import java.io.*
import java.net.*
import java.security.SecureRandom

internal interface BrambleBinding {
    fun bindingId(): Int
}

internal interface BrambleSession : BrambleTor {
    fun current(): Boolean
}

internal interface BrambleSessionProvider {
    fun sessionTor(): BrambleSession
}

internal fun BrambleTor.checkSession() {
    if (this is BrambleSession) check(current()) { "Tor session retired" }
}

internal interface BrambleTor {
    fun publishBriar(port: Int): String
    fun publishPending(port: Int, blob: ByteArray): String
    fun removeBriar(host: String)
    fun briarSocks(): Int
}

/** One isolated, ephemeral onion per verified contact. Never resolve .onion with DNS. */
internal class BrambleOnion(private val controller: BrambleTor) : Closeable {
    private val binding = (controller as? BrambleBinding)?.bindingId()
    private val socks = controller.briarSocks()
    val server = ServerSocket(0,4,InetAddress.getByName("127.0.0.1"))
    val host = try { controller.publishBriar(server.localPort).also { require(valid(it)) } }
        catch (e: Exception) { server.close(); throw e }
    @Synchronized override fun close() {
        if (server.isClosed) return
        try { controller.removeBriar(host) } finally { server.close() }
    }

    fun current() = !server.isClosed && controller.briarSocks() == socks &&
        (controller as? BrambleBinding)?.bindingId() == binding

    fun connect(peer: String): Socket {
        check(current())
        val socket = dial(socks,peer)
        try {
            check(current())
            return socket
        } catch (e: Exception) {
            socket.close()
            throw e
        }
    }

    companion object {
        // Briar TorConstants.EXTRA_CONNECT_TIMEOUT. Leave time on the
        // listening side for the remote service to publish its descriptor.
        const val CONNECT_MS = 120_000
        const val LISTEN_MS = CONNECT_MS + 30_000

        fun valid(host: String) = host.matches(Regex("[a-z2-7]{56}"))
        private class ServiceUnavailable: IOException("Onion service unavailable")

        // ADD_ONION returns before the descriptor reaches the directories.
        // Retry only before handing the stream to the one-shot handshake.
        fun awaitService(port:Int,host:String,live:BrambleLive?,
                         delay:(Long)->Unit=Thread::sleep,current:()->Boolean):Socket {
            val deadline=System.nanoTime() + CONNECT_MS * 1_000_000L
            val waits=longArrayOf(3000,6000,10000,15000,18000,23000,30000)
            var attempt=0
            while(true) {
                check(live?.ended != true && current())
                try {
                    val socket=dial(port,host,80,live,deadline)
                    try {
                        check(live?.ended != true && current())
                        return socket
                    } catch(e:Exception) {
                        socket.close()
                        throw e
                    }
                } catch(e:ServiceUnavailable) {
                    if(attempt==waits.size)throw e
                    val wait=waits[attempt++]
                    if(System.nanoTime()+wait*1000000L>=deadline)throw e
                    var remaining=wait
                    while(remaining>0){
                        check(live?.ended != true)
                        val part=minOf(500L,remaining)
                        delay(part)
                        remaining-=part
                        // Do not wait out a long backoff on a retired circuit.
                        // Bound control-port queries during the wait.
                        if (remaining > 0 && (wait - remaining) % 3000L == 0L) check(current())
                    }
                }
            }
        }

        fun dial(port: Int, host: String, target: Int = 443, live: BrambleLive? = null,
                 deadline: Long? = null): Socket {
            require((target == 443 || target == 80) && valid(host) && port in 1..65535)
            val s = Socket(Proxy.NO_PROXY)
            try {
                // A network handover can close the session while SOCKS is still
                // negotiating. Register the socket before the first blocking call.
                live?.attach(s)
                // Keep the entire rendezvous inside the listener window.
                // Tor may take longer to build the onion circuit than to
                // negotiate with its local SOCKS endpoint.
                fun timeout(limit: Int): Int {
                    if (deadline == null) return limit
                    val left = (deadline - System.nanoTime()) / 1_000_000L
                    if (left <= 0) throw SocketTimeoutException("Rendezvous expired")
                    return minOf(limit.toLong(), left).toInt()
                }
                s.connect(InetSocketAddress("127.0.0.1",port), timeout(2000))
                s.soTimeout = timeout(18000)
                val out = DataOutputStream(s.getOutputStream())
                // SO_TIMEOUT restarts on every read. A fragmented SOCKS reply
                // must still fit inside the original rendezvous deadline.
                var phaseLimit = 18000
                val raw = s.getInputStream()
                val input = DataInputStream(if (deadline == null) raw else object : FilterInputStream(raw) {
                    override fun read(): Int {
                        s.soTimeout = timeout(phaseLimit)
                        return super.read()
                    }
                    override fun read(b: ByteArray, off: Int, len: Int): Int {
                        s.soTimeout = timeout(phaseLimit)
                        return super.read(b, off, len)
                    }
                })
                out.write(byteArrayOf(5,1,2))
                check(input.readUnsignedShort() == 0x0502)
                val token = ByteArray(16).also(SecureRandom()::nextBytes)
                out.write(byteArrayOf(1,16) + token + byteArrayOf(1,65))
                s.soTimeout = timeout(18000)
                check(input.readUnsignedShort() == 0x0100)
                val name = "$host.onion".toByteArray()
                out.write(byteArrayOf(5,1,0,3,name.size.toByte()) + name)
                out.writeShort(target)
                if (deadline != null) phaseLimit = CONNECT_MS
                check(input.readUnsignedByte()==5)
                val code=input.readUnsignedByte()
                check(input.readUnsignedByte()==0)
                // Tor may have the descriptor but fail to reach an introduction
                // or rendezvous point. Retry only before Bramble sends any data.
                // Authentication failures and invalid addresses remain terminal.
                when (code) {
                    // SOCKS 5 may precede the peer listener becoming ready.
                    4, 5, 0xf0, 0xf1, 0xf2, 0xf3, 0xf7 -> throw ServiceUnavailable()
                }
                check(code==0)
                val size = when(input.readUnsignedByte()) {
                    1 -> 4
                    4 -> 16
                    3 -> input.readUnsignedByte()
                    else -> throw IOException("SOCKS address")
                }
                input.readFully(ByteArray(size+2))
                if (deadline != null) s.soTimeout = timeout(CONNECT_MS)
                return s
            } catch (e: Exception) { s.close(); throw e }
        }
    }
}
