package io.github.nahida4479.ripplo.platform

import java.security.MessageDigest

internal object MessageAlerts {
    // Intent extras are ignored by PendingIntent matching. Use the same opaque
    // identity for the notification tag and the explicit intent action.
    fun tag(chatId: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(chatId.toByteArray())
        return "messenger.chat." + digest.joinToString("") { "%02x".format(it) }
    }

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
