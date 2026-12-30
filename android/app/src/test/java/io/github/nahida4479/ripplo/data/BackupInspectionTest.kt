package io.github.nahida4479.ripplo.data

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
