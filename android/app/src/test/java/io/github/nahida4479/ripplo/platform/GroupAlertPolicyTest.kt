package io.github.nahida4479.ripplo.platform

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class GroupAlertPolicyTest {
    @Test fun authorMustStillHavePermissionAtTheCorrectEpoch() {
        val chat = JSONObject().put("owner", "a").put("posting", "staff")
        val msg = JSONObject().put("epoch", 2)
        fun allowed() = GroupAlertPolicy.allowed(chat, "x", "me", msg, 100L)
        assertFalse(allowed())
        chat.put("roles", JSONObject().put("x", "moderator"))
        assertTrue(allowed())
        chat.put("muteUntil", JSONObject().put("x", 101))
        assertFalse(allowed())
        chat.remove("muteUntil")
        chat.put("joined", JSONObject().put("me", 3))
        assertFalse(allowed())
        msg.put("epoch", 3)
        assertTrue(allowed())
        chat.put("recoverAuthority", true)
        assertFalse(allowed())
    }
}
