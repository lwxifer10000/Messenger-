package io.github.nahida4479.ripplo.mesh

import io.github.nahida4479.ripplo.bridge.DocumentIO
import java.io.*
import java.security.DigestInputStream
import java.security.DigestOutputStream
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/** Stream a fragmented MP4 from stdin through Messenger's real DirectFile pair.
 * No 2 GB allocation or temporary video. stdout is the received file. */
fun main() {
    val total = 2_000_000_000L
    check(DocumentIO.galleryStream(total))
    check(runCatching { DocumentIO.galleryStream(total + 1) }.exceptionOrNull() is DocumentIO.TooLarge)
    val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
    val src = MessageDigest.getInstance("SHA-256")
    val dst = MessageDigest.getInstance("SHA-256")
    val input = DigestInputStream(System.`in`, src)
    val output = DigestOutputStream(BufferedOutputStream(FileOutputStream(FileDescriptor.out)), dst)
    var sent = 0L
    var received = 0L
    lateinit var receiver: DirectFile
    val sender = DirectFile("peer", total, key, {
        receiver.enqueue(it)
        true
    }, { sent = it }, repair = true)
    receiver = DirectFile("peer", total, key, {
        sender.enqueue(it)
        true
    }, { received = it }, repair = true)
    val worker = FutureTask<Unit> {
        try { receiver.receive(output) } catch (e: Exception) { receiver.abort(); throw e }
    }
    Thread(worker).apply { isDaemon = true; start() }
    try {
        sender.send(input)
        worker.get(20, TimeUnit.SECONDS)
        check(sent == total && received == total)
        val hash = src.digest()
        check(hash.contentEquals(dst.digest()))
        System.err.println("Transferred $sent bytes, matching SHA-256 " + hash.joinToString("") { "%02x".format(it) })
    } finally { receiver.cancel() }
}
