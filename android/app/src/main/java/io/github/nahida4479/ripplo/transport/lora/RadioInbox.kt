package io.github.nahida4479.ripplo.transport.lora

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Separate, session-local state for Meshtastic. No contact cards, keys or GPS data. */
internal class RadioInbox(private val clockMs: () -> Long = { System.nanoTime() / 1_000_000L }) {
    private class Node {
        var name = ""
        var snr: Float? = null
        var rssi: Int? = null
        var metrics: LoraProto.Metrics? = null
        var hops: Int? = null
    }

    private class Row(val id: Long, val from: Long, val to: Long, val channel: Int,
                      val text: String, val time: Long, var state: String) {
        var sentAt: Long? = null
        var ackMs: Long? = null
    }

    private val nodes = LinkedHashMap<Long, Node>()
    private val channels = sortedMapOf<Int, LoraProto.InChannel>()
    private val rows = ArrayList<Row>()
    private var session = UUID.randomUUID().toString()

    private fun node(id: Long): Node {
        if (id !in nodes && nodes.size >= 512) nodes.remove(nodes.keys.first())
        return nodes.getOrPut(id) { Node() }
    }

    @Synchronized fun channel(c: LoraProto.InChannel, reconfigured: Boolean = false) {
        if (reconfigured) {
            session = UUID.randomUUID().toString()
            rows.removeAll { it.channel == c.index }
        }
        if (c.role == 0) channels.remove(c.index) else channels[c.index] = c
    }

    @Synchronized fun editable(token: String, index: Int, name: String, stopUplink: Boolean): LoraProto.InChannel? {
        val c = channels[index] ?: return null
        if (token != session || index !in 1..7 || c.role != 2 || !LoraProto.validName(name) ||
            c.name.equals("admin", true) || name.equals("admin", true) ||
            (c.name == name && !(stopUplink && c.uplink)) ||
            channels.values.any { it.index != index && it.name.equals(name, true) }) return null
        return c
    }

    @Synchronized fun commit(token: String, value: LoraProto.InChannel): Boolean {
        if (token != session) return false
        channel(value, true)
        return true
    }

    @Synchronized fun remember(m: LoraProto.InNode) {
        if (m.viaMqtt || m.num !in 1 until LoraProto.BROADCAST) return
        val n = node(m.num)
        if (m.name.isNotEmpty()) n.name = m.name
        m.metrics?.let { n.metrics = it }
        m.snr?.let { n.snr = it }
        m.hops?.let { n.hops = it }
    }

    private fun append(row: Row) {
        if (rows.size >= 100) rows.removeAt(0)
        rows.add(row)
    }

    @Synchronized fun receive(m: LoraProto.InPacket, me: Long, now: Long) {
        if (m.from !in 1 until LoraProto.BROADCAST || m.viaMqtt) return
        val n = node(m.from)
        m.rssi?.let { n.rssi = it }
        m.snr?.let { n.snr = it }
        when (m.port) {
            LoraProto.PORT_USER -> LoraProto.userName(m.payload).takeIf { it.isNotBlank() }?.let { n.name = it }
            LoraProto.PORT_TELEMETRY -> LoraProto.telemetry(m.payload)?.let { n.metrics = it }
            LoraProto.PORT_TEXT -> {
                if (m.from == me || (m.to != LoraProto.BROADCAST && (me == 0L || m.to != me))) return
                if (m.payload.size !in 1..237 || (m.id != 0L && rows.any { it.id == m.id && it.from == m.from })) return
                val text = m.payload.toString(Charsets.UTF_8).trimEnd(0.toChar())
                if (text.isBlank() || text.contains(0.toChar())) return
                val time = (m.received * 1000).takeIf { it in LoraSession.MIN_VALID_MS..now } ?: now
                append(Row(m.id, m.from, m.to, m.channel, text, time, "rx"))
            }
            LoraProto.PORT_ROUTING -> {
                if (m.requestId == 0L || m.to != me) return
                val row = rows.lastOrNull { it.from == me && it.id == m.requestId && it.to != LoraProto.BROADCAST } ?: return
                val error = LoraProto.routingError(m.payload) ?: return
                if (row.state == "ack" || row.sentAt == null) return
                if (m.from == row.to && error == 0L) {
                    row.state = "ack"
                    row.ackMs = (clockMs() - row.sentAt!!).coerceAtLeast(0)
                }
                else if (error != 0L && (m.from == me || m.from == row.to)) row.state = "failed"
            }
        }
    }

    @Synchronized fun enqueue(token: String, me: Long, to: Long, index: Int, id: Long, text: String) {
        require(session == token && me in 1 until LoraProto.BROADCAST && index in channels)
        require(to == LoraProto.BROADCAST || (to != me && to in nodes))
        append(Row(id, me, to, index, text, System.currentTimeMillis(), "queued"))
    }

    @Synchronized fun current(token: String) = token == session

    @Synchronized fun sending(id: Long) {
        rows.lastOrNull { it.id == id && it.state == "queued" }?.sentAt = clockMs()
    }

    @Synchronized fun expire(): Boolean {
        val now = clockMs()
        var changed = false
        for (row in rows) {
            val at = row.sentAt ?: continue
            if (row.to != LoraProto.BROADCAST && row.state == "radio" && now - at >= 120_000L) {
                row.state = "unconfirmed"
                changed = true
            }
        }
        return changed
    }

    @Synchronized fun written(id: Long, ok: Boolean) {
        val row = rows.lastOrNull { it.id == id && it.state == "queued" } ?: return
        if (ok && row.sentAt == null) row.sentAt = clockMs()
        row.state = if (ok) "radio" else "failed"
    }

    @Synchronized fun snapshot(me: Long, enabled: Boolean): JSONObject {
        val result = JSONObject().put("session", session).put("self", me).put("enabled", enabled)
        val info = JSONObject()
        for ((id, node) in nodes) {
            val v = JSONObject().put("name", node.name)
            node.rssi?.let { v.put("rssi", it) }
            node.snr?.let { v.put("snr", it.toDouble()) }
            node.hops?.let { v.put("hops", it) }
            node.metrics?.let { metrics ->
                metrics.battery?.let { v.put("battery", it) }
                metrics.voltage?.let { v.put("voltage", it.toDouble()) }
                metrics.utilization?.let { v.put("utilization", it.toDouble()) }
                metrics.airTx?.let { v.put("airTx", it.toDouble()) }
            }
            info.put(id.toString(), v)
        }
        result.put("nodes", info)
        val active = JSONArray()
        for (c in channels.values) active.put(JSONObject().put("index", c.index).put("name", c.name)
            .put("primary", c.role == 1).put("uplink", c.uplink))
        result.put("channels", active)
        val messages = JSONArray()
        if (enabled) for (row in rows) messages.put(JSONObject().put("id", row.id).put("from", row.from)
            .put("to", row.to).put("channel", row.channel).put("text", row.text)
            .put("time", row.time).put("state", row.state).put("ackMs", row.ackMs))
        return result.put("messages", messages)
    }
}
