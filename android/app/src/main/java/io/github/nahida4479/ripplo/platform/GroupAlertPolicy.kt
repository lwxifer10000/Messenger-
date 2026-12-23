package io.github.nahida4479.ripplo.platform

import org.json.JSONObject

/** Pre-notification filter. Dart independently authorizes the history write. */
internal object GroupAlertPolicy {
    fun allowed(chat: JSONObject, author: String, self: String, msg: JSONObject, now: Long): Boolean {
        if (chat.optBoolean("excluded") || chat.optBoolean("recoverAuthority")) return false
        val joined = chat.optJSONObject("joined")
        val epoch = msg.opt("epoch") ?: 0
        if (epoch !is Int && epoch !is Long) return false
        if ((epoch as Number).toLong() < maxOf(joined?.optLong(self) ?: 0L, joined?.optLong(author) ?: 0L)) return false
        if ((chat.optJSONObject("muteUntil")?.optLong(author) ?: 0L) > now) return false
        if (chat.optString("owner") == author) return true
        if (chat.optBoolean("announcements")) return false
        val role = chat.optJSONObject("roles")?.optString(author, "member") ?: "member"
        return when (chat.optString("posting", "all")) {
            "all" -> role == "member" || role == "moderator"
            "staff" -> role == "moderator"
            else -> false
        }
    }
}
