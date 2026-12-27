package io.github.nahida4479.ripplo.bridge

import java.nio.file.Files
import kotlinx.coroutines.runBlocking
import rust.nostr.sdk.*

/** Same production transport, SDK relay bound exclusively to loopback. */
fun main() = runBlocking {
    val failure = NostrTransport.RelayUnavailable(listOf(
        "Connection refused at example.invalid", "timed out for test-identity",
        "DNS lookup failed", "TLS certificate", "HTTP 503", "socket unreachable",
        "SOCKS proxy", "private diagnostic details"))
    check(failure.categories == setOf("refused", "timeout", "DNS", "TLS", "HTTP 503",
        "unreachable", "proxy", "unknown"))
    check(failure.message == "relay unavailable" && failure.cause == null)
    println("PASS relay failure categories omit raw SDK diagnostics")
    val history = NostrSeen()
    var disk = emptyList<String>()
    fun digest(i: Int) = i.toString(16).padStart(64, '0')
    for (i in 0..3413) history.commit(digest(i)) { disk = it }
    check(disk.size == 512 && digest(0) in history && digest(3413) in history)
    val restored = NostrSeen().also { it.restore(disk) }
    check(digest(0) !in restored && digest(3413) in restored)
    check(runCatching { history.commit(digest(3414)) { error("disk") } }.isFailure)
    check(digest(3414) !in history)
    for (i in 3414..4096) history.commit(digest(i)) { disk = it }
    check(digest(0) !in history && digest(1) in history)
    println("PASS long transfer index, bounded retention and failed write")
    for (url in listOf("ws://relay.invalid", "wss://user@relay.invalid", "wss://relay.invalid/?key=bad")) {
        check(runCatching { NostrTransport.endpoint(url) }.isFailure)
    }
    val first = LocalRelay(RelayBuilder().addr("127.0.0.1"))
    val second = LocalRelay(RelayBuilder().addr("127.0.0.1"))
    first.run()
    second.run()
    try {
        val a = Keys.generate()
        val b = Keys.generate()
        val tx = NostrTransport(a, b.publicKey().toHex(), first.url(), false, listOf(second.url()))
        val rx = NostrTransport(b, a.publicKey().toHex(), first.url(), false, listOf(second.url()))
        check(tx.transientRelays(mapOf(
            0 to NostrTransport.RelayUnavailable(listOf("HTTP 503 Service Unavailable")),
            1 to NostrTransport.RelayUnavailable(listOf("host:50300 refused")),
            2 to IllegalStateException("HTTP 503 after send"),
            3 to failure,
            4 to NostrTransport.RelayUnavailable(listOf("HTTP 502 Bad Gateway")),
            5 to NostrTransport.RelayUnavailable(listOf("HTTP 504 Gateway Timeout")),
            6 to NostrTransport.RelayUnavailable(listOf("HTTP 503 Retry-After: 120")),
            7 to NostrTransport.RelayUnavailable(listOf("HTTP 429")),
            8 to NostrTransport.RelayUnavailable(listOf("connection refused on host:503")),
            9 to NostrTransport.RelayUnavailable(listOf("timeout after 504 ms"))
        )) == listOf(0, 4, 5))
        println("PASS retry only transient handshake failures")
        val one = byteArrayOf(1, 21)
        tx.send(one)
        check(rx.read { false }.single().contentEquals(one))
        first.shutdown()
        val two = byteArrayOf(1, 22)
        tx.send(two)
        check(tx.readyForUpload() == listOf(1))
        val three = byteArrayOf(1, 23)
        tx.send(three)
        val seen = NostrTransport.digest(one)
        check(rx.read { it == seen }.map { it.toList() }.toSet() == setOf(two.toList(), three.toList()))
        tx.close()
        rx.close()
        println("PASS two relays, deduplicated batch, first relay offline")
    } finally {
        second.shutdown()
    }
    for (auth in listOf(false, true)) {
        val dir = Files.createTempDirectory("nostr-local")
        var builder = RelayBuilder().addr("127.0.0.1").authDm(auth)
            .rateLimit(RateLimit(maxReqs = 32uL, notesPerMinute = 300u))
            .database(NostrDatabase.lmdb(dir.toString()))
        if (auth) builder = builder.nip42(RelayBuilderNip42(RelayBuilderNip42Mode.BOTH))
        val relay = LocalRelay(builder)
        relay.run()
        try {
            val a = Keys.generate()
            val b = Keys.generate()
            val stranger = Keys.generate()
            val url = relay.url()
            val tx = NostrTransport(a, b.publicKey().toHex(), url, auth)
            val rx = NostrTransport(b, a.publicKey().toHex(), url, auth)
            val other = NostrTransport(stranger, b.publicKey().toHex(), url, auth)
            val bytes = ByteArray(14000) { (it % 251).toByte() }.also { it[0] = 1 }
            other.send(byteArrayOf(1, 55))
            tx.send(bytes)
            check(rx.read { false }.single().contentEquals(bytes))
            check(rx.read { it == NostrTransport.digest(bytes) }.isEmpty())
            rx.send(byteArrayOf(1, 7))
            check(tx.read { false }.single().contentEquals(byteArrayOf(1, 7)))
            check(runCatching { tx.send(ByteArray(14001)) }.isFailure)
            check(runCatching { tx.send(byteArrayOf(0)) }.isFailure)
            if (!auth) {
                val signer = NostrSigner.keys(a)
                val c = Client(null)
                try {
                    c.addRelay(url)
                    check(c.tryConnect(java.time.Duration.ofSeconds(5)).success.isNotEmpty())
                    for (i in 0..179) {
                        val frame = byteArrayOf(1, 0, i.toByte())
                        val content = "MR1." + java.util.Base64.getEncoder().encodeToString(frame)
                        val rumor = EventBuilder.privateMsgRumor(b.publicKey(), content).build(a.publicKey())
                        check(c.sendEvent(giftWrap(signer, b.publicKey(), rumor, emptyList())).success.isNotEmpty())
                    }
                    val seen = mutableSetOf(NostrTransport.digest(bytes))
                    val head = mutableSetOf<String>()
                    repeat(15) { round ->
                        val page = rx.read { it in seen }
                        check(page.size == 8)
                        if (round == 0) head.addAll(page.map(NostrTransport::digest))
                        page.forEach { check(seen.add(NostrTransport.digest(it))) }
                    }
                    // Interrupt persistence at the end of a full relay page.
                    // An uncommitted frame must be offered again immediately.
                    seen.add(NostrTransport.digest(rx.read { it in seen }.first()))
                    val remaining = rx.read { it in seen }
                    check(remaining.size in 1..7 && rx.hasOlderPage)
                    val retry = rx.read { it in seen }.map(NostrTransport::digest)
                    check(retry == remaining.map(NostrTransport::digest))
                    println("PASS interrupted Nostr page stays available until acknowledged")
                    remaining.forEach { check(seen.add(NostrTransport.digest(it))) }
                    check(rx.read { it in seen }.isEmpty() && rx.hasOlderPage)
                    repeat(4) {
                        val older = rx.read { it in seen }
                        check(older.size == 8)
                        older.forEach { check(seen.add(NostrTransport.digest(it))) }
                    }
                    // Make previously deferred head frames eligible during
                    // recovery. The next read must revisit them, then resume.
                    val refreshed = rx.read { it in seen && it !in head }
                    check(refreshed.map(NostrTransport::digest).toSet() == head && rx.hasOlderPage)
                    check(rx.read { it in seen }.size == 8)
                    println("PASS Nostr head refresh during older page recovery")
                    for (attempt in 1..22) {
                        for (frame in rx.read { it in seen }) check(seen.add(NostrTransport.digest(frame)))
                        if (seen.size == 181) break
                    }
                    check(seen.size == 181)
                    println("PASS 180 new frames across multiple pages")
                } finally {
                    c.shutdown()
                    c.close()
                }
            }
            tx.close()
            rx.close()
            other.close()
            println("PASS NIP-59 both directions, foreign sender, dedup and limits, NIP-42=$auth")
        } finally {
            relay.shutdown()
        }
    }
}
