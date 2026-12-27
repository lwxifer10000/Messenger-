package io.github.nahida4479.ripplo.mesh

import io.github.nahida4479.ripplo.commitChanges
import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.github.nahida4479.ripplo.crypto.SignalCore
import io.github.nahida4479.ripplo.crypto.SignalFileStore
import io.github.nahida4479.ripplo.data.NativeStore
import io.github.nahida4479.ripplo.data.BackupEngine
import io.github.nahida4479.ripplo.data.RestorePolicy
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.json.JSONObject

internal object Shared {
    private const val KEY_ALIAS = "ripplo_db_wrap"
    private var signalStoreInstance: SignalFileStore? = null
    private var signalCoreInstance: SignalCore? = null
    @Volatile internal var onSessionChanged: ((String?) -> Unit)? = null
    private var nativeStoreInstance: NativeStore? = null
    private var cachedKey: ByteArray? = null
    private var restoreChecked = false
    private var coldStart = true
    private const val NEXT_BACKUP = "restore_backup_wrapped"
    private const val NEXT_KEY = "restore_wrapped"
    private const val NEXT_MARKER = "restore_marker"

    // A wrapped candidate key and the unique sealed reset row form the
    // journal. No plaintext key or contact information is stored here.
    private fun recover(ctx: Context) {
        if (restoreChecked) return
        // Called under the Shared monitor, before stage() can create a new database.
        if (coldStart) {
            ctx.deleteDatabase(BackupEngine.STAGING_DB)
            coldStart = false
        }
        val prefs = ctx.getSharedPreferences("ripplo_keys", Context.MODE_PRIVATE)
        val pending = rawDb(ctx).pendingRestore()
        if (pending != null) {
            if (pending.accepted) {
                // A crash after the decision may interrupt either preference
                // write. Both writes are repeatable and the journal stays put.
                check(prefs.commitChanges { putString("dbkey", pending.key) })
                BackupEngine(ctx).record(pending.backup, true)
                rawDb(ctx).finishRestore()
            } else {
                RestorePolicy.undoTrial(ctx.filesDir) { rawDb(ctx).rollbackRestore() }
                reset()
            }
        }
        val marker = prefs.getString(NEXT_MARKER, null)
        if (marker != null) {
            val wrapped = checkNotNull(prefs.getString(NEXT_KEY, null))
            val committed = rawDb(ctx).get("kv", RestorePolicy.RESET) == marker
            // Older versions did not write the wrapped backup secret.
            val backup = prefs.getString(NEXT_BACKUP, null)
            RestorePolicy.finish(ctx.filesDir, committed, adopt = {
                if (backup != null) BackupEngine(ctx).record(backup, true)
            }) {
                check(prefs.commitChanges {
                    remove(NEXT_KEY).remove(NEXT_MARKER).remove(NEXT_BACKUP)
                    if (committed) putString("dbkey", wrapped)
                })
            }
            reset()
        } else {
            // Previous launch stopped before the journal or after key commit.
            File(ctx.filesDir, "signal.restore").deleteRecursively()
            if (File(ctx.filesDir, "signal").isDirectory) File(ctx.filesDir, "signal.old").deleteRecursively()
        }
        restoreChecked = true
    }

    @Synchronized
    fun installRestore(ctx: Context, st: BackupEngine.Staged, backup: String, token: String) {
        recover(ctx)
        val db = rawDb(ctx)
        check(db.pendingRestore() == null)
        val next = File(ctx.filesDir, "signal.restore")
        val previous = File(ctx.filesDir, "signal.old")
        check(!next.exists() || next.deleteRecursively())
        check(!previous.exists() || previous.deleteRecursively())
        val key = checkNotNull(st.dbKey)
        val store = SignalFileStore.at(next, key)
        try {
            for ((k, v) in st.signal) store.put(k, v)
            SignalCore(store).init()
            // Exercise the destination Keystore before displacing local data.
            val wrapped = wrapDbKey(key)
            val reopened = unwrapDbKey(wrapped)
            try {
                check(reopened.contentEquals(key))
            } finally {
                reopened.fill(0)
            }
            db.trialRestore(st.rows, token, wrapped, backup)
            RestorePolicy.beginTrial(ctx.filesDir)
            reset()
            cachedKey = key.copyOf()
        } catch (e: Exception) {
            restoreChecked = false
            recover(ctx)
            throw e
        }
    }

    @Synchronized
    fun resolveRestore(ctx: Context, token: String, accept: Boolean) {
        val db = rawDb(ctx)
        val pending = db.pendingRestore() ?: run { check(!accept); return }
        check(pending.token == token && (!pending.accepted || accept))
        if (accept && !pending.accepted) db.acceptRestore(token)
        restoreChecked = false
        recover(ctx)
    }

    @Synchronized
    fun restoring(ctx: Context): Boolean {
        recover(ctx)
        return rawDb(ctx).pendingRestore() != null
    }

    private fun wrapKey(): SecretKey? {
        val ks = KeyStore.getInstance("AndroidKeyStore")
        ks.load(null)
        if (!ks.containsAlias(KEY_ALIAS)) {
            val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            kg.init(
                KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            kg.generateKey()
        }
        return ks.getKey(KEY_ALIAS, null) as SecretKey?
    }

    @JvmStatic
    @Throws(Exception::class)
    fun wrapDbKey(key: ByteArray): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, wrapKey())
        val iv = c.iv
        val ct = c.doFinal(key)
        return Base64.encodeToString(iv + ct, Base64.NO_WRAP)
    }

    @JvmStatic
    @Synchronized
    @Throws(Exception::class)
    fun dbKey(ctx: Context): ByteArray {
        recover(ctx)
        val cached = cachedKey
        if (cached != null) return cached.copyOf()
        val key = loadKey(ctx)
        cachedKey = key
        return key.copyOf()
    }

    @Throws(Exception::class)
    @Synchronized
    fun metadataKey(ctx: Context): ByteArray = loadKey(ctx, "index_key_v2")

    private fun loadKey(ctx: Context, slot: String = "dbkey"): ByteArray {
        val sp = ctx.getSharedPreferences("ripplo_keys", Context.MODE_PRIVATE)
        val stored = sp.getString(slot, null)
        if (stored == null) {
            val key = ByteArray(32)
            SecureRandom().nextBytes(key)
            check(sp.commitChanges { putString(slot, wrapDbKey(key)) })
            return key
        }
        return unwrapDbKey(stored)
    }

    private fun unwrapDbKey(stored: String): ByteArray {
        val blob = Base64.decode(stored, Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, wrapKey(), GCMParameterSpec(128, blob, 0, 12))
        return c.doFinal(blob, 12, blob.size - 12)
    }

    @JvmStatic
    @Synchronized
    @Throws(Exception::class)
    fun signalStore(ctx: Context): SignalFileStore {
        recover(ctx)
        val existing = signalStoreInstance
        if (existing != null) return existing
        val store = SignalFileStore(ctx.filesDir, dbKey(ctx))
        signalStoreInstance = store
        return store
    }

    @JvmStatic
    @Synchronized
    @Throws(Exception::class)
    fun signal(ctx: Context): SignalCore {
        recover(ctx)
        val existing = signalCoreInstance
        if (existing != null) return existing
        val core = SignalCore(signalStore(ctx))
        core.onSessionChanged = { tag -> onSessionChanged?.invoke(tag) }
        signalCoreInstance = core
        return core
    }

    @JvmStatic
    @Synchronized
    fun db(ctx: Context): NativeStore {
        recover(ctx)
        return rawDb(ctx)
    }

    private fun rawDb(ctx: Context): NativeStore {
        val existing = nativeStoreInstance
        if (existing != null) return existing
        val store = NativeStore(ctx.applicationContext, "ripplo.db")
        nativeStoreInstance = store
        return store
    }

    @JvmStatic
    @Synchronized
    private fun reset() {
        cachedKey?.fill(0)
        cachedKey = null
        signalStoreInstance = null
        signalCoreInstance = null
        runCatching { onSessionChanged?.invoke(null) }
    }

    @JvmStatic
    @Throws(Exception::class)
    fun seal(key: ByteArray, plain: ByteArray, aad: String): ByteArray {
        val nonce = ByteArray(12)
        SecureRandom().nextBytes(nonce)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        c.updateAAD(aad.toByteArray(Charsets.UTF_8))
        return nonce + c.doFinal(plain)
    }

    @JvmStatic
    @Throws(Exception::class)
    fun open(key: ByteArray, sealedBytes: ByteArray, aad: String): ByteArray {
        if (sealedBytes.size < 12 + 16) throw IllegalArgumentException("short")
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, sealedBytes, 0, 12))
        c.updateAAD(aad.toByteArray(Charsets.UTF_8))
        return c.doFinal(sealedBytes, 12, sealedBytes.size - 12)
    }

    // A missing row is different from a failed authenticated read. Privacy
    // decisions need the latter to propagate rather than enable previews.
    fun readRow(ctx: Context, key: ByteArray, store: String, rowKey: String): JSONObject? {
        val b64 = db(ctx).get(store, rowKey) ?: return null
        val plain = open(key, Base64.decode(b64, Base64.NO_WRAP), "$store/$rowKey")
        return JSONObject(String(plain, Charsets.UTF_8))
    }

    @JvmStatic
    fun row(ctx: Context, key: ByteArray, store: String, rowKey: String): JSONObject? =
        try { readRow(ctx, key, store, rowKey) } catch (_: Exception) { null }
}
