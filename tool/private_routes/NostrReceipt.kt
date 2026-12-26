package io.github.nahida4479.ripplo.bridge

import java.security.SecureRandom
import java.security.MessageDigest
import kotlinx.coroutines.runBlocking
import rust.nostr.sdk.*

/** Only random bytes cross the test boundary. No user account or files. */
fun main() = runBlocking {
    val a = Keys.generate()
    val b = Keys.generate()
    val first = a.publicKey().toHex()
    val second = b.publicKey().toHex()
    val relay = NostrTransport.endpoint("wss://relay.damus.io")
    val sender = NostrTransport(a, second, relay, false)
    val receiver = NostrTransport(b, first, relay, false)
    try {
        val frame = byteArrayOf(1) + ByteArray(32).also(SecureRandom()::nextBytes)
        val ack = byteArrayOf(1) + MessageDigest.getInstance("SHA-256").digest(frame)
        println(second)
        println(sender.wrap(frame, 600).asJson())
        val received = receiver.open(Event.fromJson(readln()))
        check(frame.contentEquals(received))
        println(first)
        println(receiver.wrap(ack, 600).asJson())
        check(ack.contentEquals(sender.open(Event.fromJson(readln()))))
        println("CONFIRMED")
    } finally {
        sender.close()
        receiver.close()
    }
}
