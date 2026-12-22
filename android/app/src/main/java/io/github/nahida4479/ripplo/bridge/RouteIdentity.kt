package io.github.nahida4479.ripplo.bridge

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.*
import java.security.spec.ECGenParameterSpec
import java.security.cert.X509Certificate
import javax.crypto.*
import javax.crypto.spec.GCMParameterSpec

internal object RouteIdentity {
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    fun resumeKey(dir: File,slot: String) = seed(dir,"briar-state-$slot")

    fun author(dir: File,slot: String): org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters {
        val secret = seed(dir,"briar-author-$slot")
        return try { org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(secret,0) }
        finally { secret.fill(0) }
    }

    fun handshake(dir: File, slot: String): org.bouncycastle.crypto.params.X25519PrivateKeyParameters {
        val secret = seed(dir,"bramble-$slot")
        return try { org.bouncycastle.crypto.params.X25519PrivateKeyParameters(secret,0) }
        finally { secret.fill(0) }
    }

    @Synchronized private fun seed(dir: File, slot: String): ByteArray {
        val alias = "messenger.session.v1.$slot"
        val file = AtomicFile(File(dir, "$slot.identity"))
        val key = store().getKey(alias, null) as SecretKey? ?: run {
            check(!file.baseFile.exists())
            KeyGenerator.getInstance("AES", "AndroidKeyStore").apply {
                init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes("GCM").setEncryptionPaddings("NoPadding").setKeySize(256).build())
            }.generateKey()
        }
        val aes = Cipher.getInstance("AES/GCM/NoPadding")
        val seed = if (file.baseFile.exists()) {
            val raw = file.readFully()
            require(raw.size == 60)
            aes.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128,raw,0,12))
            aes.updateAAD(alias.toByteArray())
            aes.doFinal(raw,12,48)
        } else {
            val fresh = ByteArray(32).also(SecureRandom()::nextBytes)
            aes.init(Cipher.ENCRYPT_MODE,key)
            check(aes.iv.size == 12)
            aes.updateAAD(alias.toByteArray())
            write(file, aes.iv + aes.doFinal(fresh))
            fresh
        }
        return seed
    }


    fun write(file: AtomicFile, data: ByteArray) {
        val stream = file.startWrite()
        try { stream.write(data); file.finishWrite(stream) }
        catch (e: Exception) { file.failWrite(stream); throw e }
    }

    @Synchronized fun briar(slot: String): KeyStore.PrivateKeyEntry {
        val alias = "messenger.bramble.v1.$slot"
        val ks = store()
        if (!ks.containsAlias(alias)) {
            KeyPairGenerator.getInstance("EC", "AndroidKeyStore").apply {
                initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                    .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA384, KeyProperties.DIGEST_SHA512)
                    .build())
            }.generateKeyPair()
        }
        return ks.getEntry(alias, null) as KeyStore.PrivateKeyEntry
    }
}
