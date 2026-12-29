package io.github.nahida4479.ripplo.platform

/** A single notification slot shared by the native inbox and the live relay.
 * An action is valid for just one presentation, even if an offer is re-shown. */
internal class IncomingRing(private val now: () -> Long) {
    data class Offer(val peer: String, val id: String, val title: String, val relay: Boolean, val until: Long, val allowLocked: Boolean = false)
    private val cancelled = linkedMapOf<Pair<String,String>,Long>()
    fun cancelLocal(peer: String, id: String) {
        cancelled[peer to id] = now() + 90000L
        if (cancelled.size > 128) cancelled.remove(cancelled.keys.first())
    }
    private var shown: Offer? = null
    private var key: String? = null

    fun show(offer: Offer, token: String): Boolean {
        cancelled.entries.removeAll { it.value <= now() }
        if (!offer.relay && cancelled.containsKey(offer.peer to offer.id)) return false
        if (offer.until <= now() || (shown?.until ?: 0L) > now() || token.isEmpty()) return false
        shown = offer
        key = token
        return true
    }

    fun peek(token: String?): Offer? =
        shown?.takeIf { token != null && key == token && now() < it.until }

    fun take(token: String?, peer: String, id: String? = null): Offer? {
        val offer = peek(token) ?: return null
        if (offer.peer != peer || (id != null && offer.id != id)) return null
        key = null
        return offer
    }

    fun finish(peer: String, id: String, relay: Boolean): Offer? {
        val current = shown ?: return null
        if (current.peer != peer || current.id != id || current.relay != relay) return null
        clear()
        return current
    }

    fun clear() {
        shown = null
        key = null
    }
}
