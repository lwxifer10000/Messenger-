package io.github.nahida4479.ripplo.data

import org.json.JSONObject

/**
 * Runs on the fully authenticated, isolated staging database. Only counts
 * leave this inspection, except for explicitly requested, sealed blobs.
 * Archive and active message IDs alone are not sufficient for a match.
 */
internal class BackupInspection(
    identity: String,
    request: JSONObject,
    private val blobSize: (String) -> Long?
) {
    companion object {
        const val MAX_FILES = 32
        const val MAX_BYTES = 20 * 1024 * 1024
    }

    private val batch = request.has("files")
    private val requested = requests(identity, request)
    private val selected = mutableMapOf<String, String>()

    // Keep the entire batch within the same payload budget as one inline file.
    // Malformed lists must not fall back to an individual request.
    private fun requests(identity: String, request: JSONObject): Map<String, JSONObject> {
        if (identity.isBlank() || identity != request.opt("identity")) return emptyMap()
        if (!batch) return mapOf(request.optString("id") to request)
        val files = request.optJSONArray("files") ?: return emptyMap()
        if (files.length() !in 1..MAX_FILES) return emptyMap()
        val byId = mutableMapOf<String, JSONObject>()
        val blobs = mutableSetOf<String>()
        var remaining = MAX_BYTES.toLong()
        for (i in 0 until files.length()) {
            val file = files.optJSONObject(i) ?: return emptyMap()
            val id = file.opt("id") as? String ?: return emptyMap()
            val blob = file.opt("blob") as? String ?: return emptyMap()
            val size = file.optLong("size", -1)
            if (id.isBlank() || blob.isBlank() || size !in 1L..remaining ||
                !blobs.add(blob) || byId.put(id, file) != null) return emptyMap()
            remaining -= size
        }
        return byId
    }

    private val chats = mutableSetOf<String>()
    private val hidden = mutableSetOf<String>()
    private val withheld = mutableSetOf<String>()
    private var messages = 0L
    private var found = 0L
    private var missing = 0L
    private var external = 0L
    private var removed = 0L
    private var orphaned = 0L

    fun chat(key: String, row: JSONObject) {
        if (row.optBoolean("vaultHidden") || row.optBoolean("excluded")) {
            hidden.add(key)
            return
        }
        chats.add(key)
        row.optJSONObject("groupChanges")?.let { changes ->
            for (id in changes.keys()) {
                if (changes.optJSONObject(id)?.optString("op") == "hide") withheld.add(id)
            }
        }
    }

    fun message(row: JSONObject) {
        val peer = row.getString("chatId")
        val id = row.getString("id")
        if (peer in hidden || id in withheld || row.optBoolean("unsent")) return
        messages++
        if (peer !in chats) orphaned++
        val att = row.optJSONObject("att") ?: return
        if (row.optBoolean("duplicateRemoved")) {
            removed++
            return
        }
        if (row.optString("deliveryRoute") in setOf("sms", "mms", "xftp") ||
            !row.isNull("localFile") || !row.isNull("localKey") ||
            !att.isNull("path") || row.keys().asSequence().any { it.startsWith("xf") }) {
            external++
            return
        }
        val blob = att.optString("attId", "")
        val size = att.optLong("size", -1)
        if (att.isNull("attId") || blob.isBlank() || size <= 0 || blobSize(blob) != size) {
            missing++
            return
        }
        found++
        val request = requested[id] ?: return
        if (peer !in chats || size > MAX_BYTES ||
            row.optBoolean("attachmentMissing") || !row.isNull("reaction") ||
            row.optString("from") in listOf("", "system") ||
            id != request.optString("id") || peer != request.optString("peer") ||
            blob != request.optString("blob") || size != request.optLong("size", -1) ||
            row.optString("from") != request.optString("from") ||
            att.optString("kind") != request.optString("kind") ||
            row.optLong("ts", -1) != request.optLong("ts", -2)) return
        selected[id] = blob
    }

    fun report(sealed: (String) -> String?): JSONObject {
        val result = JSONObject().put("verified", true)
            .put("chats", chats.size).put("messages", messages)
            .put("attachments", found).put("missing", missing)
            .put("external", external).put("removed", removed).put("orphaned", orphaned)
        val payloads = JSONObject()
        for ((id, blob) in selected) {
            val data = sealed(blob) ?: continue
            if (batch) payloads.put(id, data) else result.put("sealedBlob", data)
        }
        if (batch) result.put("sealedBlobs", payloads)
        return result
    }
}
