package io.github.nahida4479.ripplo.data

import org.json.JSONObject

/**
 * Runs on the fully authenticated, isolated staging database. Only counts
 * leave this inspection, except for one explicitly requested, sealed blob.
 * Archive and active message IDs alone are not sufficient for a match.
 */
internal class BackupInspection(
    identity: String,
    private val request: JSONObject,
    private val blobSize: (String) -> Long?
) {
    private val sameAccount = identity.isNotEmpty() && identity == request.optString("identity")
    private val chats = mutableSetOf<String>()
    private val hidden = mutableSetOf<String>()
    private val withheld = mutableSetOf<String>()
    private var messages = 0L
    private var found = 0L
    private var missing = 0L
    private var external = 0L
    private var removed = 0L
    private var orphaned = 0L
    private var selected: String? = null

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
        if (!sameAccount || peer !in chats || size > 20L * 1024 * 1024 ||
            row.optBoolean("attachmentMissing") || !row.isNull("reaction") ||
            row.optString("from") in listOf("", "system") ||
            id != request.optString("id") || peer != request.optString("peer") ||
            blob != request.optString("blob") || size != request.optLong("size", -1) ||
            row.optString("from") != request.optString("from") ||
            att.optString("kind") != request.optString("kind") ||
            row.optLong("ts", -1) != request.optLong("ts", -2)) return
        selected = blob
    }

    fun report(sealed: (String) -> String?): JSONObject {
        val result = JSONObject().put("verified", true)
            .put("chats", chats.size).put("messages", messages)
            .put("attachments", found).put("missing", missing)
            .put("external", external).put("removed", removed).put("orphaned", orphaned)
        selected?.let { id ->
            sealed(id)?.let { data -> result.put("sealedBlob", data) }
        }
        return result
    }
}
