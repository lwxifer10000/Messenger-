package io.github.nahida4479.ripplo.bridge

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.TimeoutCancellationException
import rust.nostr.sdk.Keys
import rust.nostr.sdk.RelayUrl

/** Run with check_nostr_mailbox.py. Real SDK, loopback only, no publishing. */
fun main() = runBlocking {
    val port = System.getenv("MAILBOX_TEST_PORT").toInt()
    require(port in 1..65535)
    val peer = Keys.generate()
    try {
        fun url(path: String) = RelayUrl.parse("ws://127.0.0.1:$port/$path")
        suspend fun sendTo(vararg paths: String) {
            val route = NostrTransport(Keys.generate(), peer.publicKey().toHex(),
                url(paths.first()), false, paths.drop(1).map(::url))
            try {
                withTimeout(5000L) { route.send(byteArrayOf(1, 2, 3)) }
            } finally { route.close() }
        }
        val alice = Keys.generate()
        val bob = Keys.generate()
        val tx = NostrTransport(alice, bob.publicKey().toHex(), url("interrupted"), false)
        val rx = NostrTransport(bob, alice.publicKey().toHex(), url("interrupted"), false)
        try {
            val packet = byteArrayOf(1, 23, 45)
            tx.send(packet)
            val lost = runCatching { rx.read { false } }.exceptionOrNull()
            check(lost is NostrTransport.RelayUnavailable && lost.categories == setOf("disconnected")) {
                "Disconnected mailbox was accepted before EOSE"
            }
            check(rx.read { false }.single().contentEquals(packet))
            check(rx.read { it == NostrTransport.digest(packet) }.isEmpty())
            println("PASS interrupted NIP-59 mailbox recovers once after disconnect")
            val retry = NostrTransport(Keys.parse(bob.secretKey().toHex()), alice.publicKey().toHex(),
                url("ok"), false, listOf(url("transient")))
            try {
                check(retry.read { false }.single().contentEquals(packet))
                println("PASS empty sibling does not mask a transient 503 on the only populated relay")
            } finally { retry.close() }
        } finally { tx.close(); rx.close() }
        val reconnect = NostrTransport(Keys.generate(), peer.publicKey().toHex(),
            url("hang"), false, listOf(url("accept"), url("normal")))
        try {
            withTimeout(5000L) { reconnect.send(byteArrayOf(1, 2, 3)) }
            val cancelled = runCatching {
                withTimeout(250L) { reconnect.send(byteArrayOf(1, 4, 5)) }
            }.exceptionOrNull()
            check(cancelled is TimeoutCancellationException)
            withTimeout(5000L) { reconnect.send(byteArrayOf(1, 6, 7)) }
            println("PASS SDK cancellation during replication and subsequent reconnection")
        } finally { reconnect.close() }
        sendTo("reject", "normal")
        val failed = runCatching { sendTo("reject", "deny") }.exceptionOrNull()
        check(failed != null && failed !is kotlinx.coroutines.CancellationException)
        println("PASS SDK writes with silent sibling, delayed OK and all rejected")
        for (mode in listOf("closed", "silent", "ok", "mixed")) {
            val mixed = mode == "mixed"
            val route = NostrTransport(Keys.generate(), peer.publicKey().toHex(),
                url(if (mixed) "closed" else mode), false,
                if (mixed) listOf(url("ok")) else emptyList())
            try {
                if (mode == "ok") {
                    val expired = runCatching { route.relayDeadline(10) { delay(1000) } }.exceptionOrNull()
                    check((expired as? NostrTransport.RelayUnavailable)?.categories == setOf("timeout"))
                    val cancelled = runCatching {
                        withTimeout(10) { route.relayDeadline(5000) { delay(1000) } }
                    }.exceptionOrNull()
                    check(cancelled is TimeoutCancellationException)
                    println("PASS relay deadline distinguishes external cancellation")
                }
                val result = runCatching { route.read { false } }
                when (mode) {
                    "silent" -> check((result.exceptionOrNull() as? NostrTransport.RelayUnavailable)
                        ?.categories == setOf("timeout"))
                    "closed" -> check(result.exceptionOrNull() is rust.nostr.sdk.NostrSdkException)
                    else -> check(result.getOrThrow().isEmpty())
                }
                println("PASS SDK mailbox $mode")
            } finally {
                route.close()
            }
        }
    } finally {
        peer.close()
    }
}
