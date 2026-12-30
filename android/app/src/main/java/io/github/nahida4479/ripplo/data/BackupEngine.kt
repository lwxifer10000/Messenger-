package io.github.nahida4479.ripplo.data

import androidx.core.net.toUri
import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.github.nahida4479.ripplo.crypto.SignalFileStore
import io.github.nahida4479.ripplo.mesh.Shared
import org.json.JSONObject
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class BackupEngine(ctx: Context) {
    internal class Secrets(val code: String, val salt: ByteArray, val key: ByteArray)

    internal class Staged(val rows: NativeStore) {
        var meta: String? = null
        var dbKey: ByteArray? = null
        var salt: ByteArray? = null
        var digits: String? = null
        val signal: MutableMap<String, ByteArray> = LinkedHashMap()
    }

    private val ctx: Context = ctx.applicationContext
    private val rng = SecureRandom()

    fun prefs(): SharedPreferences = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun enabled(): Boolean = prefs().getString("wrapped", null) != null

    private fun wrapKey(): SecretKey? {
        val ks = KeyStore.getInstance("AndroidKeyStore")
        ks.load(null)
        if (!ks.containsAlias(ALIAS)) {
            val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            kg.init(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            kg.generateKey()
        }
        return ks.getKey(ALIAS, null) as SecretKey?
    }

    fun enable(): String {
        val code = buildString { repeat(CODE_DIGITS) { append(rng.nextInt(10)) } }
        val salt = ByteArray(16)
        rng.nextBytes(salt)
        record(wrap(code, salt), false)
        return code
    }

    fun prepare(st: Staged): String = wrap(checkNotNull(st.digits), checkNotNull(st.salt))

    // Restore can repeat this after a crash. Never prune the previous identity's
    // last archive as part of the restored identity's first automatic backup.
    fun record(wrapped: String, restored: Boolean) {
        val change = prefs().edit().putString("wrapped", wrapped).remove("lastAt")
        // The folder permission belongs to the old local account. Do not
        // silently export the restored identity to that destination.
        val folder = if (restored) prefs().getString("folder", null) else null
        if (restored) change.remove("lastError").remove("managedBackup").remove("managedName")
            .remove("folder").remove("folderName")
        check(change.commit())
        if (restored) BackupJobService.sync(ctx)
        if (folder != null) {
            try {
                ctx.contentResolver.releasePersistableUriPermission(
                    folder.toUri(),
                    android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        android.content.Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
            } catch (_: SecurityException) {
                // Already revoked. No reference remains in the backup preferences.
            }
        }
    }

    private fun wrap(code: String, salt: ByteArray): String {
        val key = BackupFormat.pbkdf2(code.toByteArray(StandardCharsets.US_ASCII), salt, ITERATIONS, 32)
        val plain = ByteBuffer.allocate(CODE_DIGITS + 16 + 32)
            .put(code.toByteArray(StandardCharsets.US_ASCII)).put(salt).put(key).array()
        try {
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.ENCRYPT_MODE, wrapKey())
            val blob = c.iv + c.doFinal(plain)
            val encoded = Base64.encodeToString(blob, Base64.NO_WRAP)
            val reopened = unwrap(encoded)
            try {
                check(reopened.contentEquals(plain))
            } finally {
                reopened.fill(0)
            }
            return encoded
        } finally {
            plain.fill(0)
            key.fill(0)
        }
    }

    private fun unwrap(s: String): ByteArray {
        val blob = Base64.decode(s, Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, wrapKey(), GCMParameterSpec(128, blob, 0, 12))
        return c.doFinal(blob, 12, blob.size - 12)
    }

    fun secrets(): Secrets? {
        val p = unwrap(prefs().getString("wrapped", null) ?: return null)
        try {
            check(p.size == CODE_DIGITS + 16 + 32)
            return Secrets(
                String(p, 0, CODE_DIGITS, StandardCharsets.US_ASCII),
                p.copyOfRange(CODE_DIGITS, CODE_DIGITS + 16),
                p.copyOfRange(CODE_DIGITS + 16, p.size),
            )
        } finally { p.fill(0) }
    }

    fun write(out: OutputStream, meta: String, dbKey: ByteArray, s: Secrets, signal: SignalFileStore, rows: NativeStore) {
        BackupArchive.write(out, meta, dbKey, s.key, BackupFormat.header(ITERATIONS, s.salt),
            io.github.nahida4479.ripplo.crypto.SignalPreKeys.backup(signal)) { sink ->
            val filter = VaultArchiveFilter(dbKey)
            rows.forEachRow(backup = true) { store, key, idx, bytes ->
                if (filter.include(store, key, bytes)) sink(store, key, idx, bytes)
            }
        }
    }

    fun stage(input: InputStream, code: String): Staged {
        val digits = code.filter { it in '0'..'9' }
        if (digits.length != CODE_DIGITS) throw BackupFormat.BackupException(BackupFormat.BAD_CODE)
        val h = BackupFormat.readHeader(input)
        ctx.deleteDatabase(STAGING_DB)
        val st = Staged(NativeStore(ctx, STAGING_DB))
        val secret = digits.toByteArray(StandardCharsets.US_ASCII)
        val key = try {
            BackupFormat.pbkdf2(secret, h.salt, h.iterations, 32)
        } finally { secret.fill(0) }
        val r = BackupFormat.Reader(input, h, key)
        st.salt = h.salt
        st.digits = digits
        try {
            st.rows.writableDatabase.beginTransaction()
            while (true) {
                val rec = r.next() ?: break
                when {
                    rec.type == 1 && st.meta == null -> st.meta = String(rec.data, StandardCharsets.UTF_8)
                    rec.type == 2 && st.dbKey == null && rec.data.size == 32 -> st.dbKey = rec.data
                    rec.type == 3 -> {
                        val b = ByteBuffer.wrap(rec.data)
                        val name = str(b)
                        if (name.isEmpty() || st.signal.containsKey(name))
                            throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
                        // v1 archives may contain obsolete session and trust files.
                        if (name in RestorePolicy.identityFields) st.signal[name] = take(b, b.remaining())
                        rec.data.fill(0)
                    }
                    rec.type == 4 -> {
                        val b = ByteBuffer.wrap(rec.data)
                        val store = str(b)
                        val k = str(b)
                        if (b.remaining() < 2) throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
                        val il = b.short.toInt() and 0xffff
                        val idx = if (il == 0xFFFF) null else String(take(b, il), StandardCharsets.UTF_8)
                        if (RestorePolicy.omit(store, k)) continue
                        val dbKey = st.dbKey ?: throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
                        if (st.rows.has(store, k)) throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
                        val value = BackupArchive.portable(store, k, take(b, b.remaining()), dbKey)
                        RestorePolicy.authenticateRow(dbKey, store, k, idx, value)
                        st.rows.put(store, k, idx, value)
                    }
                    else -> throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
                }
            }
            val dbKey = st.dbKey ?: throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
            try {
                val id = RestorePolicy.identity(st.signal)
                val meta = JSONObject(requireNotNull(st.meta))
                if (meta.has("ripploId")) require(meta.getString("ripploId") == id)
                val blob = Base64.decode(requireNotNull(st.rows.get("kv", "profile")), Base64.NO_WRAP)
                val profile = JSONObject(String(Shared.open(dbKey, blob, "kv/profile"), Charsets.UTF_8))
                require(profile.getString("name").isNotBlank())
                st.rows.get("kv", "settings")?.let {
                    JSONObject(String(Shared.open(dbKey, Base64.decode(it, Base64.NO_WRAP), "kv/settings"), Charsets.UTF_8))
                }
            } catch (_: Exception) {
                throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
            }
            // Commit the reset instruction WITH the history, even if the Dart
            // process dies before receiving the restore callback.
            val marker = RestorePolicy.RESET
            st.rows.put("kv", marker, null, Shared.seal(dbKey, "{}".toByteArray(), "kv/$marker"))
            st.rows.writableDatabase.setTransactionSuccessful()
            st.rows.writableDatabase.endTransaction()
            return st
        } catch (e: Exception) {
            runCatching { if (st.rows.writableDatabase.inTransaction()) st.rows.writableDatabase.endTransaction() }
            discard(st)
            throw e
        } finally {
            r.clear()
            key.fill(0)
        }
    }

    // stage() has already read the complete archive, checked every frame,
    // validated the identity and authenticated the original encrypted rows.
    // No preferences, active records, sessions or identity are installed here.
    fun verify(st: Staged, request: JSONObject): JSONObject {
        val key = checkNotNull(st.dbKey)
        val audit = BackupInspection(RestorePolicy.identity(st.signal), request, st.rows::stagedBlobSize)
        st.rows.inspectStagedRows { store, id, _, bytes ->
            val plain = Shared.open(key, bytes, "$store/$id")
            try {
                val row = JSONObject(String(plain, Charsets.UTF_8))
                if (store == "chats") audit.chat(id, row) else audit.message(row)
            } finally {
                plain.fill(0)
            }
        }
        return audit.report { id -> st.rows.get("blobs", id) }
    }

    fun discard(st: Staged) {
        st.dbKey?.fill(0)
        st.signal.values.forEach { it.fill(0) }
        st.signal.clear()
        st.digits = null
        try {
            st.rows.close()
        } catch (ignored: RuntimeException) {
        }
        ctx.deleteDatabase(STAGING_DB)
    }

    companion object {
        const val ITERATIONS = 600000
        const val STAGING_DB = "restore-staging.db"
        private const val ALIAS = "ripplo_backup_wrap"
        private const val PREFS = "ripplo_backup"
        private const val CODE_DIGITS = 30

        private fun take(b: ByteBuffer, len: Int): ByteArray {
            if (len < 0 || len > b.remaining()) throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
            val o = ByteArray(len)
            b.get(o)
            return o
        }

        private fun str(b: ByteBuffer): String {
            if (b.remaining() < 2) throw BackupFormat.BackupException(BackupFormat.BAD_FILE)
            return String(take(b, b.short.toInt() and 0xffff), StandardCharsets.UTF_8)
        }
    }
}


// NativeStore reads chats, then messages, then all remaining rows inside
// one snapshot. Keep only identifiers here, never decrypted message bodies.
internal class VaultArchiveFilter(private val dbKey: ByteArray) {
    private val hidden = mutableSetOf<String>()
    private val omitted = mutableSetOf<String>()

    fun include(store: String, key: String, bytes: ByteArray): Boolean {
        fun json(): JSONObject {
            val plain = Shared.open(dbKey, bytes, "$store/$key")
            return try { JSONObject(String(plain, Charsets.UTF_8)) } finally { plain.fill(0) }
        }
        when (store) {
            "chats" -> if (json().optBoolean("vaultHidden")) {
                hidden.add(key)
                return false
            }
            "messages" -> if (hidden.isNotEmpty()) {
                val msg = json()
                if (msg.getString("chatId") in hidden) {
                    omitted.add("kv/outbox/$key")
                    msg.optJSONObject("att")?.optString("attId")?.takeIf { it.isNotEmpty() }?.let {
                        omitted.add("blobs/$it")
                        omitted.add("kv/ptr/$it")
                    }
                    return false
                }
            }
        }
        return "$store/$key" !in omitted
    }
}
