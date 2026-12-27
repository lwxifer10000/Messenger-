package io.github.nahida4479.ripplo.bridge

import java.io.DataInputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import kotlinx.coroutines.runBlocking
import rust.nostr.sdk.*

// Local-only SOCKS test. The .invalid relay cannot work through local DNS.
fun main() = runBlocking {
    val relay = LocalRelay(RelayBuilder().addr("127.0.0.1"))
    relay.run()
    val destination = URI(relay.url().toString()).port
    val listener = ServerSocket(0, 4, InetAddress.getByName("127.0.0.1"))
    val connections = AtomicInteger()
    val slowMailbox = AtomicInteger()
    val failNext = AtomicInteger()
    thread(isDaemon = true) {
        while (!listener.isClosed) {
            val client = runCatching { listener.accept() }.getOrNull() ?: break
            thread(isDaemon = true) {
                client.use {
                    val input = DataInputStream(client.getInputStream())
                    val output = client.getOutputStream()
                    check(input.readUnsignedByte() == 5)
                    input.readFully(ByteArray(input.readUnsignedByte()))
                    output.write(byteArrayOf(5, 0))
                    check(input.readInt() == 0x05010003)
                    val host = ByteArray(input.readUnsignedByte())
                    input.readFully(host)
                    check(host.decodeToString() == "relay.invalid" && input.readUnsignedShort() == 8080)
                    output.write(byteArrayOf(5,0,0,1,127,0,0,1,0,0))
                    val status = if (connections.incrementAndGet() <= 2) 503 else failNext.getAndSet(0)
                    if (status != 0) {
                        client.soTimeout = 5000
                        val request = input.bufferedReader()
                        check(request.readLine().startsWith("GET "))
                        while (!request.readLine().isNullOrEmpty()) { }
                        output.write("HTTP/1.1 $status Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
                        return@use
                    }
                    Socket("127.0.0.1", destination).use { server ->
                        thread(isDaemon = true) {
                            runCatching {
                                val response = server.getInputStream()
                                if (slowMailbox.getAndSet(0) == 1) {
                                    // Forward the WebSocket upgrade immediately, then delay EOSE.
                                    var tail = 0
                                    while (tail != 0x0d0a0d0a) {
                                        val next = response.read()
                                        check(next >= 0)
                                        output.write(next)
                                        tail = (tail shl 8) or next
                                    }
                                    Thread.sleep(6000)
                                }
                                response.copyTo(output)
                            }
                        }
                        runCatching { input.copyTo(server.getOutputStream()) }
                    }
                }
            }
        }
    }
    val endpoint = RelayUrl.parse("ws://relay.invalid:8080")
    val a = Keys.generate()
    val b = Keys.generate()
    var port = listener.localPort
    var stale = false
    var reusePort = false
    var checks = 0
    val tx = NostrTransport(a, b.publicKey().toHex(), endpoint, false, verifiedSocks = {
        if (stale && ++checks > 1) {
            if (reusePort) NostrGateway(port, 2) else NostrGateway(port % 65535 + 1, 1)
        } else NostrGateway(port, 1)
    })
    var readChecks = 0
    var replaceAfterRequest = false
    val rx = NostrTransport(b, a.publicKey().toHex(), endpoint, false, verifiedSocks = {
        NostrGateway(port, if (replaceAfterRequest && ++readChecks >= 3) 2 else 1)
    })
    try {
        val message = byteArrayOf(1,2,3)
        stale = true
        reusePort = true
        val failure = runCatching { tx.send(message) }.exceptionOrNull()
        check(failure is NostrTransport.RelayUnavailable && failure.categories == setOf("proxy"))
        check(connections.get() == 1 && tx.readyForUpload() == listOf(0))
        println("PASS failed handshake on retired binding does not penalise or retry relay")
        stale = false
        tx.send(message)
        check(rx.read { false }.single().contentEquals(message))
        check(connections.get() >= 4)
        println("PASS SDK recovery from HTTP 503 during WebSocket handshake")
        stale = true
        for (samePort in listOf(false, true)) for (send in listOf(true, false)) {
            reusePort = samePort
            checks = 0
            val error = runCatching {
                if (send) tx.send(byteArrayOf(1,4,5)) else tx.read { false }
            }.exceptionOrNull()
            check(checks == 2 && error is NostrTransport.RelayUnavailable && error.categories == setOf("proxy"))
        }
        check(rx.read { false }.single().contentEquals(message))
        check(tx.readyForUpload() == listOf(0))
        println("PASS same-port Tor service replacement blocks stale EVENT and REQ")
        stale = false
        tx.send(byteArrayOf(1,6,7))
        check(rx.read { false }.size == 2)
        println("PASS stale Tor listener rejected after handshake, recovery without extra EVENT")
        for (code in listOf(502,504)) {
            val before = connections.get()
            failNext.set(code)
            check(rx.read { false }.size == 2)
            check(connections.get() == before + 2)
            println("PASS SDK recovery from HTTP $code on mailbox read")
        }
        replaceAfterRequest = true
        val retired = runCatching { rx.read { error("Stale page reached inbox") } }.exceptionOrNull()
        check(readChecks == 3 && retired is NostrTransport.RelayUnavailable && retired.categories == setOf("proxy"))
        replaceAfterRequest = false
        check(rx.read { false }.size == 2)
        println("PASS retired SOCKS binding after REQ does not consume mailbox")
        readChecks = 0
        val changedDuringDecode = runCatching {
            rx.read {
                readChecks = 2
                replaceAfterRequest = true
                true
            }
        }.exceptionOrNull()
        check(changedDuringDecode is NostrTransport.RelayUnavailable &&
            changedDuringDecode.categories == setOf("proxy"))
        replaceAfterRequest = false
        check(rx.read { false }.size == 2)
        println("PASS Tor replacement during mailbox decoding aborts before cursor commit")
        slowMailbox.set(1)
        val beforeSlow = connections.get()
        val received = rx.read { false }.size
        check(received == 2 && connections.get() == beforeSlow + 1) {
            "Delayed mailbox returned $received frames over ${connections.get() - beforeSlow} connections"
        }
        println("PASS SDK reads delayed mailbox through SOCKS without reconnect")
        port = 0
        check(runCatching { tx.send(message) }.exceptionOrNull() is IllegalStateException)
        check(runCatching { rx.read { false } }.exceptionOrNull() is IllegalStateException)
        println("PASS Nostr send/read via SOCKS5 with remote hostname and no direct fallback")
    } finally {
        tx.close()
        rx.close()
        listener.close()
        relay.shutdown()
    }
}
