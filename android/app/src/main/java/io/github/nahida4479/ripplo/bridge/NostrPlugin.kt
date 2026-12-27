package io.github.nahida4479.ripplo.bridge

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import rust.nostr.sdk.Keys

/** No secret key, message body, raw relay diagnostics or Android credentials enter Dart. */
class NostrPlugin(private val verifiedSocks: () -> NostrGateway) : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var root: File
    private lateinit var scope: CoroutineScope
    private class Handle(val transport: NostrTransport, val file: AtomicFile) {
        val job = SupervisorJob()
        init { job.invokeOnCompletion { transport.close() } }
        val seen = NostrSeen()
        val inbox = Mutex()
        val deferred = mutableMapOf<String, Long>()
        val batch = mutableSetOf<String>()
        fun change(hash: String, consume: Boolean) {
            require(hash in batch)
            if (consume) {
                seen.commit(hash) { write(file, it.joinToString("\n").toByteArray()) }
            } else {
                deferred[hash] = android.os.SystemClock.elapsedRealtime() + 600000
            }
            batch.remove(hash)
        }
    }
    private val handles = ConcurrentHashMap<String, Handle>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        root = File(binding.applicationContext.noBackupFilesDir, "nostr-v1")
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        channel = MethodChannel(binding.binaryMessenger, "messenger/nativeRoutes")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        scope.cancel()
        handles.values.forEach { it.job.cancel() }
        handles.clear()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("handle") ?: ""
        if (call.method == "close") {
            handles.remove(id)?.job?.cancel()
            result.success(null)
            return
        }
        scope.launch {
            try {
                if (call.method == "public" || call.method == "open") {
                    val slot = requireNotNull(call.argument<String>("slot"))
                    require(slot.matches(Regex("[a-f0-9]{64}")))
                    val keys = withContext(Dispatchers.IO) { load(root, slot) }
                    var retained = false
                    try {
                        val pub = keys.publicKey().toHex()
                        if (call.method == "public") {
                            result.success(pub)
                            return@launch
                        }
                        val peer = requireNotNull(call.argument<String>("peer"))
                        require(pub == call.argument<String>("own") && peer != pub)
                        val addresses = requireNotNull(call.argument<String>("relay")).split(';')
                        require(addresses.size in 1..3)
                        val relays = addresses.map { NostrTransport.endpoint(it.trim()) }
                        val route = NostrTransport(keys, peer, relays.first(),
                            call.argument<Boolean>("auth") == true, relays.drop(1),
                            if (call.argument<Boolean>("tor") == true) verifiedSocks else null)
                        val h = Handle(route, AtomicFile(File(root, "$slot-$peer.seen")))
                        withContext(Dispatchers.IO) {
                            if (h.file.baseFile.exists()) h.seen.restore(h.file.readFully().decodeToString().lines())
                        }
                        val handle = UUID.randomUUID().toString()
                        handles[handle] = h
                        retained = true
                        result.success(handle)
                    } finally {
                        if (!retained) keys.close()
                    }
                    return@launch
                }
                val h = requireNotNull(handles[id])
                val response = withContext(Dispatchers.IO + h.job) {
                    when (call.method) {
                        "send" -> {
                            h.transport.send(requireNotNull(call.argument<ByteArray>("frame")))
                            true
                        }
                        "read" -> h.inbox.withLock {
                            val now = android.os.SystemClock.elapsedRealtime()
                            h.deferred.entries.removeIf { it.value <= now }
                            val packets = h.transport.read { it in h.seen || it in h.deferred }
                            h.batch.clear()
                            h.batch.addAll(packets.map(NostrTransport::digest))
                            mapOf("packets" to packets, "older" to h.transport.hasOlderPage)
                        }
                        "consume", "defer" -> h.inbox.withLock {
                            h.change(requireNotNull(call.argument<String>("digest")), call.method == "consume")
                            true
                        }
                        else -> throw IllegalArgumentException()
                    }
                }
                check(handles[id] === h)
                result.success(response)
            } catch (_: CancellationException) {
                result.error("cancelled", null, null)
            } catch (_: LinkageError) {
                result.error("sdkUnavailable", null, null)
            } catch (e: NostrTransport.RelayUnavailable) {
                result.error("relayUnavailable", null, e.categories.sorted())
            } catch (e: Exception) {
                result.error("routeFailed", e.javaClass.simpleName, null)
            }
        }
    }

    private companion object {
        const val ALIAS = "org.meshchat.messenger.nostr.v1"
        fun write(file: AtomicFile, data: ByteArray) {
            val stream = file.startWrite()
            try {
                stream.write(data)
                file.finishWrite(stream)
            } catch (e: Exception) {
                file.failWrite(stream)
                throw e
            }
        }

        @Synchronized
        fun load(root: File, slot: String): Keys {
            check(root.isDirectory || root.mkdirs())
            val file = AtomicFile(File(root, "$slot.key"))
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val key = store.getKey(ALIAS, null) as SecretKey? ?: run {
                check(!file.baseFile.exists())
                val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                generator.init(KeyGenParameterSpec.Builder(ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
                generator.generateKey()
            }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            if (file.baseFile.exists()) {
                val data = file.readFully()
                require(data.size == 12 + 64 + 16)
                cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12))
                cipher.updateAAD(slot.toByteArray())
                val secret = cipher.doFinal(data, 12, data.size - 12)
                return try { Keys.parse(secret.decodeToString()) } finally { secret.fill(0) }
            }
            val keys = Keys.generate()
            cipher.init(Cipher.ENCRYPT_MODE, key)
            check(cipher.iv.size == 12)
            cipher.updateAAD(slot.toByteArray())
            val secret = keys.secretKey().toHex().toByteArray()
            try { write(file, cipher.iv + cipher.doFinal(secret)) } finally { secret.fill(0) }
            return keys
        }
    }
}
