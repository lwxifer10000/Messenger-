package io.github.nahida4479.ripplo.platform

import org.junit.Assert.*
import org.junit.Test

class IncomingRingTest {
    private var clock = 500L
    private val slots = IncomingRing { clock }
    private val relay = IncomingRing.Offer("peer", "call", "Messenger", true, 1000)
    private val local = relay.copy(relay = false)

    @Test fun delayedCommandsDoNotAffectNextCallFromSamePeer() {
        repeat(100) { index ->
            val old = relay.copy(id = "old-$index")
            val fresh = relay.copy(id = "new-$index")
            assertTrue(slots.show(old, "before-$index"))
            assertEquals(old, slots.finish(old.peer, old.id, true))
            assertTrue(slots.show(fresh, "after-$index"))
            assertNull(slots.finish(old.peer, old.id, true))
            assertNull(slots.take("before-$index", fresh.peer, fresh.id))
            assertEquals(fresh, slots.take("after-$index", fresh.peer, fresh.id))
            assertNull(slots.take("after-$index", fresh.peer, fresh.id))
            assertEquals(fresh, slots.finish(fresh.peer, fresh.id, true))
        }
    }

    @Test fun localCancellationSurvivesReorderingButDoesNotBlockRelay() {
        slots.cancelLocal("peer", "call")
        assertFalse(slots.show(local, "late"))
        assertTrue(slots.show(relay, "remote"))
        clock += 91000
        assertTrue(slots.show(local.copy(until = clock + 1), "fresh"))
    }

    @Test fun oneActionForTheExactOffer() {
        assertTrue(slots.show(relay, "one"))
        assertNull(slots.take("one", "other"))
        assertNull(slots.take("one", "peer", "other"))
        assertNull(slots.take(null, "peer"))
        assertNull(slots.take("old", "peer"))
        assertEquals(relay, slots.take("one", "peer"))
        assertNull(slots.peek("one"))
        assertNull(slots.take("one", "peer", "call"))
    }

    @Test fun simultaneousCallsCannotStealEachOthersSlot() {
        assertTrue(slots.show(local, "one"))
        assertFalse(slots.show(relay, "two"))
        assertNull(slots.finish("peer", "call", true))
        assertEquals(local, slots.peek("one"))
        assertEquals(local, slots.finish("peer", "call", false))
        assertTrue(slots.show(relay, "two"))
        assertNull(slots.finish("peer", "call", false))
        assertNull(slots.finish("other", "call", true))
        assertNull(slots.finish("peer", "old", true))
        assertEquals(relay, slots.peek("two"))
    }

    @Test fun expiredNotificationCannotAnswerOrDecline() {
        assertTrue(slots.show(relay, "old"))
        clock = relay.until
        assertNull(slots.take("old", relay.peer))
        assertFalse(slots.show(relay, "again"))
        assertTrue(slots.show(local.copy(until = 2000), "next"))
        assertNull(slots.take("old", relay.peer, relay.id))
    }

    @Test fun reopeningInBackgroundInvalidatesOldButtons() {
        assertTrue(slots.show(relay, "first"))
        slots.clear()
        assertTrue(slots.show(relay, "second"))
        assertNull(slots.take("first", relay.peer))
        assertEquals(relay, slots.take("second", relay.peer, relay.id))
        slots.clear()
        assertNull(slots.peek("second"))
    }
}
