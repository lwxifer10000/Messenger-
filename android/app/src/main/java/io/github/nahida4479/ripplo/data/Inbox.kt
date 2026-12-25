package io.github.nahida4479.ripplo.data

import android.content.Context
import io.github.nahida4479.ripplo.mesh.Packet
import java.io.DataOutputStream
import java.io.EOFException
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.util.UUID

internal class Inbox(private val file: File) {
    constructor(ctx: Context) : this(File(ctx.filesDir, "mesh_inbox.bin"))

    class Item(val packet: ByteArray, val from: String) {
        fun opened(): Boolean = from.startsWith(OPENED)
        val receipt: String? = if (from.startsWith(RETAINED)) from.substring(RETAINED.length) else null
    }

    companion object {
        const val MAX = 2000
        private const val RESERVE = 200
        private const val MAX_ITEM = 1 shl 20
        // Preserve the existing UTF / length / encrypted bytes format. Neither
        // '!' nor '.' can start the standard Base64 call IDs used by Opener.
        const val OPENED = "~"
        private const val RETAINED = "~!"
        private const val DONE = "~."
    }

    private var count = -1
    private var discarded = 0
    private var compactAfter = 128
    private val byteLimit = Int.MAX_VALUE.toLong() - MAX_ITEM - 65541L
    private val pending = HashMap<String, Long>()
    private val leased = HashSet<String>()
    private val retried = HashSet<String>()

    private fun load(): Boolean = count >= 0 || readAll() != null

    // Preserve the unknown suffix byte-for-byte before repairing the queue.
    // Never guess record boundaries or truncate on an ordinary I/O failure.
    private fun isolateTail(input: RandomAccessFile, start: Long) {
        val copy = File.createTempFile("mesh_inbox_", ".damaged", file.parentFile)
        try {
            input.seek(start)
            FileOutputStream(copy).use { output ->
                val buffer = ByteArray(16384)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    output.write(buffer, 0, n)
                }
                output.fd.sync()
            }
        } catch (e: IOException) {
            copy.delete()
            throw e
        }
        input.setLength(start)
        input.fd.sync()
    }

    // A truncated final append must not hide every later message. A real I/O
    // error, unlike EOF, must never cause us to overwrite an unreadable file.
    private class Row(val from: String, val offset: Long, val size: Int, val chunk: Boolean) {
        val receipt = if (from.startsWith(RETAINED)) from.substring(RETAINED.length) else null
    }

    private fun readAll(classifyChunks: Boolean = false): List<Row>? {
        val rows = ArrayList<Row>()
        val offsets = HashMap<String, Long>()
        var skipped = 0
        try {
            if (file.exists()) RandomAccessFile(file, "rw").use { input ->
                while (input.filePointer < input.length()) {
                    val start = input.filePointer
                    try {
                        val from = input.readUTF()
                        val size = input.readInt()
                        if (size !in Packet.HEADER..MAX_ITEM) {
                            isolateTail(input, start)
                            break
                        }
                        val offset = input.filePointer
                        if (offset + size > input.length()) throw EOFException()
                        // DATA tag 2 only stages an attachment fragment by ID and
                        // index. Dart accepts its descriptor before or after it.
                        // Inspect the envelope only, never raw ciphertext as text.
                        val chunk = classifyChunks && !from.startsWith(OPENED) &&
                            size in (Packet.HEADER + 1)..Packet.MAX_PACKET &&
                            input.readUnsignedShort() == (0x100 or Packet.DATA) &&
                            input.skipBytes(Packet.HEADER - 2) == Packet.HEADER - 2 &&
                            input.readUnsignedByte() == 2
                        input.seek(offset + size)
                        if (from.startsWith(DONE)) {
                            skipped++
                            continue
                        }
                        val item = Row(from, offset, size, chunk)
                        rows.add(item)
                        // writeUTF writes two length bytes, followed by '~' and '!'.
                        item.receipt?.let { offsets[it] = start + 3 }
                    } catch (_: java.io.UTFDataFormatException) {
                        isolateTail(input, start)
                        break
                    } catch (_: EOFException) {
                        isolateTail(input, start)
                        break
                    }
                }
            }
        } catch (_: IOException) {
            return null
        }
        pending.clear()
        pending.putAll(offsets)
        discarded = skipped
        count = rows.size
        return rows
    }

    // Rewrite in the same directory, retaining the original until sync + rename.
    private fun replace(rows: List<Row>, alternate: Boolean = false): Boolean {
        val tmp = File(file.path + if (alternate) ".compact" else ".tmp")
        val offsets = HashMap<String, Long>()
        try {
            RandomAccessFile(file, "r").use { input ->
                FileOutputStream(tmp).use { stream ->
                    val out = DataOutputStream(stream)
                    val buffer = ByteArray(32768)
                    for (row in rows) {
                        row.receipt?.let { offsets[it] = out.size().toLong() + 3 }
                        out.writeUTF(row.from)
                        out.writeInt(row.size)
                        input.seek(row.offset)
                        var left = row.size
                        while (left > 0) {
                            val n = minOf(left, buffer.size)
                            input.readFully(buffer, 0, n)
                            out.write(buffer, 0, n)
                            left -= n
                        }
                    }
                    out.flush()
                    stream.fd.sync()
                }
            }
            if (!tmp.renameTo(file)) return false
        } catch (_: IOException) {
            return false
        } finally {
            if (tmp.isFile) tmp.delete()
        }
        pending.clear()
        pending.putAll(offsets)
        discarded = 0
        compactAfter = 128
        count = rows.size
        return true
    }

    @Synchronized
    fun requeue(item: Item): Boolean {
        // A retained record is already on disk. Only release the delivery lease.
        item.receipt?.let {
            // A bridge detach is not an exhausted storage retry.
            page.remove(it)
            return leased.remove(it)
        }
        return append(item.packet, item.from, MAX)
    }

    @Synchronized
    fun hasRoom(): Boolean = load() && count < MAX && prepareAppend()

    // Keep offsets representable by DataOutputStream.size. A temporarily
    // unavailable staging file must not prevent a bounded append to the journal.
    private fun prepareAppend(): Boolean {
        val full = file.length() > byteLimit || discarded >= 256
        if (!full && discarded < compactAfter) return true
        val rows = readAll() ?: return false
        if (replace(rows) || (full && replace(rows, alternate = true))) return file.length() <= byteLimit
        compactAfter = discarded + 16
        return file.length() <= byteLimit && discarded < 256
    }

    @Synchronized
    fun addOpened(sealedPacket: ByteArray, callId: String?, retain: Boolean = false): Boolean {
        val from = if (retain) RETAINED + UUID.randomUUID() else OPENED + callId.orEmpty()
        return append(sealedPacket, from, MAX)
    }

    // Append and acquire the delivery lease atomically. No history ACK is
    // possible until the encrypted bytes have reached durable storage.
    @Synchronized
    fun storeLeased(sealed: ByteArray): Item? {
        val token = UUID.randomUUID().toString()
        val item = Item(sealed, RETAINED + token)
        if (!append(sealed, item.from, MAX)) return null
        leased.add(token)
        return item
    }

    @Synchronized
    fun removeCall(callId: String?) {
        if (callId.isNullOrEmpty()) return
        val rows = readAll() ?: return
        replace(rows.filterNot { it.receipt == null && it.from == OPENED + callId })
    }

    @Synchronized
    fun add(packet: ByteArray, from: String): Boolean = append(packet, from, MAX - RESERVE)

    private fun append(packet: ByteArray, from: String, limit: Int): Boolean {
        if (!load() || count >= limit || packet.size !in Packet.HEADER..MAX_ITEM) return false
        if (!prepareAppend()) return false
        return try {
            val start = file.length()
            FileOutputStream(file, true).use { stream ->
                val out = DataOutputStream(stream)
                out.writeUTF(from)
                out.writeInt(packet.size)
                out.write(packet)
                out.flush()
                if (from.startsWith(RETAINED)) stream.fd.sync()
            }
            if (from.startsWith(RETAINED)) pending[from.substring(RETAINED.length)] = start + 3
            count++
            true
        } catch (_: IOException) {
            count = -1
            false
        }
    }

    private var retryRewrite = false
    private var more = false
    private val page = HashSet<String>()
    private val deferredUntil = HashMap<String, Long>()

    // Keep an asynchronous yield between pages. Only rewrite failures need
    // the longer delay. A pending page remains owned until its callbacks end.
    @Synchronized
    fun drainDelay(): Long? = when {
        !needsDrain() -> null
        retryRewrite -> 1500L
        else -> 40L
    }

    @Synchronized
    fun needsDrain() = more && page.isEmpty()

    @Synchronized
    fun drain(restart: Boolean = false, retainedOnly: Boolean = false): List<Item> {
        require(!restart || !retainedOnly)
        if (restart) {
            leased.clear()
            retried.clear()
            page.clear()
            deferredUntil.clear()
        }
        if (page.isNotEmpty()) return emptyList()
        more = false
        if (count == 0) return emptyList()
        val rows = readAll(classifyChunks = retainedOnly) ?: return emptyList()
        val selected = ArrayList<Row>()
        var bytes = 0
        val now = System.nanoTime()
        deferredUntil.entries.removeAll { now - it.value >= 0L }
        for (row in rows) {
            if (row.receipt in leased || row.receipt in deferredUntil) continue
            // Calls and attachment chunks stay on disk for foreground replay.
            // Sealed messages, transfer controls and unknown records still
            // form ordering barriers, including after process death.
            if (retainedOnly && row.receipt == null) {
                if (row.chunk || (row.from.startsWith(OPENED) && row.from.length > OPENED.length)) continue
                break
            }
            if (bytes + row.size > MAX_ITEM) {
                more = true
                break
            }
            selected.add(row)
            bytes += row.size
        }
        if (selected.isEmpty()) return emptyList()
        val items = try {
            RandomAccessFile(file, "r").use { input ->
                selected.map { row ->
                    input.seek(row.offset)
                    val data = ByteArray(row.size)
                    input.readFully(data)
                    Item(data, row.from)
                }
            }
        } catch (_: IOException) {
            return emptyList()
        }
        val consume = selected.filter { it.receipt == null }.toHashSet()
        val result = if (consume.isNotEmpty()) {
            val keep = rows.filterNot { it in consume }
            // Only try alternate staging after a failed pass. Never consume a
            // legacy record without atomically replacing its journal first.
            if (replace(keep) || (retryRewrite && selected.first().receipt == null &&
                        replace(keep, alternate = true))) {
                retryRewrite = false
                items
            } else {
                more = !retryRewrite
                retryRewrite = true
                items.takeWhile { it.receipt != null }
            }
        } else {
            if (!more && discarded > 0) replace(rows)
            items
        }
        for (item in result) item.receipt?.let {
            leased.add(it)
            if (more) page.add(it)
        }
        return result
    }

    // Mark one record in place instead of rewriting the full inbox per message.
    // Unconfirmed records survive process death. A replay after a history commit
    // is deduplicated by sender + message id in the encrypted Dart database.
    @Synchronized
    fun release(receipt: String): Boolean {
        if (!leased.remove(receipt)) return false
        // Do not immediately refill the next page with the same failed rows.
        // The targeted recovery can still lease them, as can a fresh attach.
        if (page.remove(receipt)) {
            deferredUntil[receipt] = System.nanoTime() + 300_000_000_000L
        }
        return true
    }

    // A key/read failure is not a consumer detach. Move past this row
    // and request at most one targeted retry until the next attachment.
    @Synchronized
    fun deferOpen(receipt: String): Boolean {
        if (!release(receipt)) return false
        deferredUntil[receipt] = System.nanoTime() + 300_000_000_000L
        return receipt !in retried
    }

    // One extra attempt per attachment after Dart exhausted its own retries.
    // Read only the original sealed row, never unrelated calls or legacy frames.
    @Synchronized
    fun retryReleased(receipt: String): Item? {
        if (receipt in leased || receipt in retried || !load()) return null
        val offset = pending[receipt] ?: return null
        val item = try {
            RandomAccessFile(file, "r").use { input ->
                // pending points at '!' after the two-byte UTF length and '~'.
                input.seek(offset - 3)
                val from = input.readUTF()
                if (from != RETAINED + receipt) return null
                val size = input.readInt()
                if (size !in Packet.HEADER..MAX_ITEM) return null
                val bytes = ByteArray(size)
                input.readFully(bytes)
                Item(bytes, from)
            }
        } catch (_: IOException) {
            return null // Leave the record for a normal drain.
        }
        leased.add(receipt)
        retried.add(receipt)
        return item
    }

    @Synchronized
    fun confirm(receipt: String): Boolean {
        if (receipt !in leased || !load()) return false
        val offset = pending[receipt] ?: return false
        try {
            RandomAccessFile(file, "rw").use { out ->
                out.seek(offset)
                out.writeByte('.'.code)
            }
        } catch (_: IOException) {
            // The same consumer retries only the marker, not the history write.
            return false
        }
        leased.remove(receipt)
        page.remove(receipt)
        pending.remove(receipt)
        deferredUntil.remove(receipt)
        retried.remove(receipt)
        count--
        discarded++
        if (count == 0 && file.delete()) {
            discarded = 0
            compactAfter = 128
        }
        return true
    }
}
