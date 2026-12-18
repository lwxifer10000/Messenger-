package io.github.nahida4479.ripplo.platform

internal object MessageAlerts {
    data class Privacy(val locked: Boolean, val hidden: Boolean)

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
        if (body.contains("@all") || body.contains("@toți")) return true
        val name = profileName().trim().lowercase()
        return name.isNotEmpty() && body.contains("@$name")
    }
}
