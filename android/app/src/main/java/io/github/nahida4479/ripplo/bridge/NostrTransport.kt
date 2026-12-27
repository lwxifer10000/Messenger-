package io.github.nahida4479.ripplo.bridge

import java.net.URI
import java.security.MessageDigest
import java.time.Duration
import java.util.Base64
import kotlinx.coroutines.async
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.delay
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import rust.nostr.sdk.*

// Android may reuse the same loopback port after a Tor service restart.
data class NostrGateway(val port: Int, val bindingId: Int)

/** Only sealed Messenger packets cross this boundary. Relay OK is not a receipt. */
internal class NostrTransport(
    private val keys: Keys,
    peerHex: String,
    relay: RelayUrl,
    private val authenticate: Boolean,
    additional: List<RelayUrl> = emptyList(),
    private val verifiedSocks: (() -> NostrGateway)? = null,
) {
    // A full first page would otherwise permanently starve older gifts.
    private val relays = listOf(relay) + additional
    private val olderThrough = arrayOfNulls<ULong>(relays.size)
    private val pendingPage = BooleanArray(relays.size)
    private val historyReads = IntArray(relays.size)
    init { require(relays.size <= 3 && relays.distinct().size == relays.size) }

    // Per peer and relay. Only a failed connection delays further uploads.
    // Always check every mailbox: a sibling may not have received a copy.
    // Do not propagate SDK error strings containing network addresses or public keys.
    internal class RelayUnavailable(errors: Collection<String>) : IllegalStateException("relay unavailable") {
        private companion object {
            val gatewayStatus = Regex("""\bhttp(?:/\d(?:\.\d)?)?(?: error| status(?: code)?)?[: ]+(50[234])\b""")
        }
        val categories = errors.map { reason ->
            val detail = reason.lowercase()
            val status = gatewayStatus.find(detail)?.groupValues?.get(1)
            when {
                "certificate" in detail || "tls" in detail -> "TLS"
                "dns" in detail || "lookup" in detail -> "DNS"
                "proxy" in detail || "socks" in detail -> "proxy"
                "retry-after" in detail -> "backoff"
                status != null -> "HTTP $status"
                detail == "disconnected" -> "disconnected"
                "refused" in detail -> "refused"
                "unreachable" in detail -> "unreachable"
                "timeout" in detail || "timed out" in detail -> "timeout"
                else -> "unknown"
            }
        }.toSet().ifEmpty { setOf("unknown") }
    }
    internal fun transientRelays(failures: Map<Int, Throwable>): List<Int> =
        failures.filterValues { it is RelayUnavailable && it.categories.singleOrNull() in setOf("HTTP 502", "HTTP 503", "HTTP 504") }.keys.toList()

    private val retryAt = arrayOfNulls<Long>(relays.size)

    @Synchronized private fun markConnection(index: Int, connected: Boolean) {
        retryAt[index] = if (connected) null else System.nanoTime() + 30_000_000_000L
    }

    @Synchronized internal fun readyForUpload(): List<Int> {
        val now = System.nanoTime()
        return relays.indices.filter { i -> retryAt[i]?.let { now - it >= 0L } != false }
    }

    // Convert only a deadline owned by this operation. An enclosing policy
    // change, lock, shutdown or cancellation must still unwind the session.
    internal suspend fun <T : Any> relayDeadline(
        millis: Long, operation: suspend CoroutineScope.() -> T
    ): T = withTimeoutOrNull(millis, operation) ?: throw RelayUnavailable(listOf("timeout"))

    private val operationTimeout get() = if (verifiedSocks == null) 18000L else 40000L

    // Parent cancellation (lock, policy change, disconnection) always wins.
    private suspend fun <T: Any> across(
        upload: Boolean = false,
        useful: (T) -> Boolean = { true },
        action: suspend (Int) -> T
    ): List<T> = relayDeadline(operationTimeout) {
        val all = relays.indices.toList()
        val preferred = if (upload) readyForUpload().ifEmpty { all } else all
        val deadline = System.nanoTime() + operationTimeout * 1_000_000L
        suspend fun CoroutineScope.attempt(indices: List<Int>): List<Result<T>> {
            val started = System.nanoTime()
            val tasks = indices.map { index ->
                async {
                    try { Result.success(action(index)) } catch (e: Exception) {
                        currentCoroutineContext().ensureActive()
                        Result.failure<T>(e)
                    }
                }
            }
            // Reads need every page. For writes only, allow time for replication
            // after a positive relay OK without waiting for a stalled sibling.
            if (upload && tasks.size > 1) {
                val pending = tasks.toMutableList()
                while (pending.size > 1) {
                    val done = select<Deferred<Result<T>>> {
                        pending.forEach { task -> task.onAwait { task } }
                    }
                    pending.remove(done)
                    val accepted = done.await()
                    if (accepted.isFailure) continue
                    val now = System.nanoTime()
                    val elapsed = (now - started) / 1_000_000L
                    val grace = if (verifiedSocks == null) elapsed.coerceIn(500L, 2000L)
                                else elapsed.coerceIn(1000L, 3000L)
                    val budget = minOf(grace, (deadline - now) / 1_000_000L - 250L)
                    if (withTimeoutOrNull(budget) { pending.awaitAll() } == null) {
                        currentCoroutineContext().ensureActive()
                        pending.forEach { it.cancel() }
                    }
                    return listOf(accepted)
                }
            }
            // Preserve index order for failure classification and retry.
            return tasks.awaitAll()
        }
        val first = attempt(preferred)
        val results = first.mapNotNull { it.getOrNull() }
        if (results.any(useful)) return@relayDeadline results
        // An empty mailbox cannot rule out a packet held only by a sibling
        // whose handshake failed. Preserve the successful empty page.
        val failures = preferred.zip(first).mapNotNull { (index, result) ->
            result.exceptionOrNull()?.let { index to it }
        }.toMap().toMutableMap()
        // A recovered relay may be the last usable route during a handover.
        if (preferred.size < all.size) {
            val rest = all - preferred
            val second = attempt(rest)
            val backup = second.mapNotNull { it.getOrNull() }
            if (backup.isNotEmpty()) return@relayDeadline backup
            rest.zip(second).forEach { (index, result) ->
                failures[index] = checkNotNull(result.exceptionOrNull())
            }
        }
        // Retry only an unavailable WebSocket handshake, never an ambiguous
        // write. Re-enter connected() to verify the current Tor listener.
        val transient = transientRelays(failures)
        if (transient.isNotEmpty()) {
            val wait = kotlin.random.Random.nextLong(2500L, 3501L)
            val remaining = (deadline - System.nanoTime()) / 1_000_000L
            if (results.isNotEmpty() && remaining <= wait + 1000L) return@relayDeadline results
            delay(wait)
            val retry = if (results.isEmpty()) attempt(transient) else {
                val budget = (deadline - System.nanoTime()) / 1_000_000L - 250L
                withTimeoutOrNull(budget) { attempt(transient) } ?: return@relayDeadline results
            }
            val recovered = retry.mapNotNull { it.getOrNull() }
            if (recovered.isNotEmpty()) return@relayDeadline recovered
            transient.zip(retry).forEach { (index, result) ->
                failures[index] = checkNotNull(result.exceptionOrNull())
            }
        }
        if (results.isNotEmpty()) return@relayDeadline results
        if (failures.values.all { it is RelayUnavailable }) {
            throw RelayUnavailable(failures.values.flatMap { (it as RelayUnavailable).categories })
        }
        throw failures.values.first { it !is RelayUnavailable }
    }

    fun close() {
        signer.close()
        peer.close()
        author.close()
        keys.close()
    }

    private val author = keys.publicKey()
    private val peer = PublicKey.parse(peerHex)
    private val signer = NostrSigner.keys(keys)

    init {
        require(peerHex.matches(Regex("[a-f0-9]{64}")) && author != peer)
    }

    companion object {
        const val MAX_BYTES = 14000
        private const val WEEK = 604800L

        fun endpoint(raw: String): RelayUrl {
            require(raw.length in 9..512)
            val u = URI(raw)
            require(u.scheme == "wss" && !u.host.isNullOrBlank() &&
                u.userInfo == null && u.fragment == null && u.query == null &&
                (u.port == -1 || u.port in 1..65535))
            return RelayUrl.parse(raw)
        }

        fun digest(bytes: ByteArray): String =
            MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    }

    private suspend fun <T : Any> connected(index: Int, action: suspend (Client, NostrGateway?) -> T): T = relayDeadline(if (verifiedSocks == null) 16000L else 26000L) {
        // Reconfirm the embedded listener for every read and write. ALL is
        // essential: the fixed WSS endpoints are not hidden services.
        val gateway = verifiedSocks?.invoke()
        val port = gateway?.port
        val client = if (port == null) Client(if (authenticate) signer else null)
        else {
            check(port in 1..65535)
            val connection = Connection().target(ConnectionTarget.ALL)
                .mode(ConnectionMode.Proxy("127.0.0.1", port.toUShort()))
            val builder = ClientBuilder().opts(ClientOptions().connection(connection))
            (if (authenticate) builder.signer(signer) else builder).build()
        }
        try {
            client.automaticAuthentication(authenticate)
            // Each client is scoped to one verified operation. Reconnect only
            // through across(), which checks the current Tor binding again.
            val options = RelayOptions().reconnect(false)
            val scoped = if (port == null) options else options.connectionMode(
                ConnectionMode.Proxy("127.0.0.1", port.toUShort()))
            try {
                client.addRelayWithOpts(relays[index], scoped)
            } finally {
                if (scoped !== options) scoped.close()
                options.close()
            }
            val result = client.tryConnect(Duration.ofSeconds(if (verifiedSocks == null) 5L else 10L))
            val online = result.success.isNotEmpty()
            currentCoroutineContext().ensureActive()
            // The handshake may span a network handover or a Tor restart.
            // Never use a stale client for EVENT/REQ or penalise the relay
            // for a local listener change.
            if (gateway != null && verifiedSocks() != gateway)
                throw RelayUnavailable(listOf("proxy"))
            currentCoroutineContext().ensureActive()
            if (!online) {
                markConnection(index, false)
                throw RelayUnavailable(result.failed.values)
            }
            markConnection(index, true)
            action(client, gateway)
        } finally {
            withContext(NonCancellable) {
                try { client.shutdown() } finally { client.close() }
            }
        }
    }

    internal suspend fun wrap(frame: ByteArray, lifetime: Long = WEEK): Event {
        require(lifetime in 1..WEEK)
        require(frame.size in 1..MAX_BYTES && frame.first() == 1.toByte())
        val content = "MR1." + Base64.getEncoder().encodeToString(frame)
        val rumor = EventBuilder.privateMsgRumor(peer, content).build(author)
        val expires = Timestamp.fromSecs((System.currentTimeMillis() / 1000 + lifetime).toULong())
        return giftWrap(signer, peer, rumor, listOf(Tag.expiration(expires)))
    }

    suspend fun send(frame: ByteArray) {
        across(upload = true) { index ->
            // Use an independent NIP-59 wrapper for every authorized relay.
            wrap(frame).use { wrapped ->
                connected(index) { client, _ -> check(client.sendEvent(wrapped).success.isNotEmpty()) }
            }
        }
    }

    // Only the authenticated seal author can select the mailbox. Never infer
    // identity from a public p tag, an outer author or a claimed rumor author.
    internal suspend fun open(event: Event): ByteArray? {
        if (!event.verify() || event.isExpired() || event.kind().asU16() != 1059.toUShort()) return null
        val gift = UnwrappedGift.fromGiftWrap(signer, event)
        if (gift.sender() != peer) return null
        val rumor = gift.rumor()
        if (rumor.author() != peer || rumor.kind().asU16() != 14.toUShort()) return null
        if (rumor.tags().toVec().none { it.asVec() == listOf("p", author.toHex()) }) return null
        val now = System.currentTimeMillis() / 1000
        if (rumor.createdAt().asSecs() !in (now - WEEK).toULong()..(now + 300).toULong()) return null
        val text = rumor.content()
        if (!text.startsWith("MR1.") || text.length > 18672) return null
        return Base64.getDecoder().decode(text.substring(4)).takeIf {
            it.size in 1..MAX_BYTES && it.first() == 1.toByte()
        }
    }

    var hasOlderPage = false
        private set

    suspend fun read(skip: (String) -> Boolean): List<ByteArray> {
        pendingPage.fill(false)
        val before = olderThrough.copyOf()
        val pages = across<List<ByteArray>>(useful = { it.isNotEmpty() }) { index -> readPage(index, skip) }
        hasOlderPage = pendingPage.any { it } || olderThrough.indices.any { i ->
            olderThrough[i] != null && olderThrough[i] != before[i]
        }
        val batch = linkedMapOf<String, ByteArray>()
        // Every contributing page is revisited until its hashes are consumed.
        for (row in 0 until 8) for (page in pages) {
            val packet = page.getOrNull(row) ?: continue
            batch[digest(packet)] = packet
            if (batch.size == 8) return batch.values.toList()
        }
        return batch.values.toList()
    }

    private suspend fun readPage(index: Int, skip: (String) -> Boolean): List<ByteArray> = connected(index) { client, gateway ->
        val filter = Filter().kind(Kind(1059u)).pubkey(author).limit(128uL)
        // Long file recoveries can occupy hundreds of reads. Revisit the
        // newest page within the existing poll budget, independently per relay.
        val cursor = olderThrough[index]
        val refresh = cursor != null && historyReads[index] >= 4
        val page = if (cursor != null && !refresh) filter.until(Timestamp.fromSecs(cursor)) else filter
        // The pool-level fetch can hide a refused mailbox behind an empty
        // merged result. Query this relay directly so errors reach across().
        // The SDK returns partial results when its own timer expires. Cancel
        // earlier so a silent relay cannot move or clear the mailbox cursor.
        val events = client.relay(relays[index]).use { relay ->
            // Leave room for circuit setup and a slower EOSE on Tor.
            val mailboxMs = if (verifiedSocks == null) 5000L else 12000L
            val fetched = withTimeoutOrNull(mailboxMs) {
                relay.fetchEvents(page, Duration.ofMillis(mailboxMs + 5000L), ReqExitPolicy.ExitOnEose)
            } ?: throw RelayUnavailable(listOf("timeout"))
            // The SDK can also return partial results on a WebSocket close
            // before EOSE. Do not clear the history cursor on that short page.
            fetched.use {
                if (!relay.isConnected()) throw RelayUnavailable(listOf("disconnected"))
                it.toVec().take(128)
            }
        }
        try {
            val batch = linkedMapOf<String, ByteArray>()
            // A circuit may retire during a slow mailbox read. Do not advance
            // this relay's cursor or report it healthy on a replacement binding.
            currentCoroutineContext().ensureActive()
            if (gateway != null && verifiedSocks?.invoke() != gateway)
                throw RelayUnavailable(listOf("proxy"))
            for (event in events) {
                val packet = try {
                    open(event)
                } catch (_: NostrSdkException) {
                    // A foreign seal must not block other messages on a shared relay.
                    null
                } catch (_: IllegalArgumentException) {
                    null
                } ?: continue
                val hash = digest(packet)
                if (!skip(hash)) batch[hash] = packet
                if (batch.size == 8) break
            }
            // Opening a full page may span a Tor restart. Only the original
            // binding may commit progress or return frames to the inbox.
            currentCoroutineContext().ensureActive()
            if (events.isNotEmpty() && gateway != null && verifiedSocks?.invoke() != gateway)
                throw RelayUnavailable(listOf("proxy"))
            if (refresh) {
                historyReads[index] = 0
                pendingPage[index] = true
                return@connected batch.values.toList()
            }
            historyReads[index] = if (cursor == null) 0 else historyReads[index] + 1
            // Revisit this page until Messenger has persisted or deferred each frame.
            // Overlap the last second to avoid dropping ties at a page boundary.
            // Even a single relay may be interrupted before the caller
            // commits a short batch. Keep the cursor pinned until a fresh
            // read confirms consumption, then advance to the older page.
            pendingPage[index] = events.size == 128 && batch.size in 1..7
            if (batch.isEmpty()) {
                val oldest = events.minOfOrNull { it.createdAt().asSecs() }
                olderThrough[index] = if (events.size == 128 && oldest != null && oldest > 0uL) {
                    if (oldest == olderThrough[index]) oldest - 1uL else oldest
                } else null
            }
            batch.values.toList()
        } finally {
            // Release native handles even for skipped and unexamined events.
            events.forEach { it.close() }
        }
    }
}

/** One 20 MiB transfer can revisit over 3,400 sealed fragments while paging.
 * Keep a larger in-process index without rewriting that entire index to disk
 * for each fragment. The existing 512-entry on-disk format is unchanged.
 */
internal class NostrSeen {
    private val recent = LinkedHashSet<String>()
    private val saved = ArrayDeque<String>()

    fun restore(lines: List<String>) {
        for (hash in lines.takeLast(512)) {
            if (hash.length == 64 && recent.add(hash)) saved.addLast(hash)
        }
    }

    operator fun contains(hash: String) = hash in recent

    fun commit(hash: String, persist: (List<String>) -> Unit) {
        if (hash in recent) return
        persist((saved + hash).takeLast(512))
        if (saved.size == 512) saved.removeFirst()
        saved.addLast(hash)
        recent.add(hash)
        if (recent.size > 4096) recent.remove(recent.first())
    }
}
