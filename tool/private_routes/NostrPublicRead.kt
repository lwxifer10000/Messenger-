package io.github.nahida4479.ripplo.bridge

import kotlinx.coroutines.runBlocking
import rust.nostr.sdk.Keys
import rust.nostr.sdk.RelayUrl

/** Opt-in network check. No publishing, signing into relays or stored keys.
 * An empty SDK result alone cannot certify EOSE. Run check_public_nostr.py too.
 */
fun main() = runBlocking {
    val relays = listOf("wss://relay.damus.io", "wss://nos.lol")
    // Only the read-only test harness can opt into loopback. Production
    // endpoints retain their wss:// requirement.
    val local = System.getenv("NOSTR_READ_PROBE_PORT")?.toInt()
    if (local != null) {
        require(local in 1..65535)
        println("Test only: SDK on loopback, WSS via system proxy")
    }
    var failures = 0
    for (urls in relays.map { listOf(it) } + listOf(relays)) {
        val peer = Keys.generate()
        val endpoints = urls.map {
            if (local == null) NostrTransport.endpoint(it)
            else RelayUrl.parse("ws://127.0.0.1:$local/${relays.indexOf(it)}")
        }
        val route = NostrTransport(Keys.generate(), peer.publicKey().toHex(),
            endpoints.first(), false, endpoints.drop(1))
        try {
            check(route.read { false }.isEmpty())
            println("READ completed for $urls")
        } catch (e: NostrTransport.RelayUnavailable) {
            failures++
            println("READ failed for $urls at connection (${e.categories.joinToString()})")
        } catch (e: Exception) {
            failures++
            println("READ failed for $urls (${e.javaClass.simpleName})")
        } finally {
            route.close()
            peer.close()
        }
    }
    check(failures == 0) { "$failures SDK read checks failed" }
}
