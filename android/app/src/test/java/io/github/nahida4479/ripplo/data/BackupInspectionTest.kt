package io.github.nahida4479.ripplo.data

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class BackupInspectionTest {
    private fun message(id: String = "m") = JSONObject()
        .put("id", id).put("chatId", "p").put("from", "p").put("ts", 12)
        .put("att", JSONObject().put("kind", "file").put("attId", "blob").put("size", 3))

    private fun request() = JSONObject()
        .put("id", "m").put("identity", "self").put("peer", "p").put("from", "p")
        .put("ts", 12).put("kind", "file").put("blob", "blob").put("size", 3)

    @Test fun inspectionSeparatesInlineMissingExternalAndDeliberatelyRemoved() {
        val audit = BackupInspection("self", JSONObject()) { id -> if (id == "blob") 3L else null }
        audit.chat("p", JSONObject())
        audit.message(message())
        audit.message(message("wrong-size").also { it.getJSONObject("att").put("size", 4) })
        audit.message(message("absent").also { it.getJSONObject("att").put("attId", "absent") })
        audit.message(message("external").put("deliveryRoute", "xftp"))
        audit.message(message("deleted").put("duplicateRemoved", true))
        audit.message(message("legacy").put("chatId", "unlisted").also { it.remove("att") })
        val report = audit.report { error("No content in a regular check") }
        assertTrue(report.getBoolean("verified"))
        assertEquals(6, report.getInt("messages"))
        assertEquals(1, report.getInt("attachments"))
        assertEquals(2, report.getInt("missing"))
        assertEquals(1, report.getInt("external"))
        assertEquals(1, report.getInt("removed"))
        assertEquals(1, report.getInt("orphaned"))
        assertFalse(report.has("sealedBlob"))
    }

    @Test fun onlyExactVisibleAccountAndMessageMatchCanReturnASealedBlob() {
        val good = BackupInspection("self", request()) { 3L }
        good.chat("p", JSONObject())
        good.message(message())
        val result = good.report { id -> assertEquals("blob", id); "sealed" }
        assertEquals("sealed", result.getString("sealedBlob"))
        for (key in listOf("identity", "id", "peer", "from", "ts", "kind", "blob", "size")) {
            val audit = BackupInspection("self", request().put(key, "different")) { 3L }
            audit.chat("p", JSONObject())
            audit.message(message())
            assertFalse(audit.report { error(key) }.has("sealedBlob"))
        }
        for (chat in listOf(
            JSONObject().put("vaultHidden", true), JSONObject().put("excluded", true),
            JSONObject().put("groupChanges", JSONObject().put("m", JSONObject().put("op", "hide")))
        )) {
            val audit = BackupInspection("self", request()) { 3L }
            audit.chat("p", chat)
            audit.message(message())
            assertEquals(0, audit.report { error("Hidden") }.getInt("messages"))
        }
    }

    @Test fun oneInspectionOnlyReturnsMatchingVisibleFilesForTheActiveProfile() {
        val files = JSONArray().put(request())
            .put(request().put("id", "n").put("blob", "b2"))
            .put(request().put("id", "hidden").put("blob", "b3"))
            .put(request().put("id", "changed").put("blob", "b4"))
        for (identity in listOf("self", "other")) {
            val selection = JSONObject().put("identity", identity).put("files", files)
            val audit = BackupInspection("self", selection) { 3L }
            audit.chat("p", JSONObject().put("groupChanges",
                JSONObject().put("hidden", JSONObject().put("op", "hide"))))
            audit.message(message())
            audit.message(message("n").also { it.getJSONObject("att").put("attId", "b2") })
            audit.message(message("hidden").also { it.getJSONObject("att").put("attId", "b3") })
            audit.message(message("changed").put("ts", 13).also { it.getJSONObject("att").put("attId", "b4") })
            audit.message(message("unrequested"))
            val reads = mutableListOf<String>()
            val result = audit.report { id -> reads.add(id); "sealed-$id" }
            assertFalse(result.has("sealedBlob"))
            val matches = result.getJSONObject("sealedBlobs")
            if (identity == "self") {
                assertEquals(2, matches.length())
                assertEquals("sealed-blob", matches.getString("m"))
                assertEquals("sealed-b2", matches.getString("n"))
                assertEquals(listOf("blob", "b2"), reads)
            } else {
                assertEquals(0, matches.length())
                assertTrue(reads.isEmpty())
            }
        }
    }

    @Test fun invalidBatchesNeverFallBackToOneFileOrReadAnyPayloads() {
        val many = JSONArray().put(request())
        repeat(BackupInspection.MAX_FILES) { i ->
            many.put(request().put("id", "id$i").put("blob", "b$i"))
        }
        for (files in listOf(
            JSONArray(), many, JSONArray().put(request()).put(request()),
            JSONArray().put(request()).put(request().put("id", "second")),
            JSONArray().put(request()).put(request().put("blob", "other")),
            JSONArray().put(request()).put(request().put("id", "second")
                .put("blob", "other").put("size", BackupInspection.MAX_BYTES)),
            JSONArray().put(request()).put("invalid")
        )) {
            val audit = BackupInspection("self", request().put("files", files)) { 3L }
            audit.chat("p", JSONObject())
            audit.message(message())
            val result = audit.report { error("Invalid batch read a blob") }
            assertFalse(result.has("sealedBlob"))
            assertEquals(0, result.getJSONObject("sealedBlobs").length())
        }
    }

    @Test fun partialFilesAndXftpNeverSupplyInlineBytes() {
        for (row in listOf(
            message().put("xfPart", JSONObject()), message().put("localFile", "external"),
            message().put("unsent", true), message().put("attachmentMissing", true)
        )) {
            val audit = BackupInspection("self", request()) { 3L }
            audit.chat("p", JSONObject())
            audit.message(row)
            assertFalse(audit.report { error("Protected") }.has("sealedBlob"))
        }
    }
}
