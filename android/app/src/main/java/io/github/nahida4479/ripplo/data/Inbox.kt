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

internal class Inbox(private val file: File, private val pageClock: () -> Long = System::nanoTime) {
    constructor(ctx: Context) : this(File(ctx.filesDir, "mesh_inbox.bin"))

    class Item(val packet: ByteArray, source: String) {
        val from = if (raw(source)) source.substring(RAW_END) else source
        var alertPending = from.startsWith(ALERT_PENDING)
            internal set
        fun opened(): Boolean = from.startsWith(OPENED)
        val receipt: String? = token(source)
    }

    companion object {
        const val MAX = 2000
        private const val RESERVE = 200
        private const val RECOVERY_NS = 300_000_000_000L
        private const val MAX_ITEM = 1 shl 20
        // Preserve the existing UTF / length / encrypted bytes format. Neither
        // '!' nor '.' can start the standard Base64 call IDs used by Opener.
        const val OPENED = "~"
        private const val RETAINED = "~!"
        private const val ALERT_PENDING = "~?"
        private fun retained(from: String) = from.startsWith(RETAINED) || from.startsWith(ALERT_PENDING)
        // Preserve the original sender after the fixed-width local UUID.
        private const val RAW = "~:"
        private const val RAW_END = 38
        private fun raw(s: String) = s.startsWith(RAW) && s.length >= RAW_END
        private fun token(s: String): String? = when {
            raw(s) -> s.substring(RAW.length, RAW_END)
            retained(s) -> s.substring(RETAINED.length)
            else -> null
        }
        private const val DONE = "~."
    }

    private var count = -1
    private var discarded = 0
    private var compactAfter = 128
    private val byteLimit = Int.MAX_VALUE.toLong() - MAX_ITEM - 65541L
    private val pending = HashMap<String, Long>()
    private val rawLeases = HashSet<String>()
    private val leased = HashSet<String>()
    private val retried = HashSet<String>()
    private val lateRetries = HashSet<String>()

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
    private class Row(val from: String, val offset: Long, val size: Int, val tag: Int) {
        val receipt = token(from)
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
                        val tag = if (classifyChunks && !from.startsWith(OPENED) &&
                            size in (Packet.HEADER + 1)..Packet.MAX_PACKET &&
                            input.readUnsignedShort() == (0x100 or Packet.DATA) &&
                            input.skipBytes(Packet.HEADER - 2) == Packet.HEADER - 2)
                            input.readUnsignedByte() else -1
                        input.seek(offset + size)
                        if (from.startsWith(DONE)) {
                            skipped++
                            continue
                        }
                        val item = Row(from, offset, size, tag)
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
            watch.remove(it)
            rawLeases.remove(it)
            return leased.remove(it)
        }
        return append(item.packet, item.from, MAX)
    }

    @Synchronized
    fun hasRoom(): Boolean = load() && count < MAX && prepareAppend()

    // Keep offsets representable by DataOutputStream.size. A temporarily
    // unavailable staging file must not prevent a bounded append to the journal.
    // Bound dead space by both the live row count and the file size. Large
    // backlogs should not be copied in full for every four 32-row pages.
    private fun compactDue(): Boolean {
        if (discarded < compactAfter) return false
        return discarded >= count / 2 || file.length() >= 8L * 1024 * 1024
    }

    private fun prepareAppend(): Boolean {
        val full = file.length() > byteLimit || discarded >= 768 || (discarded >= 256 && compactDue())
        if (!full && !compactDue()) return true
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
    fun storeLeased(sealed: ByteArray, alert: Boolean = false, handoff: Boolean = false): Item? {
        val token = UUID.randomUUID().toString()
        val item = Item(sealed, (if (alert) ALERT_PENDING else RETAINED) + token)
        // Only the bridge may borrow space while raw originals await history ACK.
        // Bound overlap to one page, even for an already full legacy file.
        val extra = if (handoff) minOf(32, rawLeases.size) else 0
        if (!append(sealed, item.from, MAX + extra)) return null
        leased.add(token)
        watch[token] = pageClock() + RECOVERY_NS
        return item
    }

    @Synchronized
    fun removeCall(callId: String?) {
        if (callId.isNullOrEmpty()) return
        val rows = readAll() ?: return
        replace(rows.filterNot { it.receipt == null && it.from == OPENED + callId })
    }

    @Synchronized
    fun add(packet: ByteArray, from: String): Boolean {
        val tracked = packet.size in (Packet.HEADER + 1)..Packet.MAX_PACKET &&
            packet[0].toInt() == 1 && packet[1].toInt() == Packet.DATA &&
            (packet[Packet.HEADER].toInt() == 1 || packet[Packet.HEADER].toInt() == 3)
        val source = if (tracked) RAW + UUID.randomUUID() + from else from
        // Reserve a final 16 raw slots for text even under control floods.
        // Opened records and calls retain their separate 128 slots.
        val reserve = when {
            !tracked -> RESERVE
            packet[Packet.HEADER].toInt() == 3 -> 144
            else -> 128
        }
        if (!append(packet, source, MAX - reserve)) return false
        if (tracked) more = true
        return true
    }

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
                if (token(from) != null) stream.fd.sync()
            }
            token(from)?.let { pending[it] = start + 3 }
            count++
            true
        } catch (_: IOException) {
            count = -1
            false
        }
    }

    // Change only the fixed-width delivery marker after notification dispatch.
    // On crash the encrypted record remains eligible for normal alert policy.
    @Synchronized
    fun alerted(item: Item) {
        val token = item.receipt ?: return
        if (!item.alertPending || token !in leased) return
        val offset = pending[token] ?: return
        try {
            RandomAccessFile(file, "rw").use {
                it.seek(offset)
                it.writeByte('!'.code)
            }
            item.alertPending = false
        } catch (_: IOException) {
            // Already dispatched in this process. Do not ring twice on handoff.
            item.alertPending = false
        }
    }

    private var blockedOnKey = false
    private var retryRewrite = false
    private var failures = 0
    private fun postpone() {
        failures = minOf(failures + 1, 9)
        more = true
    }
    private var more = false
    private val page = HashSet<String>()
    // Keep ownership through a grace period for late history commits. Only
    // retry twice per attachment with the original UUID, then wait for reattach.
    private val watch = LinkedHashMap<String, Long>()
    private val replayed = HashSet<String>()
    private val exhausted = HashSet<String>()
    private var pageStarted = 0L

    // A stalled callback must not indefinitely block unrelated rows.
    // Keep leases intact so late callbacks still confirm the original token.
    @Synchronized
    fun pageDelay(): Long? {
        if (page.isEmpty()) return null
        return (60000L - (pageClock() - pageStarted) / 1000000L).coerceAtLeast(0L)
    }
    @Synchronized
    fun recoveryDelay(): Long? {
        val deadline = watch.values.minOrNull() ?: return null
        val remaining = (deadline - pageClock() + 999999L) / 1000000L
        // An overdue row may be behind a key or foreground barrier.
        return if (remaining <= 0L) 30000L else remaining
    }

    private val deferredUntil = HashMap<String, Long>()

    // Keep an asynchronous yield between pages. Only rewrite failures need
    // the longer delay. A pending page remains owned until its callbacks end.
    @Synchronized
    fun drainDelay(): Long? = when {
        !needsDrain() -> null
        failures > 0 -> minOf(300000L, 1500L shl (failures - 1))
        else -> 40L
    }

    @Synchronized
    fun needsDrain() = more && page.isEmpty()

    @Synchronized
    fun drain(restart: Boolean = false, retainedOnly: Boolean = false, acceptData: Boolean = false, waitingForKey: Boolean = false): List<Item> {
        require(!restart || !retainedOnly)
        if (restart) {
            watch.clear()
            replayed.clear()
            exhausted.clear()
            rawLeases.clear()
            leased.clear()
            retried.clear()
            lateRetries.clear()
            page.clear()
            deferredUntil.clear()
            awaitingKey.clear()
        }
        if (page.isNotEmpty()) {
            if (pageDelay() != 0L) return emptyList()
            page.clear()
        }
        val at = pageClock()
        // A late confirm can still retire the token until this synchronized
        // drain selects it again. Never expire a token on a failed disk read.
        blockedOnKey = false
        more = false
        if (count == 0) { failures = 0; return emptyList() }
        val rows = readAll(classifyChunks = retainedOnly || acceptData) ?: run {
            postpone()
            return emptyList()
        }
        var blocked = false
        val selected = ArrayList<Row>()
        var bytes = 0
        val now = System.nanoTime()
        deferredUntil.entries.removeAll { now - it.value >= 0L }
        // Only a handoff may append past MAX. After a crash, commit those
        // already opened copies before trying to stage more raw packets.
        val overflow = if (acceptData && count > MAX) rows.drop(MAX) else emptyList()
        // A page timeout is not a storage reservation. While the handoff
        // reserve is occupied, never open another raw packet. A late commit
        // below reschedules the ordered drain, even after the page expires.
        val recover = overflow.isNotEmpty() && overflow.all { retained(it.from) }
        // If the overflow is entirely in flight, release capacity by committing
        // earlier sealed history copies. Never open raw rows without space.
        val candidates = when {
            !recover -> rows
            overflow.any { it.receipt !in leased || (watch[it.receipt] ?: Long.MAX_VALUE) <= at } -> overflow
            else -> rows.take(MAX).filter { retained(it.from) }
        }
        for (row in candidates) {
            val receipt = row.receipt
            if (receipt in deferredUntil || (receipt in leased &&
                    (watch[receipt] ?: Long.MAX_VALUE) > at)) continue
            // Calls and attachment chunks stay on disk for foreground replay.
            // Sealed messages, transfer controls and unknown records still
            // form ordering barriers, including after process death.
            if (retainedOnly && raw(row.from) && !acceptData) {
                blocked = waitingForKey
                break
            }
            if (retainedOnly && row.receipt == null) {
                if (row.tag == 2 || (row.from.startsWith(OPENED) && row.from.length > OPENED.length)) continue
                // Only an attached background consumer with a usable key
                // can process sealed DATA and transfer controls in order.
                if (row.tag != 1 && row.tag != 3) break
                if (!acceptData) {
                    blocked = waitingForKey
                    break
                }
            }
            if ((retainedOnly && acceptData && selected.size >= 32) || bytes + row.size > MAX_ITEM) {
                more = true
                break
            }
            selected.add(row)
            bytes += row.size
        }
        if (recover && selected.isNotEmpty()) more = true
        blockedOnKey = blocked
        if (selected.isEmpty()) {
            if (blocked) postpone() else failures = 0
            return emptyList()
        }
        // Commit raw leases before sending anything across the Flutter bridge.
        // On restart the same token and peer are recovered from the journal.
        val promoted = if (acceptData) rows.filter { it.tag == 1 || it.tag == 3 }
            .associateWith { Row(RAW + UUID.randomUUID() + it.from, it.offset, it.size, it.tag) }
            else emptyMap()
        val items = try {
            RandomAccessFile(file, "r").use { input ->
                selected.map { row ->
                    input.seek(row.offset)
                    val data = ByteArray(row.size)
                    input.readFully(data)
                    Item(data, (promoted[row] ?: row).from)
                }
            }
        } catch (_: IOException) {
            postpone()
            return emptyList()
        }
        val consume = selected.filter { it.receipt == null && it !in promoted }.toHashSet()
        val result = if (consume.isNotEmpty() || promoted.isNotEmpty()) {
            val keep = rows.filterNot { it in consume }.map { promoted[it] ?: it }
            // Only try alternate staging after a failed pass. Never consume a
            // legacy record without atomically replacing its journal first.
            if (replace(keep) || (retryRewrite &&
                        replace(keep, alternate = true))) {
                retryRewrite = false
                items
            } else {
                postpone()
                retryRewrite = true
                items.take(selected.takeWhile { it.receipt != null }.size)
            }
        } else {
            if (!more && compactDue()) replace(rows)
            retryRewrite = false
            items
        }
        if (!retryRewrite) {
            if (blocked) postpone() else failures = 0
        }
        if (more) pageStarted = pageClock()
        for (item in result) item.receipt?.let {
            if (!item.opened()) rawLeases.add(it)
            if (!leased.add(it) && !replayed.add(it)) exhausted.add(it)
            armRecovery(it)
            if (more) page.add(it)
        }
        return result
    }

    private fun armRecovery(token: String) {
        if (token in exhausted) {
            watch.remove(token)
        } else {
            // Five minutes for the first retry, then another fifteen.
            watch[token] = pageClock() + RECOVERY_NS * (if (token in replayed) 3 else 1)
        }
    }

    // Mark one record in place instead of rewriting the full inbox per message.
    // Unconfirmed records survive process death. A replay after a history commit
    // is deduplicated by sender + message id in the encrypted Dart database.
    @Synchronized
    fun release(receipt: String): Boolean {
        if (!leased.remove(receipt)) return false
        watch.remove(receipt)
        rawLeases.remove(receipt)
        // Do not immediately refill the next page with the same failed rows.
        // The targeted recovery can still lease them, as can a fresh attach.
        if (page.remove(receipt)) {
            deferredUntil[receipt] = System.nanoTime() + 300_000_000_000L
        }
        return true
    }

    // Share the bounded retry budget between Dart storage and native open errors.
    @Synchronized
    fun storageRetry(receipt: String): Boolean? {
        if (!release(receipt)) return null
        deferredUntil[receipt] = System.nanoTime() + 300_000_000_000L
        return when {
            receipt !in retried -> false
            allowLateRetry(receipt) -> true
            else -> null
        }
    }

    // A key/read failure is not a consumer detach. Move past this row
    // and request at most one targeted retry until the next attachment.
    @Synchronized
    fun keyAvailable(): Boolean {
        val rawReady = blockedOnKey
        if (rawReady) {
            blockedOnKey = false
            failures = 0
            more = true
        }
        val ready = rawReady || awaitingKey.any { it in pending && it !in leased }
        for (id in awaitingKey) deferredUntil.remove(id)
        awaitingKey.clear()
        return ready
    }

    private val awaitingKey = HashSet<String>()

    @Synchronized
    fun deferOpen(receipt: String, missingKey: Boolean = false): Boolean {
        if (!release(receipt)) return false
        if (missingKey) awaitingKey.add(receipt) else awaitingKey.remove(receipt)
        deferredUntil[receipt] = System.nanoTime() + 300_000_000_000L
        return receipt !in retried
    }

    @Synchronized
    fun allowLateRetry(receipt: String): Boolean =
        receipt in pending && receipt !in leased && receipt in retried && lateRetries.add(receipt)

    // One extra attempt per attachment after Dart exhausted its own retries.
    // Read only the original sealed row, never unrelated calls or legacy frames.
    @Synchronized
    fun retryReleased(receipt: String, late: Boolean = false): Item? {
        if (receipt in leased || !load()) return null
        if (late) {
            if (receipt !in lateRetries || deferredUntil.remove(receipt) == null) return null
        } else if (receipt in retried) return null
        val offset = pending[receipt] ?: return null
        val item = try {
            RandomAccessFile(file, "r").use { input ->
                // pending points at '!' after the two-byte UTF length and '~'.
                input.seek(offset - 3)
                val from = input.readUTF()
                if (token(from) != receipt) return null
                val size = input.readInt()
                if (size !in Packet.HEADER..MAX_ITEM) return null
                val bytes = ByteArray(size)
                input.readFully(bytes)
                Item(bytes, from)
            }
        } catch (_: IOException) {
            return null // Leave the record for a normal drain.
        }
        if (!item.opened()) rawLeases.add(receipt)
        leased.add(receipt)
        armRecovery(receipt)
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
        watch.remove(receipt)
        rawLeases.remove(receipt)
        page.remove(receipt)
        exhausted.remove(receipt)
        replayed.remove(receipt)
        pending.remove(receipt)
        awaitingKey.remove(receipt)
        deferredUntil.remove(receipt)
        retried.remove(receipt)
        lateRetries.remove(receipt)
        if (count > MAX) more = true
        count--
        discarded++
        if (count == 0 && file.delete()) {
            discarded = 0
            compactAfter = 128
        }
        return true
    }
}
