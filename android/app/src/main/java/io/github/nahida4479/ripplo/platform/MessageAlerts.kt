package io.github.nahida4479.ripplo.platform

import org.json.JSONObject

internal object MessageAlerts {
    data class Privacy(val locked: Boolean, val hidden: Boolean, val senderOnly: Boolean = false) {
        fun preview(app: String, generic: String, sender: String, title: String, body: String) = when {
            locked -> app to generic
            senderOnly -> sender to generic
            else -> title to body
        }
    }

    // A cold-start inbox can post before Flutter initializes the process-wide
    // notification mask. Read all three preview modes from the same snapshot.
    fun fromSettings(visible: () -> Boolean, read: () -> JSONObject?): Privacy {
        var senderOnly = false
        val result = privacy {
            val settings = read()
            val sender = settings?.opt("senderOnlyAlerts")
            require(sender == null || sender is Boolean)
            senderOnly = sender == true
            (settings == null || (settings.has("appLock") && settings.opt("appLock") != false) ||
                settings.opt("privateAlerts") != false ||
                settings.optString("securityProfile", "balanced") !in setOf("balanced", "performance")) to !visible()
        }
        return if (!result.locked && senderOnly) result.copy(senderOnly = true) else result
    }

    // Missing options have normal defaults. Malformed options and I/O or
    // authentication failures must never reveal the sender or message text.
    fun privacy(read: () -> Pair<Any?, Any?>): Privacy = try {
        val (locked, hidden) = read()
        require((locked == null || locked is Boolean) && (hidden == null || hidden is Boolean))
        Privacy(locked == true, hidden == true)
    } catch (_: Exception) {
        Privacy(locked = true, hidden = true)
    }

    // The marker is ordinary text unless accompanied by a reaction sequence.
    // Keep withdrawals in the encrypted inbox but never alert for them.
    fun withdrawal(reaction: Boolean, text: String): Boolean =
        reaction && text == "✖️"

    fun allowed(mode: String, text: String, profileName: () -> String): Boolean {
        if (mode == "off") return false
        if (mode != "mentions") return true
        val body = text.lowercase()
        if (!body.contains('@')) return false
        fun matches(name: String) = name.isNotEmpty() &&
            Regex("""(?:^|[^\p{L}\p{M}\p{N}_@])@${Regex.escape(name)}(?![\p{L}\p{M}\p{N}_])""").containsMatchIn(body)
        return matches("all") || matches("toți") || matches(profileName().trim().lowercase())
    }
}
