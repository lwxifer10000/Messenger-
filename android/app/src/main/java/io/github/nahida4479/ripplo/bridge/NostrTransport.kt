package io.github.nahida4479.ripplo.bridge

import java.net.URI
import java.security.MessageDigest
import java.time.Duration
import java.util.Base64
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import rust.nostr.sdk.*

/** Only sealed Messenger packets cross this boundary. Relay OK is not a receipt. */
internal class NostrTransport(
    private val keys: Keys,
    peerHex: String,
    relay: RelayUrl,
    private val authenticate: Boolean,
    additional: List<RelayUrl> = emptyList(),
) {
    // A full first page would otherwise permanently starve older gifts.
    private val relays = listOf(relay) + additional
    private val olderThrough = arrayOfNulls<ULong>(relays.size)
    private val pendingPage = BooleanArray(relays.size)
    init { require(relays.size <= 3 && relays.distinct().size == relays.size) }

    // One slow or unreachable relay cannot cancel a successful sibling.
    // Parent cancellation (lock, policy change, disconnection) still wins.
    private suspend fun <T: Any> across(action: suspend (Int) -> T): List<T> = coroutineScope {
        val results = relays.indices.map { index ->
            async {
                try { action(index) } catch (e: Exception) {
                    currentCoroutineContext().ensureActive()
                    if (relays.size == 1) throw e
                    null
                }
            }
        }.awaitAll().filterNotNull()
        check(results.isNotEmpty())
        results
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

    private suspend fun <T> connected(index: Int, action: suspend (Client) -> T): T = withTimeout(16000L) {
        val client = Client(if (authenticate) signer else null)
        try {
            client.automaticAuthentication(authenticate)
            client.addRelay(relays[index])
            check(client.tryConnect(Duration.ofSeconds(5)).success.isNotEmpty())
            action(client)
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
        across { index ->
            // Use an independent NIP-59 wrapper for every authorized relay.
            val wrapped = wrap(frame)
            connected(index) { check(it.sendEvent(wrapped).success.isNotEmpty()) }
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
        val pages = across { index -> readPage(index, skip) }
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

    private suspend fun readPage(index: Int, skip: (String) -> Boolean): List<ByteArray> = connected(index) { client ->
        val filter = Filter().kind(Kind(1059u)).pubkey(author).limit(128uL)
        val page = olderThrough[index]?.let { filter.until(Timestamp.fromSecs(it)) } ?: filter
        val events = client.fetchEvents(page, Duration.ofSeconds(5)).toVec().take(128)
        val batch = linkedMapOf<String, ByteArray>()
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
