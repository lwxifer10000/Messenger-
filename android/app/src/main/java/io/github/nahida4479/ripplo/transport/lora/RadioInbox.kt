package io.github.nahida4479.ripplo.transport.lora

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Text and bounded photo transfers are persisted. Position packets stay in memory. */
internal class RadioInbox(private val onArrival: (RadioEvent) -> Unit = {}, private val clockMs: () -> Long = { System.nanoTime() / 1_000_000L }) {
    private class Node {
        var name = ""
        var snr: Float? = null
        var rssi: Int? = null
        var metrics: LoraProto.Metrics? = null
        var hops: Int? = null
        var position: LoraProto.Fix? = null
        var environment: LoraProto.Environment? = null
        var environmentAt = 0L
        var metricsAt = 0L
        val samples = java.util.ArrayDeque<Sample>()

        fun update(fix: LoraProto.Fix) {
            if (fix.at >= (position?.at ?: 0L)) position = fix
        }

        fun sample(packet: LoraProto.InPacket, now: Long) {
            val signal = packet.snr?.takeIf { it.isFinite() && it in -60f..60f }
            if (signal == null && packet.rssi == null) return
            if (packet.id != 0L && samples.any { it.id == packet.id }) return
            if (samples.size >= 32) samples.removeFirst()
            samples.addLast(Sample(packet.id, now, packet.rssi, signal))
            packet.rssi?.let { rssi = it }
            signal?.let { snr = it }
        }

        fun export(v: JSONObject, locations: Boolean) {
            if (locations) position?.let {
                v.put("geo", it.geo).put("fixAt", it.at).put("altitude", it.altitude)
            }
            metrics?.uptime?.let { v.put("uptime", it) }
            v.put("metricsAt", metricsAt)
            environment?.let {
                v.put("temperature", it.temperature?.toDouble()).put("humidity", it.humidity?.toDouble())
                    .put("pressure", it.pressure?.toDouble()).put("environmentAt", environmentAt)
            }
            if (samples.isNotEmpty()) {
                val series = JSONArray()
                for (p in samples) series.put(JSONArray().put(p.at).put(p.rssi ?: JSONObject.NULL)
                    .put(p.snr?.toDouble() ?: JSONObject.NULL))
                v.put("samples", series)
            }
        }
    }

    private class Sample(val id: Long, val at: Long, val rssi: Int?, val snr: Float?)
    private fun clearFixes() {
        for (n in nodes.values) n.position = null
    }

    private class Row(val id: Long, val from: Long, val to: Long, val channel: Int,
                      val text: String, val time: Long, var state: String,
                      val point: Boolean = false, var retries: Int = 0) {
        var sentAt: Long? = null
        var ackMs: Long? = null
        var restored = false
        var unread = ""
        fun json() = JSONObject().put("id", id).put("from", from).put("to", to).put("channel", channel)
            .put("text", text).put("time", time).put("state", state).put("ackMs", ackMs)
            .put("point", point).put("retries", retries).put("unread",unread)
    }

    private val nodes = LinkedHashMap<Long, Node>()
    private val reported = mutableSetOf<Int>()
    private val channels = sortedMapOf<Int, LoraProto.InChannel>()
    private val rows = ArrayList<Row>()
    private val photos = RadioPhotos()
    private val positions = ArrayList<Row>()
    private var history: RadioHistory? = null
    private var self = 0L
    private var historyError = false
    private var session = UUID.randomUUID().toString()

    private fun fingerprint(c: LoraProto.InChannel) =
        c.digest.joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }

    @Synchronized fun restore(store: RadioHistory, me: Long) {
        if (me !in 1 until LoraProto.BROADCAST || self != 0L) return
        self = me
        try {
            val data = store.load(me)
            val saved = data?.getJSONArray("messages") ?: JSONArray()
            val transfers = data?.optJSONArray("photos") ?: JSONArray()
            if ((0 until transfers.length()).any { transfers.getJSONObject(it).getInt("channel") !in reported }) {
                historyError = true
                return
            }
            // A partial handshake must never replace a previously readable archive.
            if (channels.isEmpty() || (0 until saved.length()).any {
                    saved.getJSONObject(it).getInt("channel") !in reported
                }) {
                historyError = true
                return
            }
            photos.restore(transfers) { index ->
                val c = channels[index]
                c != null && data?.getJSONObject("channels")?.optString(index.toString()) == fingerprint(c)
            }
            val current = rows.toList()
            val old = ArrayList<Row>()
            for (i in 0 until saved.length()) {
                val m = saved.getJSONObject(i)
                val c = channels[m.getInt("channel")] ?: continue
                if (data!!.getJSONObject("channels").optString(c.index.toString()) != fingerprint(c)) continue
                val id = m.getLong("id")
                val from = m.getLong("from")
                val to = m.getLong("to")
                if (from != me && to != me && to != LoraProto.BROADCAST) continue
                if (id != 0L && current.any { it.from == from && it.id == id }) continue
                val status = when (val state = m.getString("state")) {
                    "queued" -> "failed"
                    "radio" -> if (to == LoraProto.BROADCAST) state else "unconfirmed"
                    else -> state
                }
                val row = Row(id, from, to, c.index, m.getString("text"), m.getLong("time"), status,
                    retries = m.optInt("retries", 0))
                row.restored = true
                row.unread = m.optString("unread","")
                if (m.has("ackMs")) row.ackMs = m.getLong("ackMs")
                old.add(row)
            }
            rows.clear()
            rows.addAll((old + current).takeLast(100))
            history = store
            if (current.isNotEmpty() || old.size != saved.length() || photos.snapshot(true).length() != transfers.length()) persist()
        } catch (_: Exception) {
            historyError = true // Never overwrite an unreadable archive.
        }
    }

    private fun persist() {
        val store = history ?: return
        try {
            val transfers = photos.snapshot(true)
            if (rows.isEmpty() && transfers.length() == 0) store.clear(self) else {
                val signatures = JSONObject()
                for (c in channels.values) signatures.put(c.index.toString(), fingerprint(c))
                val saved = JSONArray()
                for (r in rows) saved.put(r.json())
                store.save(self, JSONObject().put("self", self).put("channels", signatures).put("messages", saved).put("photos",transfers))
            }
            historyError = false
        } catch (_: Exception) { historyError = true }
    }

    @Synchronized fun clear(store: RadioHistory, me: Long): Boolean {
        if (self != me || rows.any { it.state == "queued" }) return false
        store.clear(me)
        rows.clear()
        positions.clear()
        photos.clear()
        clearFixes()
        history = store
        historyError = false
        session = UUID.randomUUID().toString()
        return true
    }

    @Synchronized fun detach() { history = null }

    private fun node(id: Long): Node {
        if (id !in nodes && nodes.size >= 512) nodes.remove(nodes.keys.first())
        return nodes.getOrPut(id) { Node() }
    }

    @Synchronized fun channel(c: LoraProto.InChannel, reconfigured: Boolean = false) {
        reported.add(c.index)
        if (reconfigured) {
            session = UUID.randomUUID().toString()
            rows.removeAll { it.channel == c.index }
            positions.removeAll { it.channel == c.index }
            photos.clear(c.index)
            clearFixes()
        }
        if (c.role == 0) channels.remove(c.index) else channels[c.index] = c
        if (reconfigured) persist()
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
        m.fix?.let(n::update)
        if (n.metricsAt == 0L) m.metrics?.let { n.metrics = it }
        m.snr?.let { n.snr = it }
        m.hops?.let { n.hops = it }
    }

    private fun append(row: Row) {
        if (row.point) {
            if (row.state == "rx") {
                val previous = positions.firstOrNull { it.from == row.from && it.channel == row.channel && it.to == row.to }
                if (previous != null && previous.time > row.time) return
                positions.remove(previous)
            }
            if (positions.size >= 100) positions.removeAt(0)
            positions.add(row)
            return
        }
        if (rows.size >= 100) rows.removeAt(rows.indexOfFirst { it.state != "queued" }.coerceAtLeast(0))
        rows.add(row)
        persist()
    }

    @Synchronized fun receive(m: LoraProto.InPacket, me: Long, now: Long) {
        if (m.from !in 1 until LoraProto.BROADCAST || m.viaMqtt) return
        val n = node(m.from)
        val at = (m.received * 1000).takeIf { it in LoraSession.MIN_VALID_MS..now } ?: now
        if (m.from != me) n.sample(m, at)
        when (m.port) {
            LoraProto.PORT_APP -> {
                if (history == null || me != self || m.to != me || m.from == me || m.channel !in channels) return
                var event: RadioEvent? = null
                if (photos.receive(m.from, m.channel, m.payload, now) { event = it }) {
                    persist()
                    if (!historyError) event?.let(onArrival)
                }
            }
            LoraProto.PORT_USER -> LoraProto.userName(m.payload).takeIf { it.isNotBlank() }?.let { n.name = it }
            LoraProto.PORT_TELEMETRY -> {
                if (m.to != me && m.to != LoraProto.BROADCAST) return
                LoraProto.telemetry(m.payload)?.let {
                    if (at >= n.metricsAt) {
                        n.metrics = it
                        n.metricsAt = at
                    }
                }
                LoraProto.environment(m.payload)?.let {
                    if (at >= n.environmentAt) {
                        n.environment = it
                        n.environmentAt = at
                    }
                }
            }
            LoraProto.PORT_POSITION -> {
                if (m.from == me || m.channel !in channels ||
                    (m.to != LoraProto.BROADCAST && (me == 0L || m.to != me))) return
                if (m.id != 0L && positions.any { it.id == m.id && it.from == m.from }) return
                val fix = LoraProto.fix(m.payload, now) ?: return
                val time = fix.at.takeIf { it > 0 } ?: at
                n.update(LoraProto.Fix(fix.geo, time, fix.altitude))
                append(Row(m.id, m.from, m.to, m.channel, fix.geo, time, "rx", point = true))
            }
            LoraProto.PORT_TEXT -> {
                if (m.from == me || (m.to != LoraProto.BROADCAST && (me == 0L || m.to != me))) return
                if (m.payload.size !in 1..237 || (m.id != 0L && rows.any { it.id == m.id && it.from == m.from })) return
                val text = m.payload.toString(Charsets.UTF_8).trimEnd(0.toChar())
                if (text.isBlank() || text.contains(0.toChar())) return
                val time = (m.received * 1000).takeIf { it in LoraSession.MIN_VALID_MS..now } ?: now
                val row = Row(m.id, m.from, m.to, m.channel, text, time, "rx")
                val active = history != null && me == self && m.channel in channels
                if (active) row.unread = UUID.randomUUID().toString()
                append(row)
                if (active && !historyError) onArrival(if (m.to == me) RadioEvent.DIRECT else RadioEvent.CHANNEL)
            }
            LoraProto.PORT_ROUTING -> {
                if (m.requestId == 0L || m.to != me) return
                val row = (rows + positions).lastOrNull { it.from == me && it.id == m.requestId && it.to != LoraProto.BROADCAST } ?: return
                val error = LoraProto.routingError(m.payload) ?: return
                if (row.state == "ack" || (row.sentAt == null && !row.restored && row.retries == 0)) return
                if (m.from == row.to && error == 0L) {
                    row.state = "ack"
                    row.ackMs = row.sentAt?.let { (clockMs() - it).coerceAtLeast(0) }
                }
                else if (error != 0L && (m.from == me || m.from == row.to)) row.state = "failed"
                else return
                if (!row.point) persist()
            }
        }
    }

    @Synchronized fun enqueue(token: String, me: Long, to: Long, index: Int, id: Long, text: String, point: Boolean = false) {
        require(session == token && me in 1 until LoraProto.BROADCAST && index in channels)
        require(to == LoraProto.BROADCAST || (to != me && to in nodes))
        require((rows + positions).none { it.from == me && it.id == id })
        append(Row(id, me, to, index, text, System.currentTimeMillis(), "queued", point))
    }

    @Synchronized fun retry(token: String, me: Long, to: Long, index: Int, id: Long): String? {
        if (token != session || index !in channels || to == LoraProto.BROADCAST || to !in nodes) return null
        val row = rows.lastOrNull { it.id == id && it.from == me && it.to == to && it.channel == index } ?: return null
        if (row.state !in setOf("failed", "unconfirmed") || row.retries >= 2 || row.text.startsWith("geo:")) return null
        row.retries++
        row.state = "queued"
        row.sentAt = null
        persist()
        return row.text
    }

    @Synchronized fun unreadCount() = rows.count { it.unread.isNotEmpty() } + photos.unreadCount()

    // Clear only the local receipts that were visible when the user tapped.
    @Synchronized fun markRead(token: String, ids: Set<String>): Boolean {
        if (session != token || history == null || ids.size !in 1..112 || ids.any { it.length != 36 }) return false
        for (r in rows) if (r.unread in ids) r.unread = ""
        photos.markRead(ids)
        persist()
        return !historyError
    }

    @Synchronized fun photo(token: String, channel: Int, peer: Long, action: String,
                            id: String, data: String, original: String): Boolean {
        if (history == null || token != session || channel !in channels || peer == self ||
            peer !in 1 until LoraProto.BROADCAST || (action == "start" && peer !in nodes)) return false
        if (!photos.action(peer, channel, action, id, data, original)) return false
        persist()
        return !historyError
    }

    private fun congested(): Boolean {
        val n = nodes[self] ?: return false
        if (System.currentTimeMillis() - n.metricsAt !in 0L..600000L) return false
        return (n.metrics?.utilization ?: 0f) >= 25f || (n.metrics?.airTx ?: 0f) >= 5f
    }

    @Synchronized fun nextPhoto(): RadioPhotos.Frame? =
        if (history == null || historyError || congested()) null else photos.next()

    @Synchronized fun photoWritten(frame: RadioPhotos.Frame) {
        if (photos.written(frame)) persist()
    }

    @Synchronized fun current(token: String) = token == session

    @Synchronized fun sending(id: Long): Boolean {
        val row = (rows + positions).lastOrNull { it.id == id && it.state == "queued" } ?: return false
        row.sentAt = clockMs()
        return true
    }

    @Synchronized fun expire(): Boolean {
        val now = clockMs()
        var changed = false
        for (row in rows + positions) {
            val at = row.sentAt ?: continue
            if (row.to != LoraProto.BROADCAST && row.state == "radio" && now - at >= 120_000L) {
                row.state = "unconfirmed"
                changed = true
            }
        }
        if (changed && rows.any { it.state == "unconfirmed" }) persist()
        return changed
    }

    @Synchronized fun written(id: Long, ok: Boolean) {
        val row = (rows + positions).lastOrNull { it.id == id && it.state == "queued" } ?: return
        if (ok && row.sentAt == null) row.sentAt = clockMs()
        row.state = if (ok) "radio" else "failed"
        if (!row.point) persist()
    }

    @Synchronized fun snapshot(me: Long, enabled: Boolean, atlas: Boolean = false): JSONObject {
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
            if (atlas) node.export(v, enabled)
            info.put(id.toString(), v)
        }
        result.put("nodes", info)
        val active = JSONArray()
        for (c in channels.values) active.put(JSONObject().put("index", c.index).put("name", c.name)
            .put("primary", c.role == 1).put("uplink", c.uplink))
        result.put("channels", active)
        val messages = JSONArray()
        if (enabled && !atlas) for (row in (rows + positions).sortedBy { it.time }) messages.put(row.json())
        if (enabled && !atlas) {
            result.put("photos", photos.snapshot(false)).put("congested",congested())
        }
        result.put("historyError", historyError)
        return result.put("messages", messages)
    }
}
