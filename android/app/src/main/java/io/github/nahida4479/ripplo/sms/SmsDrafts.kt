package io.github.nahida4479.ripplo.sms

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject

/** Explicitly saved drafts stay outside the system SMS provider and Messenger backups. */
internal object SmsDrafts {
    private const val ALIAS = "sms_draft_key"
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("sms-drafts", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build())
        return gen.generateKey()
    }

    fun save(ctx: Context, existing: String, address: String, body: String, sim: Int) {
        check(SmsStore.ready(ctx))
        require(address.length <= 64 && SmsRules.validText(body))
        val store = prefs(ctx)
        require(existing.isEmpty() || store.contains(existing))
        val id = existing.ifEmpty { UUID.randomUUID().toString() }
        val value = JSONObject().put("address", address).put("body", body)
            .put("sim", sim).put("date", System.currentTimeMillis())
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(id.toByteArray())
        val data = cipher.iv + cipher.doFinal(value.toString().toByteArray())
        check(store.edit().putString(id, Base64.encodeToString(data, Base64.NO_WRAP)).commit())
    }

    fun remove(ctx: Context, id: String) {
        check(SmsStore.ready(ctx))
        require(id.isNotEmpty())
        check(prefs(ctx).edit().remove(id).commit())
    }

    fun list(ctx: Context, query: String): List<Map<String, Any>> {
        check(SmsStore.ready(ctx))
        val entries = prefs(ctx).all
        if (entries.isEmpty()) return emptyList()
        val key = key()
        val results = entries.mapNotNull { (id, value) ->
            val bytes = Base64.decode(value as String, Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
            cipher.updateAAD(id.toByteArray())
            val obj = JSONObject(String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8))
            val address = obj.getString("address")
            val body = obj.getString("body")
            if (!SmsFolders.matches(query, address, body)) return@mapNotNull null
            mapOf("id" to id, "address" to address, "body" to body,
                "sim" to obj.getInt("sim"), "date" to obj.getLong("date"))
        }.sortedByDescending { it["date"] as Long }
        check(SmsStore.ready(ctx))
        return results
    }
}
