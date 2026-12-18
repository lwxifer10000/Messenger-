package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.mesh.Shared
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.util.Base64
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

// The installation secret stays on this device when the profile is restored.
// Use separate keys for lookups and authenticated, reversible backup metadata.
internal class PrivateIndex(secret: ByteArray) {
    private fun mac(key: ByteArray, input: String): ByteArray =
        Mac.getInstance("HmacSHA256").run {
            init(SecretKeySpec(key, "HmacSHA256"))
            doFinal(input.toByteArray(Charsets.UTF_8))
        }

    private val lookup = mac(secret, "messenger/index/v2/search")
    private val cipherKey = mac(secret, "messenger/index/v2/metadata")
    private val encoder = Base64.getUrlEncoder().withoutPadding()

    private fun token(store: String, kind: String, value: String) =
        encoder.encodeToString(mac(lookup, "${store.length}:$store/$kind/$value"))

    // PendingIntent actions and notification tags are visible outside the app.
    // Keep them stable on this install without exposing a global contact hash.
    fun alertTag(chat: String) = "messenger.chat." + token("chats", "alert", chat)

    fun key(store: String, key: String) = token(store, "row", key)
    fun index(store: String, idx: String?) = idx?.let { token(store, "group", it) }
    private fun aad(store: String, id: String, group: String?) = "index/v2/$store/$id/${group.orEmpty()}"

    fun seal(store: String, id: String, group: String?, key: String, idx: String?): ByteArray {
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).use {
            it.writeUTF(key)
            it.writeBoolean(idx != null)
            if (idx != null) it.writeUTF(idx)
        }
        return Shared.seal(cipherKey, bytes.toByteArray(), aad(store, id, group))
    }

    fun open(store: String, id: String, group: String?, meta: ByteArray): Pair<String, String?> {
        val bytes = Shared.open(cipherKey, meta, aad(store, id, group))
        return DataInputStream(bytes.inputStream()).use {
            it.readUTF() to if (it.readBoolean()) it.readUTF() else null
        }
    }
}
