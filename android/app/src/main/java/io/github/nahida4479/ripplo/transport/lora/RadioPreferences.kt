package io.github.nahida4479.ripplo.transport.lora

import androidx.core.content.edit
import android.content.Context
import android.util.Base64
import io.github.nahida4479.ripplo.mesh.Shared

/** Keep reconnect data private. Never interpret a failed authenticated read
 * as a radio address, or fall back to writing the new name in clear text. */
internal class RadioPreferences(private val ctx: Context) {
    private val store = ctx.getSharedPreferences("ripplo_lora", Context.MODE_PRIVATE)
    private val key by lazy { Shared.metadataKey(ctx) }
    private fun seal(field: String, data: String) = Base64.encodeToString(
        Shared.seal(key, data.toByteArray(Charsets.UTF_8), "radio/prefs/v1/" + field), Base64.NO_WRAP)

    init {
        synchronized(store) {
            store.edit {
                for (field in listOf("own", "ownName", "lastTcp", "lastTcpName")) {
                    val legacy = store.getString(field, null) ?: continue
                    if (!store.contains("v1-" + field)) {
                        val value = runCatching { seal(field, legacy) }.getOrNull() ?: continue
                        putString("v1-" + field, value)
                    }
                    remove(field)
                }
            }
        }
    }

    fun read(field: String): String? = runCatching {
        val value = store.getString("v1-" + field, null) ?: return null
        Shared.open(key, Base64.decode(value, Base64.NO_WRAP), "radio/prefs/v1/" + field).toString(Charsets.UTF_8)
    }.getOrNull()

    fun save(vararg values: Pair<String, String?>) = synchronized(store) {
        store.edit {
            for ((field, value) in values) {
                val sealed = value?.let { runCatching { seal(field, it) }.getOrNull() }
                remove(field).putString("v1-" + field, sealed)
            }
        }
    }
}
