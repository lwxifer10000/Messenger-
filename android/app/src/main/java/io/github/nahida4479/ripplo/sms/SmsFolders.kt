package io.github.nahida4479.ripplo.sms

import android.content.Context
import io.github.nahida4479.ripplo.bridge.SimInput
import java.security.MessageDigest
import java.util.Locale

/** One snapshot per query. No message bodies or search terms are persisted. */
internal class SmsFolders(private val rules: Map<String, *>) {
    val pins = rules.keys.filter { it.startsWith("pin:") }.mapNotNull { it.substringAfter(':').toLongOrNull() }
        .filter { it > 0 }.toSet()
    fun muted(address: String) = rules["mute:" + key(address)] == true
    fun alerts(sender: String, text: String): Boolean =
        !muted(sender) && folder(0, sender, text, true) !in setOf("blocked", "spam")

    val filter = rules["filter"] == true
    private val cache = HashMap<String, String>()

    fun rule(address: String): String {
        if (rules.isEmpty() || address.isBlank()) return ""
        return cache.getOrPut(address) { rules[key(address)] as? String ?: "" }
    }

    fun folder(thread: Long, address: String, text: String, incoming: Boolean): String {
        val label = rule(address)
        if (label == "blocked" || label == "spam") return label
        if (filter && incoming && label != "allow" && suspicious(text)) return "spam"
        return if (rules["archive:$thread"] == true) "archive" else "inbox"
    }

    companion object {
        val folders = setOf("inbox", "archive", "spam", "blocked")
        private val bait = listOf("ai castigat", "revendica premiul", "contul tau a fost blocat",
            "confirma datele cardului", "plateste taxa de livrare", "claim your prize",
            "you have won", "verify your account", "pay the delivery fee")
        fun fold(s: String) = s.lowercase(Locale.ROOT).replace('ă','a').replace('â','a')
            .replace('î','i').replace('ș','s').replace('ş','s').replace('ț','t').replace('ţ','t')

        fun suspicious(body: String): Boolean {
            val text = fold(body)
            return ("https://" in text || "http://" in text || "www." in text) && bait.any { it in text }
        }

        fun matches(query: String, address: String, body: String): Boolean {
            if (query.isEmpty() || query in fold(address) || query in fold(body)) return true
            val digits = SimInput.number(query) ?: return false
            return digits in (SimInput.number(address) ?: "")
        }

        fun key(address: String): String {
            val id = SimInput.number(address) ?: address.trim().lowercase(Locale.ROOT)
            val hash = MessageDigest.getInstance("SHA-256").digest(id.toByteArray())
            return "sender:" + java.math.BigInteger(1, hash).toString(16)
        }

        private fun prefs(ctx: Context) = ctx.getSharedPreferences("sms-folders", Context.MODE_PRIVATE)
        fun snapshot(ctx: Context) = SmsFolders(prefs(ctx).all)

        fun change(ctx: Context, action: String, thread: Long, address: String) {
            check(SmsStore.ready(ctx))
            val prefs = prefs(ctx)
            val edit = prefs.edit()
            when (action) {
                "filterOn", "filterOff" -> edit.putBoolean("filter", action == "filterOn")
                "pin", "unpin" -> {
                    require(thread > 0)
                    if (action == "pin") edit.putBoolean("pin:$thread", true)
                    else edit.remove("pin:$thread")
                }
                "mute", "unmute" -> {
                    require(address.isNotBlank())
                    if (action == "mute") edit.putBoolean("mute:" + key(address), true)
                    else edit.remove("mute:" + key(address))
                }
                "archive", "restore" -> {
                    require(thread > 0)
                    if (action == "archive") edit.putBoolean("archive:$thread", true)
                    else edit.remove("archive:$thread")
                }
                "blocked", "spam", "allow", "clear" -> {
                    require(address.isNotBlank())
                    if (action == "clear") edit.remove(key(address)) else edit.putString(key(address), action)
                }
                else -> error("Invalid SMS action")
            }
            check(edit.commit())
            if (action in setOf("mute", "blocked", "spam")) SmsNotice.cancel(ctx, address)
        }
    }
}
