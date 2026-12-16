package io.github.nahida4479.ripplo.transport.lora

import io.github.nahida4479.ripplo.mesh.Shared
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/** Local only. One authenticated, bounded snapshot per manually selected node. */
internal class RadioHistory(private val dir: File, private val secret: () -> ByteArray) {
    private fun derive(label: String): ByteArray = Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(secret(), "HmacSHA256"))
        doFinal("messenger/radio/v1/$label".toByteArray())
    }

    private fun filename(node: Long): String {
        require(node in 1 until LoraProto.BROADCAST)
        return derive("node/$node").joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }
    }

    private fun read(f: File): JSONObject {
        require(f.length() in 28L..524288L)
        val plain = Shared.open(derive("history"), f.readBytes(), "radio-v1/${f.name}")
        val data = JSONObject(String(plain, Charsets.UTF_8))
        require(filename(data.getLong("self")) == f.name && data.getJSONArray("messages").length() <= 100)
        return data
    }

    @Synchronized fun load(node: Long): JSONObject? {
        val f = File(dir, filename(node))
        return if (f.exists()) read(f) else null
    }

    @Synchronized fun save(node: Long, data: JSONObject) {
        require(data.getLong("self") == node && data.getJSONArray("messages").length() <= 100)
        check(dir.isDirectory || dir.mkdirs())
        val f = File(dir, filename(node))
        val encrypted = Shared.seal(derive("history"), data.toString().toByteArray(), "radio-v1/${f.name}")
        require(encrypted.size <= 524288)
        val tmp = File(dir, f.name + ".tmp")
        try {
            FileOutputStream(tmp).use { it.write(encrypted); it.fd.sync() }
            check(tmp.renameTo(f))
        } finally {
            tmp.delete()
        }
    }

    @Synchronized fun clear(node: Long) {
        val f = File(dir, filename(node))
        check(!f.exists() || f.delete())
    }

    /** Never expose channel fingerprints, keys or transport session tokens to the UI. */
    @Synchronized fun list(): JSONObject {
        val items = JSONArray()
        var unavailable = false
        for (f in dir.listFiles().orEmpty().filter { it.name.length == 64 }.sortedByDescending { it.lastModified() }) {
            try {
                val data = read(f)
                val count = data.getJSONArray("messages").length()
                val photos = data.optJSONArray("photos")?.length() ?: 0
                if (count + photos > 0) items.put(JSONObject().put("self", data.getLong("self"))
                    .put("count", count).put("photos", photos))
            } catch (_: Exception) {
                unavailable = true
            }
        }
        return JSONObject().put("items", items).put("unavailable", unavailable)
    }

    @Synchronized fun messages(node: Long): JSONObject {
        val data = load(node) ?: return JSONObject().put("messages", JSONArray())
        val photos = RadioPhotos()
        photos.restore(data.optJSONArray("photos") ?: JSONArray()) { true }
        return JSONObject().put("messages", data.getJSONArray("messages")).put("photos", photos.snapshot(false))
    }
}
