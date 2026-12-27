package io.github.nahida4479.ripplo.data

import io.github.nahida4479.ripplo.commitChanges
import androidx.core.net.toUri
import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import io.github.nahida4479.ripplo.mesh.Shared
import org.json.JSONObject
import java.io.*
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.*

internal class BackupExport(
    private val context: Context,
    private val cancelled: () -> Boolean = { false },
    private val backupProgress: (String) -> Unit = {}
) {
    private val engine = BackupEngine(context)
    private fun backup() = engine

    companion object {
        val gate = Any()
        fun backupName(): String =
            "Ripplo-backup-" + SimpleDateFormat("yyyyMMdd-HHmm", Locale.US).format(Date()) + ".rbk"
        fun due(now: Long, last: Long) = now - last !in 0 until 86400000L
    }

    fun displayName(doc: Uri): String? {
        try {
            context.contentResolver.query(doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null).use { c ->
                if (c != null && c.moveToFirst()) return c.getString(0)
            }
        } catch (ignored: RuntimeException) {
        }
        return null
    }

    private inner class Counting(o: OutputStream) : FilterOutputStream(o) {
        var n = 0L

        override fun write(b: Int) {
            if (cancelled()) throw InterruptedIOException()
            out.write(b)
            n++
        }

        override fun write(b: ByteArray, off: Int, len: Int) {
            if (cancelled()) throw InterruptedIOException()
            out.write(b, off, len)
            n += len
        }
    }

    fun writeBackup(raw: OutputStream, metadata: JSONObject): Long {
        val s = backup().secrets() ?: throw IllegalStateException("not_enabled")
        val key = Shared.dbKey(context)
        val out = Counting(BufferedOutputStream(raw, 65536))
        val meta = metadata.toString()
        try {
            backupProgress("writing")
            val signal = Shared.signalStore(context)
            val rows = Shared.db(context)
            if (Build.VERSION.SDK_INT >= 35) {
                backup().write(out, meta, key, s, signal, rows)
            } else {
                // Older SQLite APIs hold a writer lock. Never keep it through
                // a slow provider call. Unlink the encrypted spool immediately.
                val tmp = File.createTempFile("bk-", ".enc", context.cacheDir)
                try {
                    FileInputStream(tmp).use { input ->
                        FileOutputStream(tmp).buffered(65536).use { encrypted ->
                            check(tmp.delete())
                            backup().write(encrypted, meta, key, s, signal, rows)
                        }
                        out.use { input.copyTo(it, 65536) }
                    }
                } finally {
                    if (tmp.exists()) check(tmp.delete())
                }
            }
            return out.n
        } catch (e: BackupFormat.BackupException) {
            if (e.code == BackupFormat.BAD_FILE) throw BackupFormat.BackupException("invalid_source").also { it.initCause(e) }
            throw e
        } finally {
            key.fill(0)
            s.key.fill(0)
        }
    }

    fun created(name: String, size: Long): JSONObject {
        val r = JSONObject()
        r.put("ok", true)
        r.put("name", name)
        r.put("size", size)
        return r
    }

    fun writeToFolder(folder: String, metadata: JSONObject): JSONObject {
        val cr = context.contentResolver
        val tree = folder.toUri()
        val treeId = DocumentsContract.getTreeDocumentId(tree)
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, treeId)
        val sp = backup().prefs()
        check(sp.getString("folder", null) == folder)
        // Never delete by display name. Old fixed-name backups, manual exports
        // and files from another installation are not managed by this rotation.
        val oldName = sp.getString("managedName", null)
        val old = sp.getString("managedBackup", null)?.let(Uri::parse)
        val name = backupName().removeSuffix(".rbk") + "-" + java.util.UUID.randomUUID() + ".rbk"
        val tmp = DocumentsContract.createDocument(cr, parent, "application/octet-stream", "$name.tmp")
            ?: error("folder_unavailable")
        check(tmp != old)
        val sum = MessageDigest.getInstance("SHA-256")
        var renamed = false
        var published: Uri? = null
        var recorded = false
        try {
            val size = cr.openOutputStream(tmp, "wt").use { raw ->
                writeBackup(java.security.DigestOutputStream(checkNotNull(raw), sum), metadata)
            }
            backupProgress("checking")
            val done = BackupRotation.publish(old, {
                val result = try {
                    DocumentsContract.renameDocument(cr, tmp, name)
                } catch (_: UnsupportedOperationException) {
                    null
                }
                if (result != null) {
                    renamed = true
                    published = result
                    result
                } else {
                    // Android document providers need not implement rename.
                    // Copy only to a newly created, unique document, then
                    // verify the final URI under the same rotation policy.
                    val target = DocumentsContract.createDocument(cr, parent, "application/octet-stream", name)
                        ?: error("folder_unavailable")
                    check(target != old && target != tmp)
                    published = target
                    checkNotNull(cr.openInputStream(tmp)).use { source ->
                        checkNotNull(cr.openOutputStream(target, "wt")).use { out ->
                            check(source.copyTo(out, 65536) == size) { "incomplete_backup" }
                        }
                    }
                    check(DocumentsContract.deleteDocument(cr, tmp))
                    renamed = true
                    target
                }
            }, { checkNotNull(cr.openInputStream(it)) }, sum.digest(), { uri ->
                check(!cancelled())
                recorded = sp.commitChanges { putString("managedBackup", uri.toString()).putString("managedName", name)
                    .remove("lastError").putLong("lastAt", System.currentTimeMillis()) }
                recorded
            }, { previous ->
                if (oldName != null && previous.authority == tree.authority &&
                    DocumentsContract.isTreeUri(previous) && DocumentsContract.getTreeDocumentId(previous) == treeId &&
                    displayName(previous) == oldName) {
                    check(DocumentsContract.deleteDocument(cr, previous))
                }
            })
            return created(displayName(done) ?: name, size)
        } catch (failure: Exception) {
            val unused = setOfNotNull(if (!renamed) tmp else null, if (!recorded) published else null)
            for (file in unused) if (file != old) try {
                check(DocumentsContract.deleteDocument(cr, file))
            } catch (cleanup: Exception) {
                failure.addSuppressed(cleanup)
            }
            throw failure
        }
    }

}
