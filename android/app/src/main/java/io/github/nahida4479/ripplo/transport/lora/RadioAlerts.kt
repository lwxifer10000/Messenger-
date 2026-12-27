package io.github.nahida4479.ripplo.transport.lora

import androidx.core.content.edit
import android.content.Context
import io.github.nahida4479.ripplo.bridge.RipploMeshPlugin
import io.github.nahida4479.ripplo.platform.Notifier
import org.json.JSONObject
import java.util.Calendar

internal enum class RadioEvent { DIRECT, CHANNEL, PHOTO, REQUEST }

/** Minute of day in the phone's local time zone. End is exclusive. */
internal data class AlertPolicy(
    val mode: String = "off", val photos: Boolean = true, val quiet: Boolean = false,
    val start: Int = 1320, val end: Int = 420
) {
    init {
        require(mode in setOf("off", "direct", "all"))
        require(start in 0..1439 && end in 0..1439 && start != end)
    }

    fun permits(event: RadioEvent, minute: Int, foreground: Boolean): Boolean {
        if (foreground || mode == "off" || minute !in 0..1439) return false
        if (event == RadioEvent.CHANNEL && mode != "all") return false
        if (!photos && event in setOf(RadioEvent.PHOTO, RadioEvent.REQUEST)) return false
        return !quiet || if (start < end) minute !in start until end else minute in end until start
    }

    fun json() = JSONObject().put("mode",mode).put("photos",photos).put("quiet",quiet)
        .put("start",start).put("end",end)

    companion object {
        fun parse(o: JSONObject) = AlertPolicy(o.getString("mode"),o.getBoolean("photos"),
            o.getBoolean("quiet"),o.getInt("start"),o.getInt("end"))
    }
}

internal class AlertPacer {
    private var last: Long? = null
    fun allow(elapsed: Long): Boolean {
        if (last?.let { elapsed - it in 0L until 30_000L } == true) return false
        last = elapsed
        return true
    }
}

/** No message content, channel, node number or account information leaves the inbox. */
internal object RadioAlerts {
    private val pacer = AlertPacer()
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("radio_alerts", Context.MODE_PRIVATE)
    private fun read(ctx: Context): AlertPolicy {
        val raw = prefs(ctx).getString("policy", null) ?: return AlertPolicy()
        return try { AlertPolicy.parse(JSONObject(raw)) } catch (_: Exception) { AlertPolicy() }
    }

    @Synchronized fun configure(ctx: Context, value: JSONObject?): JSONObject {
        val policy = value?.let { AlertPolicy.parse(it) } ?: read(ctx)
        if (value != null) {
            prefs(ctx).edit { putString("policy",policy.json().toString()) }
            Notifier.cancelRadio(ctx)
        }
        return policy.json().put("enabled",Notifier.radioEnabled(ctx))
    }

    @Synchronized fun arrive(ctx: Context, event: RadioEvent) {
        try {
            val now = Calendar.getInstance()
            val minute = now.get(Calendar.HOUR_OF_DAY)*60 + now.get(Calendar.MINUTE)
            if (read(ctx).permits(event,minute,RipploMeshPlugin.foreground) &&
                Notifier.radioEnabled(ctx) && pacer.allow(android.os.SystemClock.elapsedRealtime())) {
                Notifier.radio(ctx)
            }
        } catch (_: RuntimeException) {
            // OEM notification services can fail. The radio connection must survive.
        }
    }
}
