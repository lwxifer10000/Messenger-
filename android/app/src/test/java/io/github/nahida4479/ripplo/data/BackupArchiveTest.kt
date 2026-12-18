package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.crypto.SignalCore
import io.github.nahida4479.ripplo.crypto.SignalPreKeys
import io.github.nahida4479.ripplo.mesh.Shared
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.security.MessageDigest
import org.junit.Assert.*
import org.junit.Test

class BackupArchiveTest {
    private class Store : SignalCore.Storage {
        val records = mutableMapOf<String, ByteArray>()
        override fun get(key: String) = records[key]
        override fun put(key: String, value: ByteArray) { records[key] = value }
        override fun delete(key: String) { records.remove(key) }
    }
    private val identity = Store().let { SignalCore(it).init(); SignalPreKeys.backup(it) }
    private val salt = ByteArray(16) { it.toByte() }
    private val key = BackupFormat.pbkdf2("1234567890".repeat(3).toByteArray(), salt, BackupEngine.ITERATIONS, 32)
    private val header = BackupFormat.header(BackupEngine.ITERATIONS, salt)
    private val db = ByteArray(32) { (it + 10).toByte() }
    private val profile = Shared.seal(db, """{"name":"Test"}""".toByteArray(), "kv/profile")

    @Test fun versionOneRoundTripWithoutAndWithHistory() {
        for (n in listOf(0, 3000)) {
            val out = ByteArrayOutputStream()
            val expected = mutableMapOf<String, ByteArray>()
            fun hash(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes)
            BackupArchive.write(out, "{}", db, key, header, identity) { row ->
                fun add(store: String, id: String, data: ByteArray, index: String? = null) {
                    val path = "$store/$id"
                    expected[path] = hash(data)
                    row(store, id, index, Shared.seal(db, data, path))
                }
                add("kv", "profile", """{"name":"Test"}""".toByteArray())
                add("kv", "settings", """{"lang":"ro"}""".toByteArray())
                row("kv", "smpFallback/me", null, profile)
                row("kv", "rtcCalls/me/peer", null, profile)
                expected["kv/rtcCalls/me/peer"] = hash("""{"v":1,"mode":"off"}""".toByteArray())
                if (n > 0) {
                    add("contacts", "p", """{"name":"Radu"}""".toByteArray())
                    add("chats", "g", """{"members":["p","me"]}""".toByteArray())
                    repeat(n) { i ->
                        add("messages", "$i", """{"id":"$i","chatId":"g","text":"șț😀$i"}""".toByteArray(), "g")
                    }
                    add("blobs", "file", ByteArray(6 * 1024 * 1024 + 19) { it.toByte() })
                }
            }
            val file = out.toByteArray()
            fun read(secret: ByteArray) = file.inputStream().let {
                BackupFormat.Reader(it, BackupFormat.readHeader(it), secret)
            }
            assertThrows(BackupFormat.BackupException::class.java) { read(ByteArray(32)).next() }
            val reader = read(key)
            assertEquals(1, reader.next()!!.type)
            assertArrayEquals(db, reader.next()!!.data)
            fun ByteBuffer.bytes(n: Int) = ByteArray(n).also { get(it) }
            fun ByteBuffer.size() = short.toInt() and 65535
            fun ByteBuffer.text() = String(bytes(size()), Charsets.UTF_8)
            val keys = mutableMapOf<String, ByteArray>()
            while (true) {
                val record = reader.next() ?: break
                val b = ByteBuffer.wrap(record.data)
                if (record.type == 3) {
                    val name = b.text()
                    keys[name] = b.bytes(b.remaining())
                    continue
                }
                assertEquals(4, record.type)
                val store = b.text()
                val id = b.text()
                val len = b.size()
                val idx = if (len == 65535) null else String(b.bytes(len), Charsets.UTF_8)
                val value = b.bytes(b.remaining())
                RestorePolicy.authenticateRow(db, store, id, idx, value)
                val path = "$store/$id"
                assertArrayEquals(expected.remove(path), hash(Shared.open(db, value, path)))
            }
            assertTrue(expected.isEmpty())
            assertEquals(RestorePolicy.identity(identity), RestorePolicy.identity(keys))
        }
    }

    @Test fun failedSnapshotCannotBecomeAuthenticatedPrefix() {
        val out = ByteArrayOutputStream()
        assertThrows(IOException::class.java) {
            BackupArchive.write(out, "{}", db, key, header, identity) { row ->
                row("kv", "profile", null, profile)
                row("blobs", "a", null, Shared.seal(db, ByteArray(1500000), "blobs/a"))
                throw IOException("interrupted")
            }
        }
        val input = out.toByteArray().inputStream()
        val r = BackupFormat.Reader(input, BackupFormat.readHeader(input), key)
        assertThrows(BackupFormat.BackupException::class.java) { while (r.next() != null) { /* consume */ } }
    }

    @Test fun corruptSourceCannotDisplaceRestorableArchive() {
        for (mode in listOf("missing", "corrupt", "mismatch")) {
            val error = assertThrows(BackupFormat.BackupException::class.java) {
                BackupArchive.write(ByteArrayOutputStream(), "{}", db, key, header, identity) { row ->
                    if (mode == "corrupt") row("kv", "profile", null, profile.copyOf(20))
                    if (mode == "mismatch") row("messages", "b", "c", profile)
                }
            }
            assertEquals("invalid_source", error.code)
        }
    }

    @Test fun providerReturningZeroDoesNotSpinForever() {
        val source = object : java.io.InputStream() {
            override fun read(): Int = -1
            override fun read(b: ByteArray, off: Int, len: Int): Int = 0
        }
        assertThrows(BackupFormat.BackupException::class.java) { BackupFormat.readHeader(source) }
    }
}
