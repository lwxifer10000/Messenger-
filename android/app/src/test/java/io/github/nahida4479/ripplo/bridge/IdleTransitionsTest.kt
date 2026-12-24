package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.*
import org.junit.Test

class IdleTransitionsTest {
    @Test fun onlyExitsTriggerRecovery() {
        val transitions = IdleTransitions()
        assertFalse(transitions.update(false))
        repeat(30) {
            assertFalse(transitions.update(true))
            assertFalse(transitions.update(true))
            assertTrue(transitions.update(false))
            assertFalse(transitions.update(false))
        }
    }

    @Test fun unchangedRouteMustBeValidated() {
        val route = RouteChanges()
        assertFalse(route.usable)
        assertTrue(route.update(3, "wifi", false))
        assertFalse(route.usable)
        assertTrue(route.update(3, "wifi", true))
        assertTrue(route.usable)
        assertFalse(route.update(3, "wifi", true))
        assertTrue(route.update(null, "none", false))
        assertFalse(route.usable)
    }
}
