package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.crypto.SignalCore
import io.github.nahida4479.ripplo.crypto.SignalPreKeys
import io.github.nahida4479.ripplo.mesh.Ids
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Test

class RestorePolicyTest {
    @Test fun scheduledAndForegroundCopiesShareTheSameDailyWindow() {
        val last = 1800000000000L
        assertFalse(BackupExport.due(last, last))
        assertFalse(BackupExport.due(last + 86399999, last))
        assertTrue(BackupExport.due(last + 86400000, last))
        assertTrue(BackupExport.due(last, 0))
    }

    @Test fun importedContactsAndChatsCannotOverrideAnotherRowId() {
        val key = ByteArray(32) { 17 }
        for (store in listOf("contacts", "chats")) {
            fun verify(body: String) {
                val value = io.github.nahida4479.ripplo.mesh.Shared.seal(key, body.toByteArray(), "$store/a")
                RestorePolicy.authenticateRow(key, store, "a", null, value)
            }
            verify("""{"name":"old"}""")
            verify("""{"id":"a"}""")
            for (bad in listOf("""{"id":"b"}""", "[]", "broken")) {
                assertThrows(BackupFormat.BackupException::class.java) { verify(bad) }
            }
        }
    }

    @Test fun failedTrialRecoversOriginalAtEveryRenameAndOnRetry() {
        for (step in 0..3) {
            val root = Files.createTempDirectory("messenger-trial").toFile()
            try {
                val current = File(root, "signal").apply { mkdir() }
                val next = File(root, "signal.restore").apply { mkdir() }
                val old = File(root, "signal.old")
                File(current, "identity").writeText("previous")
                File(next, "identity").writeText("candidate")
                when (step) {
                    1 -> check(current.renameTo(old))
                    2, 3 -> RestorePolicy.beginTrial(root)
                }
                if (step == 3) check(current.renameTo(next))
                assertThrows(IllegalStateException::class.java) {
                    RestorePolicy.undoTrial(root) { error("interrupted database rollback") }
                }
                var restored = false
                RestorePolicy.undoTrial(root) {
                    assertEquals("previous", File(current, "identity").readText())
                    restored = true
                }
                assertTrue(restored)
                assertFalse(old.exists())
                assertFalse(next.exists())
            } finally { root.deleteRecursively() }
        }
    }

    @Test fun hiddenHistoryAndLinkedFilesStayLocal() {
        val secret = ByteArray(32) { it.toByte() }
        val filter = VaultArchiveFilter(secret)
        fun include(store: String, key: String, body: String = "{}") =
            filter.include(store, key, io.github.nahida4479.ripplo.mesh.Shared.seal(
                secret, body.toByteArray(), "$store/$key"))
        assertFalse(include("chats", "hidden", """{"vaultHidden":true}"""))
        assertTrue(include("chats", "ordinary"))
        assertFalse(include("messages", "id1", """{"chatId":"hidden","att":{"attId":"file"}}"""))
        assertTrue(include("messages", "id2", """{"chatId":"ordinary"}"""))
        assertFalse(include("blobs", "file"))
        assertFalse(include("kv", "ptr/file"))
        assertFalse(include("kv", "outbox/id1"))
        assertTrue(include("kv", "outbox/id2"))
        assertTrue(include("blobs", "other"))
    }

    private class Store(val records: MutableMap<String, ByteArray> = mutableMapOf()) : SignalCore.Storage {
        override fun get(key: String) = records[key]
        override fun put(key: String, value: ByteArray) { records[key] = value }
        override fun delete(key: String) { records.remove(key) }
    }

    @Test fun restoredIdentityNeedsFreshSessionAndCanSendAgain() {
        val store = Store()
        val alice = SignalCore(store)
        val bob = SignalCore(Store())
        alice.init()
        val card = bob.init()
        val tag = alice.addContact(card)
        bob.open(alice.seal(tag, byteArrayOf(1)))
        assertTrue(store.records.keys.any { it.startsWith("session:") })
        val export = store.records.filterKeys { it in RestorePolicy.identityFields }
        assertFalse(export.keys.any { it.startsWith("session:") })
        val expected = Ids.ripploId(MessageDigest.getInstance("SHA-256").digest(alice.identityKey()))
        assertEquals(expected, RestorePolicy.identity(export))
        val restored = SignalCore(Store(export.toMutableMap()))
        restored.init()
        assertArrayEquals(alice.identityKey(), restored.identityKey())
        assertThrows(IllegalArgumentException::class.java) { restored.seal(tag, byteArrayOf(2)) }
        restored.addContact(card)
        assertArrayEquals(byteArrayOf(3), bob.open(restored.seal(tag, byteArrayOf(3))).plaintext)
    }

    @Test fun rotatedCardRestoresWithoutOldKeysOrPendingInvitations() {
        val store = Store()
        var clock = System.currentTimeMillis()
        val core = SignalCore(store) { clock }
        val original = core.init()
        val peer = SignalCore(Store())
        core.inviteBundle(peer.identityKey())
        val before = RestorePolicy.identity(SignalPreKeys.backup(store))
        clock += SignalPreKeys.PERIOD
        val current = core.init()
        val export = SignalPreKeys.backup(store)
        assertFalse(current.contentEquals(original))
        assertEquals(before, RestorePolicy.identity(export))
        assertEquals(RestorePolicy.identityFields.toSet(), export.keys)
        val restored = SignalCore(Store(export.toMutableMap())) { clock }
        assertArrayEquals(current, restored.init())
        val tag = peer.addContact(current)
        assertArrayEquals(byteArrayOf(5), restored.open(peer.seal(tag, byteArrayOf(5))).plaintext)
    }

    @Test fun missingOrMixedIdentitiesAreRejected() {
        val first = Store()
        val second = Store()
        SignalCore(first).init()
        SignalCore(second).init()
        for (name in RestorePolicy.identityFields) {
            assertThrows(BackupFormat.BackupException::class.java) { RestorePolicy.identity(first.records - name) }
        }
        for (name in listOf("spk:1", "kyber:1")) {
            val mixed = first.records + (name to second.records.getValue(name))
            assertThrows(BackupFormat.BackupException::class.java) { RestorePolicy.identity(mixed) }
        }
    }

    @Test fun localPairingsAndRecoveryFlagsNeverTravelWithHistory() {
        for (key in listOf("ultraVault/notes", "ultraVault/room/test", "ultraVault/alternate", "ultraVault/attempts", "nostr-reserve-v1/slot", "btReference/self/peer", "smpReceipts/a/b", "smpFallback/a", "smpFallback/a/b", "resetPeer/x", "needsSessionReset"))
            assertTrue(RestorePolicy.omit("kv", key))
        assertTrue(RestorePolicy.omit("kv", "xfSource231/opaque-id"))
        assertFalse(RestorePolicy.omit("kv", "profile"))
        assertFalse(RestorePolicy.omit("messages", "needsSessionReset"))
    }

    @Test fun innerRowMustBeAuthenticAndBelongToItsConversation() {
        val key = ByteArray(32) { it.toByte() }
        val value = io.github.nahida4479.ripplo.mesh.Shared.seal(key,
            """{"id":"one","chatId":"chat"}""".toByteArray(), "messages/one")
        fun verify(id: String, chat: String) = RestorePolicy.authenticateRow(key, "messages", id, chat, value)
        verify("one", "chat")
        assertThrows(BackupFormat.BackupException::class.java) { verify("two", "chat") }
        assertThrows(BackupFormat.BackupException::class.java) { verify("one", "other") }
        value[0] = (value[0] + 1).toByte()
        assertThrows(BackupFormat.BackupException::class.java) { verify("one", "chat") }
    }

    @Test fun interruptedCodeAdoptionKeepsJournalAndPreviousIdentityUntilRetry() {
        for (committed in listOf(false, true)) {
            val root = Files.createTempDirectory("messenger-code").toFile()
            try {
                File(root,"signal").mkdir()
                File(root,"signal.restore").mkdir()
                val steps = mutableListOf<String>()
                if (committed) {
                    assertThrows(IllegalStateException::class.java) {
                        RestorePolicy.finish(root, true, { error("preference write failed") }) {
                            steps.add("cleared")
                        }
                    }
                    assertTrue(File(root,"signal.old").isDirectory)
                    assertTrue(steps.isEmpty())
                }
                RestorePolicy.finish(root, committed, { steps.add("adopted") }) {
                    steps.add("cleared")
                }
                assertEquals(if (committed) listOf("adopted","cleared") else listOf("cleared"), steps)
                assertFalse(File(root,"signal.old").exists())
            } finally { root.deleteRecursively() }
        }
    }

    @Test fun interruptedSwapResumesAtEitherRenameOrRollsBackBeforeCommit() {
        for (step in 0..3) {
            val root = Files.createTempDirectory("messenger-restore").toFile()
            try {
                val current = File(root, "signal").apply { mkdir() }
                val next = File(root, "signal.restore").apply { mkdir() }
                val old = File(root, "signal.old")
                File(current,"identity").writeText("old")
                File(next,"identity").writeText("new")
                if (step >= 2) check(current.renameTo(old))
                if (step >= 3) check(next.renameTo(current))
                if (step > 0) assertThrows(IllegalStateException::class.java) {
                    RestorePolicy.finish(root, true) { error("interrupted key commit") }
                }
                var writes = 0
                RestorePolicy.finish(root, step > 0) { writes++ }
                assertEquals(1, writes)
                assertFalse(next.exists())
                assertFalse(old.exists())
                assertEquals(if (step > 0) "new" else "old", File(current,"identity").readText())
            } finally { root.deleteRecursively() }
        }
    }
}
