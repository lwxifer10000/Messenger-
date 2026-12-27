package io.github.nahida4479.ripplo.bridge

import java.io.File
import java.net.InetAddress
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class PeerRoutesTest {
    @Test fun directoryRequiresIndependentVotesAndMatchingKey() {
        val list = JSONArray()
        repeat(7) { i ->
            val key = (i+1).toString().repeat(64)
            list.put(JSONObject().put("public_ip","192.0.2.${i+1}").put("storage_port",1234)
                .put("pubkey_ed25519",key).put("pubkey_x25519",key))
        }
        val copy = JSONArray(list.toString())
        copy.getJSONObject(0).put("public_ip","127.0.0.1")
        assertEquals(6, SessionDirectory.consensus(listOf(list,copy)) { it }.size)
        assertThrows(IllegalStateException::class.java) { SessionDirectory.consensus(listOf(list)) { it } }
        assertThrows(IllegalStateException::class.java) { SessionDirectory.consensus(listOf(list,copy)) { "wrong" } }
        for (addr in listOf("localhost","127.0.0.1","1.1.1.1","192.168.01.2","::1")) {
            assertThrows(IllegalArgumentException::class.java) { BrambleLan.localAddress(addr) }
        }
    }

    private fun identity(): KeyStore.PrivateKeyEntry {
        val dir = java.nio.file.Files.createTempDirectory("messenger-tls").toFile()
        val file = File(dir,"test.p12")
        val password = "test-only"
        try {
            val process = ProcessBuilder(File(System.getProperty("java.home"),"bin/keytool").path,
                "-genkeypair","-alias","test","-keyalg","EC","-groupname","secp256r1",
                "-storetype","PKCS12","-keystore",file.path,"-storepass",password,
                "-dname","CN=localhost","-validity","1").redirectErrorStream(true).start()
            check(process.waitFor(20,TimeUnit.SECONDS) && process.exitValue()==0)
            val ks = KeyStore.getInstance("PKCS12")
            file.inputStream().use { ks.load(it,password.toCharArray()) }
            return ks.getEntry("test",KeyStore.PasswordProtection(password.toCharArray())) as KeyStore.PrivateKeyEntry
        } finally { file.delete(); dir.delete() }
    }

    @Test fun twoMutualTlsPeers() {
        val a = identity()
        val b = identity()
        fun pin(entry: KeyStore.PrivateKeyEntry) = BrambleLan.pin(entry.certificate as X509Certificate)
        assertThrows(java.security.cert.CertificateException::class.java) {
            BrambleLan.PeerTrust(pin(a)).verify(b.certificate as X509Certificate)
        }
        val cert = a.certificate as X509Certificate
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(cert.encoded)
        val guard = SessionGuard("a".repeat(64)+":"+org.bouncycastle.util.encoders.Hex.toHexString(digest))
        guard.verify(cert)
        assertThrows(java.security.cert.CertificateException::class.java) {
            guard.verify(b.certificate as X509Certificate)
        }
        assertThrows(IllegalArgumentException::class.java) { SessionGuard("bad") }
        val ka = org.bouncycastle.crypto.params.X25519PrivateKeyParameters(java.security.SecureRandom())
        val kb = org.bouncycastle.crypto.params.X25519PrivateKeyParameters(java.security.SecureRandom())
        val ha = BrambleHandshake(ka,kb.generatePublicKey().encoded)
        val hb = BrambleHandshake(kb,ka.generatePublicKey().encoded)
        assertThrows(IllegalArgumentException::class.java) {
            ha.run(byteArrayOf(0,2,0,1,0).inputStream(),java.io.ByteArrayOutputStream())
        }
        val pool = Executors.newSingleThreadExecutor()
        try {
            val ip = InetAddress.getLoopbackAddress()
            BrambleLan(a,pin(b),ip,ip,ha).use { left ->
                BrambleLan(b,pin(a),ip,ip,hb).use { right ->
                    repeat(4) { i ->
                        val frame = byteArrayOf(1,i.toByte(),3)
                        val src = if (i%2==0) left else right
                        val dst = if (i%2==0) right else left
                        val future = pool.submit<Boolean> {
                            var ok = false
                            dst.accept { ok = it.contentEquals(frame); ok }
                            ok
                        }
                        src.send(frame)
                        assertTrue(future.get(10,TimeUnit.SECONDS))
                    }
                }
            }
        } finally { pool.shutdownNow() }
    }

    @Test fun brambleOverLoopbackSocksTunnel() {
        val ip = InetAddress.getByName("127.0.0.1")
        val pool = Executors.newCachedThreadPool()
        val a = identity()
        val b = identity()
        fun key() = org.bouncycastle.crypto.params.X25519PrivateKeyParameters(java.security.SecureRandom())
        val ka = key()
        val kb = key()
        val removed = mutableSetOf<String>()
        val services = mutableMapOf<String,Int>()
        try {
            java.net.ServerSocket(0,1,ip).use { proxy ->
                proxy.soTimeout = 8000
                val controller = object : BrambleTor {
                    override fun publishPending(port: Int, blob: ByteArray): String = error("unexpected")
                    override fun publishBriar(port: Int): String {
                        val host = (if (services.isEmpty()) "a" else "b").repeat(56)
                        services[host] = port
                        return host
                    }
                    override fun removeBriar(host: String) { removed.add(host) }
                    override fun briarSocks() = proxy.localPort
                }
                val x = BrambleOnion(controller)
                val y = BrambleOnion(controller)
                fun pin(entry: KeyStore.PrivateKeyEntry) = BrambleLan.pin(entry.certificate as X509Certificate)
                BrambleLan(a,pin(b),ip,ip,BrambleHandshake(ka,kb.generatePublicKey().encoded),x,y.host).use { left ->
                    BrambleLan(b,pin(a),ip,ip,BrambleHandshake(kb,ka.generatePublicKey().encoded),y,x.host).use { right ->
                        val relay = pool.submit<Boolean> {
                            proxy.accept().use { client ->
                                client.soTimeout = 8000
                                val input = java.io.DataInputStream(client.getInputStream())
                                val out = client.getOutputStream()
                                input.readFully(ByteArray(3))
                                out.write(byteArrayOf(5,2))
                                input.readFully(ByteArray(20))
                                out.write(byteArrayOf(1,0))
                                input.readFully(ByteArray(5))
                                assertEquals(y.host+".onion",String(input.readNBytes(62)))
                                assertEquals(443,input.readUnsignedShort())
                                java.net.Socket(ip,services.getValue(y.host)).use { destination ->
                                    destination.soTimeout = 8000
                                    out.write(byteArrayOf(5,0,0,1,127,0,0,1,1,1))
                                    val forward = pool.submit { input.copyTo(destination.getOutputStream()) }
                                    destination.getInputStream().copyTo(out)
                                    forward.get(8,TimeUnit.SECONDS)
                                }
                            }
                            true
                        }
                        val frame = byteArrayOf(1,4,9)
                        val received = pool.submit<Boolean> {
                            var saved = false
                            right.accept { saved = it.contentEquals(frame); saved }
                            saved
                        }
                        left.send(frame)
                        assertTrue(received.get(10,TimeUnit.SECONDS))
                        assertTrue(relay.get(10,TimeUnit.SECONDS))
                    }
                }
                assertEquals(services.keys,removed)
            }
        } finally { pool.shutdownNow() }
    }

    @Test fun onionOnlyViaAuthenticatedSocks() {
        val host = "a".repeat(56)
        val pool = Executors.newSingleThreadExecutor()
        try {
            java.net.ServerSocket(0,1,InetAddress.getByName("127.0.0.1")).use { srv ->
                srv.soTimeout = 4000
                for (allow in listOf(true,false)) {
                    val result = pool.submit<Boolean> {
                        srv.accept().use { socket ->
                            socket.soTimeout = 4000
                            val input = java.io.DataInputStream(socket.getInputStream())
                            val out = socket.getOutputStream()
                            assertArrayEquals(byteArrayOf(5,1,2),input.readNBytes(3))
                            out.write(byteArrayOf(5,if(allow) 2 else 0))
                            if (allow) {
                                assertEquals(272,input.readUnsignedShort())
                                input.readFully(ByteArray(18))
                                out.write(byteArrayOf(1,0))
                                assertArrayEquals(byteArrayOf(5,1,0,3,62),input.readNBytes(5))
                                assertEquals("$host.onion",String(input.readNBytes(62)))
                                assertEquals(443,input.readUnsignedShort())
                                out.write(byteArrayOf(5,0,0,1,127,0,0,1,1,1))
                            }
                            true
                        }
                    }
                    if (allow) BrambleOnion.dial(srv.localPort,host).close()
                    else assertThrows(IllegalStateException::class.java) { BrambleOnion.dial(srv.localPort,host) }
                    assertTrue(result.get(5,TimeUnit.SECONDS))
                }
            }
        } finally { pool.shutdownNow() }
    }

    @Test fun sessionHttpsAuthenticatesOnlyBoundEndpoint() {
        val entry = identity()
        val password = "temporary".toCharArray()
        val keys = KeyStore.getInstance("PKCS12").apply {
            load(null,password)
            setKeyEntry("test",entry.privateKey,password,entry.certificateChain)
        }
        val km = javax.net.ssl.KeyManagerFactory.getInstance(javax.net.ssl.KeyManagerFactory.getDefaultAlgorithm())
        km.init(keys,password)
        val context = javax.net.ssl.SSLContext.getInstance("TLS")
        context.init(km.keyManagers,null,null)
        val pool = Executors.newSingleThreadExecutor()
        try {
            context.serverSocketFactory.createServerSocket(0,1,InetAddress.getByName("127.0.0.1")).use { srv ->
                srv.soTimeout = 5000
                val ed = "a".repeat(64)
                val node = SessionSwarm.Node("127.0.0.1",srv.localPort,ed,"c".repeat(64))
                val sha = java.security.MessageDigest.getInstance("SHA-256").digest(entry.certificate.encoded)
                val spec = SessionGuard(ed+":"+org.bouncycastle.util.encoders.Hex.toHexString(sha))
                fun connection() = java.net.URL("https",node.ip,node.port,"/onion_req/v2")
                    .openConnection(java.net.Proxy.NO_PROXY) as javax.net.ssl.HttpsURLConnection
                val response = pool.submit<Boolean> {
                    srv.accept().use { socket ->
                        socket.soTimeout = 5000
                        val reader = socket.getInputStream().bufferedReader()
                        check(reader.readLine().startsWith("GET /onion_req/v2 "))
                        while (!reader.readLine().isNullOrEmpty()) { /* skip request headers */ }
                        socket.getOutputStream().write("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 2\r\n\r\nOK".toByteArray())
                    }
                    true
                }
                val c = connection()
                try {
                    assertThrows(IllegalArgumentException::class.java) {
                        spec.configure(c,SessionSwarm.Node(node.ip,node.port,node.x,ed))
                    }
                    spec.configure(c,node)
                    c.connectTimeout = 5000
                    c.readTimeout = 5000
                    assertEquals("OK",c.inputStream.bufferedReader().use { it.readText() })
                    assertTrue(response.get(5,TimeUnit.SECONDS))
                } finally { c.disconnect() }
            }
        } finally { pool.shutdownNow() }
    }

    @Test fun signedRotationRequiresFreshNodeAttestation() {
        val key = org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(java.security.SecureRandom())
        val ed = org.bouncycastle.util.encoders.Hex.toHexString(key.generatePublicKey().encoded)
        val source = SessionPinSource("https://example.org/cert#$ed",File("."))
        fun document(issued: Long): ByteArray {
            val text = "Messenger-Session-TLS-v1\n$issued\n2000\n$ed:"+"a".repeat(64)+"\n"
            val body = text.encodeToByteArray()
            val signer = org.bouncycastle.crypto.signers.Ed25519Signer()
            signer.init(true,key)
            signer.update(body,0,body.size)
            return body + (org.bouncycastle.util.encoders.Hex.toHexString(signer.generateSignature())+"\n").encodeToByteArray()
        }
        val raw = document(1000)
        val proof = source.verify(raw)
        assertEquals(ed,proof.guard.ed)
        SessionPinSource.validate(proof,1200,null,false)
        SessionPinSource.validate(proof,1200,source.verify(document(900)),false)
        for (now in listOf(999L,2000L)) assertThrows(IllegalStateException::class.java) {
            SessionPinSource.validate(proof,now,null,false)
        }
        assertThrows(IllegalStateException::class.java) {
            SessionPinSource.validate(proof,1300,source.verify(document(1100)),false)
        }
        raw[110] = 98
        assertThrows(IllegalStateException::class.java) { source.verify(raw) }
        assertThrows(IllegalArgumentException::class.java) {
            SessionPinSource("https://user@example.org/cert#$ed",File("."))
        }
    }

    @Test fun taggedPendingHandshakeAcrossClockBoundary() {
        val a = BramblePending()
        val b = BramblePending()
        assertEquals(61,a.link.length)
        assertThrows(IllegalArgumentException::class.java) { a.begin(a.link) }
        assertThrows(IllegalArgumentException::class.java) { a.begin(b.link + "a") }
        val pool = Executors.newSingleThreadExecutor()
        try {
            a.begin(b.link).use { left ->
                b.begin(a.link.removePrefix("briar://")).use { right ->
                    assertEquals(left.localHost,right.host)
                    assertEquals(right.localHost,left.host)
                    assertNotEquals(left.host,right.host)
                    assertTrue(BrambleOnion.valid(left.host))
                    assertThrows(IllegalStateException::class.java) { a.begin(b.link) }
                    val ip = InetAddress.getLoopbackAddress()
                    java.net.ServerSocket(0,1,ip).use { srv ->
                        srv.soTimeout = 5000
                        val remote = pool.submit<Boolean> {
                            srv.accept().use { it.soTimeout = 5000; right.verify(it,864300001L,true) }
                            true
                        }
                        java.net.Socket(ip,srv.localPort).use { it.soTimeout = 5000; left.verify(it,864299999L) }
                        assertTrue(remote.get(6,TimeUnit.SECONDS))
                    }
                }
            }
        } finally { pool.shutdownNow() }
    }

    @Test fun oneShotListenerRemovesOnionAndRejectsReuse() {
        val a = BramblePending()
        val b = BramblePending()
        val pool = Executors.newSingleThreadExecutor()
        val published = java.util.concurrent.CompletableFuture<Int>()
        var removed: String? = null
        try {
            a.begin(b.link).use { client ->
                b.begin(a.link).use { server ->
                    val controller = object : BrambleTor {
                        override fun publishBriar(port: Int): String = error("No Messenger TLS fallback")
                        override fun briarSocks(): Int = error("No outgoing route")
                        override fun publishPending(port: Int, blob: ByteArray): String {
                            assertEquals(64,blob.size)
                            published.complete(port)
                            return client.host
                        }
                        override fun removeBriar(host: String) { removed = host }
                    }
                    val future = pool.submit<Boolean> { server.listen(controller); true }
                    java.net.Socket("127.0.0.1",published.get(5,TimeUnit.SECONDS)).use { socket ->
                        socket.soTimeout = 5000
                        client.verify(socket,System.currentTimeMillis())
                    }
                    assertTrue(future.get(6,TimeUnit.SECONDS))
                    assertEquals(client.host,removed)
                    assertThrows(IllegalStateException::class.java) { server.listen(controller) }
                }
            }
        } finally { pool.shutdownNow() }
    }

    private fun author() = org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(java.security.SecureRandom())

    @Test fun closingContactInterruptsPendingSocksNegotiation() {
        val pool = Executors.newSingleThreadExecutor()
        val live = BrambleLive("cancel", author())
        try {
            java.net.ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { server ->
                server.soTimeout = 5000
                val result = pool.submit<Boolean> {
                    try {
                        BrambleOnion.awaitService(server.localPort, "a".repeat(56), live) { true }.close()
                        false
                    } catch (e: java.net.SocketException) {
                        live.ended
                    }
                }
                server.accept().use { socket ->
                    socket.soTimeout = 3000
                    val input = socket.getInputStream()
                    check(input.readNBytes(3).contentEquals(byteArrayOf(5, 1, 2)))
                    // Simulate a SOCKS proxy that never replies to the greeting.
                    live.close()
                    assertTrue(result.get(2, TimeUnit.SECONDS))
                    assertEquals(-1, input.read())
                }
            }
        } finally {
            live.close()
            pool.shutdownNow()
        }
    }

    @Test fun delayedDescriptorOnlyRetriesWhileContactIsActive() {
        val loop=InetAddress.getByName("127.0.0.1")
        val pool=Executors.newSingleThreadExecutor()
        val live=BrambleLive("lab",author())
        try {
            java.net.ServerSocket(0,4,loop).use { server ->
                server.soTimeout=5000
                val responder=pool.submit<Boolean> {
                    for(code in listOf(4,0,4,5,2,0xf0,0xf1,0xf2,0xf3,0xf7,0,2,0xf4,0xf5,0xf6)) server.accept().use { socket ->
                        socket.soTimeout=4000
                        val input=java.io.DataInputStream(socket.getInputStream())
                        val out=socket.getOutputStream()
                        check(input.readNBytes(3).contentEquals(byteArrayOf(5,1,2)))
                        out.write(byteArrayOf(5,2))
                        check(input.readNBytes(20).size==20)
                        out.write(byteArrayOf(1,0))
                        check(input.readNBytes(67).size==67)
                        check(input.readUnsignedShort()==80)
                        out.write(byteArrayOf(5,code.toByte(),0,1,127,0,0,1,0,80))
                    }
                    true
                }
                val host="a".repeat(56)
                var waited=0L
                BrambleOnion.awaitService(server.localPort,host,live,{ waited+=it }) { true }.close()
                assertEquals(3000L,waited)
                var elapsed=0L
                assertThrows(IllegalStateException::class.java){
                    BrambleOnion.awaitService(server.localPort,host,live,{ elapsed+=it }) { elapsed < 6000L }
                }
                assertEquals(6000L, elapsed)
                assertThrows(IllegalStateException::class.java){
                    BrambleOnion.awaitService(server.localPort,host,live,{ error("Permanent error retried") }) { true }
                }
                // The standalone check has no live chat. It must still wait
                // for a descriptor, without retrying a permanent refusal.
                var probeWait = 0L
                BrambleOnion.awaitService(server.localPort,host,null,{ probeWait+=it }) { true }.use {
                    assertTrue(it.soTimeout in 1..BrambleOnion.CONNECT_MS)
                }
                assertEquals(52000L, probeWait)
                repeat(4) {
                    assertThrows(IllegalStateException::class.java) {
                        BrambleOnion.awaitService(server.localPort,host,null,{ error("Permanent error retried") }) { true }
                    }
                }
                check(responder.get(5,TimeUnit.SECONDS))
            }
        }finally{live.close();pool.shutdownNow()}
    }

    @Test fun signedBriarContactAndDuplexText() {
        val a = BramblePending()
        val b = BramblePending()
        var one: ByteArray? = null
        var two: ByteArray? = null
        fun first(pin: String) = BrambleResume("one",pin,{one},{one=it})
        fun second(pin: String) = BrambleResume("two",pin,{two},{two=it})
        val x = BrambleLive("one",author(),first(""))
        val y = BrambleLive("two",author(),second(""))
        val pool = Executors.newFixedThreadPool(2)
        fun until(f: () -> Boolean) {
            repeat(400) { if(f()) return; Thread.sleep(10) }
            fail("Duplex timeout")
        }
        try {
            java.net.ServerSocket(0,1,InetAddress.getLoopbackAddress()).use { srv ->
                srv.soTimeout = 5000
                val incoming = pool.submit<Boolean> {
                    srv.accept().use { socket ->
                        socket.soTimeout = 5000
                        b.begin(a.link).use { it.verify(socket,System.currentTimeMillis(),true,y) }
                    }
                    true
                }
                val outgoing = pool.submit<Boolean> {
                    java.net.Socket(InetAddress.getLoopbackAddress(),srv.localPort).use { socket ->
                        socket.soTimeout = 5000
                        a.begin(b.link).use { it.verify(socket,System.currentTimeMillis(),false,x) }
                    }
                    true
                }
                until {
                    for (f in listOf(incoming,outgoing)) if(f.isDone) f.get()
                    x.poll("")["ready"]==true && y.poll("")["ready"]==true
                }
                assertNotEquals(x.poll("")["author"],y.poll("")["author"])
                repeat(12) { n ->
                    val left = x.submit("Bună 👋 $n")
                    val right = y.submit("Hi $n")
                    until { y.poll("")["mid"]==left && x.poll("")["mid"]==right }
                    assertEquals("Bună 👋 $n",y.poll("")["text"])
                    assertEquals("Hi $n",x.poll("")["text"])
                    assertEquals("",x.poll(right)["mid"])
                    assertEquals("",y.poll(left)["mid"])
                }
                until { x.poll("")["chunks"]==true && y.poll("")["chunks"]==true }
                until { x.poll("")["envelopes"]==true && y.poll("")["envelopes"]==true }
                val sealedBytes=ByteArray(14000){ (it+1).toByte() }
                check(runCatching { x.active().envelope(ByteArray(1)) }.isFailure)
                check(runCatching { x.active().envelope(sealedBytes+1.toByte()) }.isFailure)
                val envelope=x.active().envelope(sealedBytes)
                until { y.poll("")["mid"]==envelope }
                assertArrayEquals(sealedBytes,y.poll("")["envelope"] as ByteArray)
                check(y.poll("")["text"]=="")
                y.poll(envelope)
                until { envelope in (x.poll("")["acks"] as List<*>) }
                val packet=ByteArray(30774){ it.toByte() }
                val piece=x.active().chunk(System.currentTimeMillis(),packet)
                until { y.poll("")["mid"]==piece }
                assertArrayEquals(packet,y.poll("")["chunk"] as ByteArray)
                y.poll(piece)
                until { piece in (x.poll("")["acks"] as List<*>) }
                val binary = ByteArray(32668){ it.toByte() }
                val rich = x.submitRich("photo",System.currentTimeMillis(),60000L,"image/jpeg",binary)
                until { y.poll("")["mid"]==rich }
                val event = y.poll("")
                assertEquals(60000L,event["timer"])
                assertArrayEquals(binary,((event["parts"] as List<*>).single() as Map<*,*>)["data"] as ByteArray)
                assertFalse(rich in (x.poll("")["acks"] as List<*>))
                y.poll(rich)
                until { rich in (x.poll("")["acks"] as List<*>) }
                val burst = (1..40).map { x.submit("burst $it") }
                for (id in burst) {
                    until { y.poll("")["mid"]==id }
                    y.poll(id)
                }
                until { (x.poll("")["acks"] as List<*>).containsAll(burst) }
                val stamp = System.currentTimeMillis()
                val original = x.submit("offline",stamp)
                until { y.poll("")["mid"]==original }
                val pins = listOf(x,y).map { it.poll("")["author"] as String }
                x.close()
                y.close()
                assertThrows(IllegalArgumentException::class.java) { first(pins[1]).restore() }
                // Recreate both roles from persisted state. Only the Tor
                // controller and its SOCKS endpoint are local test doubles.
                repeat(2) {
                    val left = first(pins[0])
                    val right = second(pins[1])
                    val leftState = left.restore()
                    val rightState = right.restore()
                    assertTrue(leftState.privateGroups && rightState.privateGroups)
                    val host = leftState.onion.ifEmpty { rightState.onion }
                    val tx = BrambleLive("one",x.key,left)
                    val rx = BrambleLive("two",y.key,right)
                    val proxy = Executors.newFixedThreadPool(2)
                    val endpoint = java.util.concurrent.CompletableFuture<Int>()
                    val removed = java.util.concurrent.CountDownLatch(1)
                    val loop = InetAddress.getByName("127.0.0.1")
                    java.net.ServerSocket(0,1,loop).use { socks ->
                        socks.soTimeout=5000
                        val tor=object:BrambleTor {
                            override fun publishBriar(port:Int):String=error("Unexpected transport")
                            override fun briarSocks()=socks.localPort
                            override fun publishPending(port:Int,blob:ByteArray):String {
                                check(blob.size==64)
                                endpoint.complete(port)
                                return host
                            }
                            override fun removeBriar(host:String) { removed.countDown() }
                        }
                        val handler=proxy.submit<Boolean>{
                            socks.accept().use { socket ->
                                socket.soTimeout=5000
                                val input=java.io.DataInputStream(socket.getInputStream())
                                val output=socket.getOutputStream()
                                fun bytes(n:Int)=ByteArray(n).also(input::readFully)
                                check(bytes(3).contentEquals(byteArrayOf(5,1,2)))
                                output.write(byteArrayOf(5,2))
                                check(input.readUnsignedShort()==0x0110)
                                bytes(16)
                                check(input.readUnsignedShort()==0x0141)
                                output.write(byteArrayOf(1,0))
                                check(input.readInt()==0x05010003)
                                check(String(bytes(input.readUnsignedByte()))==host+".onion")
                                check(input.readUnsignedShort()==80)
                                val port = endpoint.get(4,TimeUnit.SECONDS)
                                // Neither a partial header nor a foreign tag should close
                                // the service or advance the authenticated stream counters.
                                for (size in listOf(3, 16)) {
                                    java.net.Socket(loop, port).use { visitor ->
                                        visitor.soTimeout = 3000
                                        visitor.getOutputStream().write(ByteArray(size))
                                        visitor.shutdownOutput()
                                        check(visitor.getInputStream().read() == -1)
                                    }
                                }
                                java.net.Socket(loop,port).use { target ->
                                    output.write(byteArrayOf(5,0,0,1,127,0,0,1,0,80))
                                    proxy.submit { target.getInputStream().copyTo(output) }
                                    input.copyTo(target.getOutputStream())
                                }
                            }
                            true
                        }
                        val jobs=listOf(handler,pool.submit<Boolean>{left.connect(tor,tx);true},
                            pool.submit<Boolean>{right.connect(tor,rx);true})
                        try {
                            until {
                                jobs.filter { it.isDone }.forEach { it.get() }
                                tx.poll("")["ready"]==true && rx.poll("")["ready"]==true
                            }
                            val key=tx.submitRich("recover",stamp+it,60000,"image/jpeg",binary)
                            until {rx.poll("")["mid"]==key}
                            rx.poll(key)
                            until {key in (tx.poll("")["acks"] as List<*>)}
                        } finally {
                            tx.close()
                            rx.close()
                            proxy.shutdownNow()
                        }
                        assertTrue(removed.await(4,TimeUnit.SECONDS))
                    }
                }
                repeat(3) { round ->
                    val left = first(pins[0])
                    val right = second(pins[1])
                    val ls = left.restore()
                    val rs = right.restore()
                    assertEquals(1,listOf(ls,rs).count { it.onion.isNotEmpty() })
                    val tx = BrambleLive("one",x.key,left)
                    val rx = BrambleLive("two",y.key,right,if (round==2) listOf(original) else emptyList())
                    val now = stamp + (if(round>0) 86430000L else 0L)
                    fun launch(c: BrambleLive, r: BrambleResume, listen: Boolean) = pool.submit<Boolean> {
                        val sock = if(listen) srv.accept() else java.net.Socket(InetAddress.getLoopbackAddress(),srv.localPort)
                        sock.use {
                            c.attach(it)
                            it.soTimeout = 5000
                            c.run(r.open(it,now,listen))
                        }
                        true
                    }
                    val jobs = listOf(launch(tx,left,ls.onion.isEmpty()),launch(rx,right,rs.onion.isEmpty()))
                    try {
                        until {
                            jobs.filter { it.isDone }.forEach { it.get() }
                            tx.poll("")["ready"]==true && rx.poll("")["ready"]==true
                        }
                        assertThrows(IllegalArgumentException::class.java) {
                            tx.offer("different",stamp,original)
                        }
                        if (round == 0) assertEquals(original,tx.submit("offline",stamp))
                        else assertEquals(original,tx.offer("offline",stamp,original))
                        if (round != 2) {
                            until { rx.poll("")["mid"]==original }
                            assertEquals("offline",rx.poll("")["text"])
                            rx.poll(original)
                        }
                        until { original in (tx.poll("")["acks"] as List<*>) }
                        assertEquals("",rx.poll("")["mid"])
                        assertEquals(first(pins[0]).restore().outgoing,second(pins[1]).restore().incoming)
                    } finally { tx.close(); rx.close() }
                }
            }
        } finally { x.close(); y.close(); pool.shutdownNow() }
    }

    @Test fun groupFileBeforeJoinDoesNotLoseLastFragments() {
        val a = author()
        val b = author()
        fun id(k:org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters) =
            org.bouncycastle.util.encoders.Hex.toHexString(BrambleGroups(k,"0".repeat(64)).mine)
        val sender = BrambleGroups(a,id(b))
        val peer = BrambleGroups(b,id(a))
        val invite = sender.create("ab".repeat(32),"invite",10,"Test")
        val room = invite.second.getValue("room") as String
        peer.receive(invite.first)
        sender.receive(peer.create(room,"accept",11,"").first)
        peer.receive(sender.create(room,"shared",12,"").first)
        val join = sender.create(room,"join",13,"")
        val size = 1048576
        val chunks = (0..(size-1)/30720).map { index ->
            val bytes = java.nio.ByteBuffer.allocate(54 + minOf(30720, size-index*30720))
            bytes.putInt(48,size)
            bytes.putShort(52,index.toShort())
            val data = java.util.Base64.getEncoder().encodeToString(bytes.array())
            sender.create(room,"piece",14L+index,data).first
        }
        for (msg in chunks.reversed()) assertTrue(peer.incoming(msg).isEmpty())
        val received = peer.incoming(join.first)
        assertEquals(chunks.size + 1, received.size)
        assertEquals(chunks.map { it.id }.toSet(), received.drop(1).map { it.first.id }.toSet())
    }

    @Test fun createBriarGroupRestartAndExchangePosts() {
        val a=author()
        val b=author()
        fun id(k:org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters)=
            org.bouncycastle.util.encoders.Hex.toHexString(BrambleGroups(k,"0".repeat(64)).mine)
        val creator=BrambleGroups(a,id(b))
        val peer=BrambleGroups(b,id(a))
        val salt="12".repeat(32)
        val invitation=creator.create(salt,"invite",10,"Familie")
        val room=invitation.second["room"] as String
        check(peer.receive(invitation.first)?.get("room")==room)
        check(runCatching { creator.create(room,"accept",11,"") }.isFailure)
        check(runCatching { creator.create(room,"shared",12,"") }.isFailure)
        val accepted=creator.receive(peer.create(room,"accept",11,"").first)!!
        val restored=BrambleGroups(a,id(b))
        restored.restore(listOf(invitation.second,accepted))
        check(restored.create(salt,"invite",10,"Familie").first.id==invitation.first.id)
        val share=restored.create(room,"shared",12,"")
        check(peer.receive(share.first)?.get("kind")=="shared")
        val join=restored.create(room,"join",13,"")
        val post=restored.create(room,"post",14,"Salut")
        check(peer.incoming(post.first).isEmpty())
        check(peer.incoming(join.first).last().second["text"]=="Salut")
        restored.receive(peer.create(room,"join",15,"").first)
        check(restored.receive(peer.create(room,"post",16,"Bună").first)?.get("text")=="Bună")
        val other=restored.create("13".repeat(32),"invite",17,"Alt grup")
        val second=peer.receive(other.first)!!["room"] as String
        check(restored.receive(peer.create(second,"decline",18,"").first)?.get("kind")=="decline")
        check(runCatching { restored.create(second,"shared",19,"") }.isFailure)
    }

    @Test fun signedBriarInviteMembershipPostsAndClosure() {
        val creator=author()
        val user=author()
        val identity=listOf(1,"Briar author",creator.generatePublicKey().encoded)
        val remote=org.bouncycastle.util.encoders.Hex.toHexString(BrambleGroups.author(identity))
        val session=BrambleGroups(user,remote)
        fun sign(label:String,body:ByteArray):ByteArray {
            val signer=org.bouncycastle.crypto.signers.Ed25519Signer()
            signer.init(true,creator)
            val bytes=BrambleGroups.signed(label,body)
            signer.update(bytes,0,bytes.size)
            return signer.generateSignature()
        }
        val salt=ByteArray(32){it.toByte()}
        val gid=BrambleGroups.group(BrambleGroups.CLIENT,BrambleBdf.encode(identity,"Friends",salt))
        val room=org.bouncycastle.util.encoders.Hex.toHexString(gid.bytes)
        val f=org.briarproject.bramble.sync.MessageFactoryImpl()
        val proof=sign(BrambleGroups.INVITATIONS+"/INVITE",BrambleBdf.encode(10,session.invites.bytes,gid.bytes))
        val invite=f.createMessage(session.invites,10,BrambleBdf.encode(0,identity,"Friends",salt,Unit,proof))
        val bad=f.createMessage(session.invites,10,BrambleBdf.encode(0,identity,"Other",salt,Unit,proof))
        assertThrows(IllegalArgumentException::class.java){session.receive(bad)}
        val accepted=checkNotNull(session.receive(invite))
        assertEquals(accepted,session.receive(invite))
        assertEquals("Friends",accepted["name"])
        assertThrows(IllegalArgumentException::class.java){session.create(room,"join",11,"")}
        val reject=BrambleGroups(user,remote).apply{restore(listOf(accepted))}
        val decline=reject.create(room,"decline",12,"")
        val retry=BrambleGroups(user,remote).apply{restore(listOf(accepted,decline.second))}
        assertEquals(decline.first.id,retry.create(room,"decline",12,"").first.id)
        assertThrows(IllegalArgumentException::class.java){retry.create(room,"accept",13,"")}
        val response=session.create(room,"accept",12,"")
        val shared=checkNotNull(session.receive(f.createMessage(session.invites,13,
            BrambleBdf.encode(1,gid.bytes,invite.id.bytes))))
        val local=session.create(room,"join",14,"")
        val ownPost=session.create(room,"post",15,"Salut")
        assertArrayEquals(local.first.id.bytes,BrambleBdf.decode(ownPost.first.body)[3] as ByteArray)
        val join=f.createMessage(gid,11,BrambleBdf.encode(0,identity,Unit,sign(BrambleGroups.CLIENT+"/JOIN",
            BrambleBdf.encode(gid.bytes,11,identity,Unit))))
        val initial=checkNotNull(session.receive(join))
        val resumed=BrambleGroups(user,remote)
        resumed.restore(listOf(accepted,response.second,shared,local.second,ownPost.second,initial))
        val shuffled = BrambleGroups(user, remote)
        shuffled.restore(listOf(accepted,response.second,shared,ownPost.second,local.second,initial))
        val next = shuffled.create(room,"post",18,"next")
        assertArrayEquals(ownPost.first.id.bytes, BrambleBdf.decode(next.first.body)[3] as ByteArray)
        fun post(text:String,previous:ByteArray)=f.createMessage(gid,16,BrambleBdf.encode(
            1,identity,Unit,previous,text,sign(BrambleGroups.CLIENT+"/POST",
                BrambleBdf.encode(gid.bytes,16,identity,Unit,previous,"Hello"))))
        val reordered=BrambleGroups(user,remote)
        reordered.restore(listOf(accepted,response.second,shared))
        assertTrue(reordered.incoming(post("Hello",join.id.bytes)).isEmpty())
        assertTrue(reordered.incoming(post("Hello",join.id.bytes)).isEmpty())
        assertEquals(listOf("join","post"),reordered.incoming(join).map{it.second["kind"]})
        assertThrows(IllegalArgumentException::class.java){resumed.receive(post("altered",join.id.bytes))}
        assertThrows(IllegalArgumentException::class.java){resumed.receive(post("Hello",local.first.id.bytes))}
        assertEquals("Hello",resumed.receive(post("Hello",join.id.bytes))?.get("text"))
        val closed=f.createMessage(session.invites,17,BrambleBdf.encode(2,gid.bytes,
            org.bouncycastle.util.encoders.Hex.decode(shared["id"] as String)))
        assertEquals("closed",resumed.receive(closed)?.get("kind"))
        assertThrows(IllegalArgumentException::class.java){resumed.create(room,"post",18,"stop")}
    }

    @Test fun canonicalBriarTimerWidths() {
        for ((value,width) in listOf(60000L to 4,3600000L to 4,86400000L to 4,31536000000L to 8)) {
            val encoded = BrambleBdf.encode(value)
            assertEquals(32+width,encoded[1].toInt())
            assertEquals(value,BrambleBdf.decode(encoded).single())
        }
    }

    @Test fun conflictingHeaderDoesNotSuppressValidPhoto() {
        val group = org.briarproject.bramble.api.sync.GroupId(ByteArray(32))
        val f = org.briarproject.bramble.sync.MessageFactoryImpl()
        val file = f.createMessage(group, 1, BrambleMedia.descriptor("image/png") + byteArrayOf(1))
        fun header(type: String) = f.createMessage(group, 2,
            BrambleBdf.encode(0, Unit, listOf(listOf(file.id.bytes, type))))
        val valid = header("image/png")
        val invalid = header("image/jpeg")
        for (order in listOf(listOf(valid, invalid), listOf(invalid, valid))) {
            val media = BrambleMedia()
            order.forEach { assertTrue(media.receive(it).isEmpty()) }
            assertEquals(setOf(valid.id), media.receive(file).keys)
            assertTrue(media.rejectedDependency)
        }
    }

    @Test fun orphanQueueAllowsCompletionOfReferencedMedia() {
        val group = org.briarproject.bramble.api.sync.GroupId(ByteArray(32))
        val f = org.briarproject.bramble.sync.MessageFactoryImpl()
        val media = BrambleMedia()
        fun part(i: Long) = f.createMessage(group, i, BrambleMedia.descriptor("image/png") + byteArrayOf(1))
        for (i in 1L..64L) assertTrue(media.receive(part(i)).isEmpty())
        val header = f.createMessage(group, 66, BrambleBdf.encode(0, Unit,
            listOf(1L, 65L).map { listOf(part(it).id.bytes, "image/png") }))
        assertTrue(media.receive(header).isEmpty())
        assertEquals(2, media.receive(part(65)).getValue(header.id).parts.size)
    }

    @Test fun mediaHeaderFirstAndBounds() {
        val group=org.briarproject.bramble.api.sync.GroupId(ByteArray(32))
        val f=org.briarproject.bramble.sync.MessageFactoryImpl()
        val media=BrambleMedia()
        val file=f.createMessage(group,1,BrambleMedia.descriptor("image/png")+byteArrayOf(1,2))
        fun header(type:String,timer:Long)=f.createMessage(group,2,
            BrambleBdf.encode(0,Unit,listOf(listOf(file.id.bytes,type)),timer))
        val good=header("image/png",60000L)
        assertTrue(media.receive(good).isEmpty())
        assertEquals(60000L,media.receive(file).getValue(good.id).timer)
        assertThrows(IllegalArgumentException::class.java){media.receive(header("image/png",59999L))}
        assertThrows(IllegalArgumentException::class.java){media.receive(header("image/png",31536000001L))}
        assertTrue(media.receive(file).isEmpty())
        assertThrows(IllegalArgumentException::class.java){media.receive(header("image/jpeg",60000L))}
    }

    @Test fun authorSignatureCannotCrossSessionsOrRoles() {
        fun k() = org.bouncycastle.crypto.params.X25519PrivateKeyParameters(java.security.SecureRandom())
        val h = BrambleHandshake(k(),k().generatePublicKey().encoded)
        val secret = ByteArray(32).also(java.security.SecureRandom()::nextBytes)
        val t = System.currentTimeMillis()
        val raw = BrambleContact(h,secret,true,author()).payload(t)
        val recv = BrambleContact(h,secret,false,author())
        assertEquals(t,recv.parse(raw).timestamp)
        val fields = BrambleBdf.decode(raw)
        fun withProperty(value: String) = BrambleBdf.encode(
            fields[0]!!, mapOf("transport" to mapOf("address" to value)), fields[2]!!, t)
        assertEquals(t,recv.parse(withProperty("é".repeat(50))).timestamp)
        for (invalid in listOf("", "é".repeat(51))) {
            assertThrows(IllegalArgumentException::class.java) { recv.parse(withProperty(invalid)) }
        }
        assertThrows(IllegalStateException::class.java) { BrambleContact(h,secret,true,author()).parse(raw) }
        assertThrows(IllegalStateException::class.java) { BrambleContact(h,ByteArray(32),false,author()).parse(raw) }
        raw[raw.lastIndex-12] = (raw[raw.lastIndex-12].toInt() xor 1).toByte()
        assertThrows(IllegalStateException::class.java) { recv.parse(raw) }
        assertThrows(IllegalArgumentException::class.java) { BrambleBdf.decode(ByteArray(500){96}) }
        assertThrows(IllegalArgumentException::class.java) { BrambleChat.text(BrambleBdf.encode(0,"secret",emptyList<String>(),10)) }
    }
}
