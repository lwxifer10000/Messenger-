package io.github.nahida4479.ripplo.transport.lora

import androidx.core.content.edit
import android.content.Context
import io.github.nahida4479.ripplo.mesh.MeshEngine
import io.github.nahida4479.ripplo.platform.Diag
import io.github.nahida4479.ripplo.transport.Transport
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONArray
import org.json.JSONObject

internal class LoraTransport(ctx: Context, engine: MeshEngine) : Transport(ctx, engine) {
    companion object {
        const val FAIL_MS = 10L * 60L * 1000L
        const val HELLO_MS = 30000L
        const val PEER_TTL_MS = 3L * 60L * 1000L
        const val ANNOUNCE_MS = 60000L
    }

    private val photoPacer = PhotoPacer()
    private val history = RadioHistory(java.io.File(ctx.noBackupFilesDir, "meshtastic-v1")) {
        io.github.nahida4479.ripplo.mesh.Shared.dbKey(ctx)
    }
    private val prefs = ctx.getSharedPreferences("ripplo_lora", Context.MODE_PRIVATE)
    private val privatePrefs = RadioPreferences(ctx)
    private val scan = LoraScan(ctx)
    private val failed = ConcurrentHashMap<String, Long>()
    @Volatile private var state = "off"
    @Volatile private var session: LoraSession? = null
    @Volatile private var link: LoraLink? = null
    @Volatile private var radio: LoraRadio? = null
    @Volatile private var sessionOwn = false
    @Volatile private var sessionAt = 0L
    @Volatile private var busy = false
    private val recovery = RadioRecovery()
    private var handshakeStarted = 0L
    private fun elapsed() = android.os.SystemClock.elapsedRealtime()
    @Volatile private var seenRadios: List<LoraFound> = emptyList()
    @Volatile private var scannedAt = 0L
    @Volatile private var lastError = ""
    @Volatile private var scanNote = ""
    @Volatile private var surveyRadios: List<LoraFound> = emptyList()
    @Volatile private var surveyAt = 0L
    @Volatile private var surveyBle: List<LoraFound> = emptyList()
    @Volatile private var surveyBleAt = 0L
    private val peers = ConcurrentHashMap<String, Pair<Int, Long>>()
    @Volatile private var announcedAt = 0L
    private val tx = AtomicLong()
    private val rx = AtomicLong()

    override fun name(): String = "lora"

    private fun own(): String? = privatePrefs.read("own")

    fun state(): String = state

    fun linked(): Boolean = state == "connected" && link?.alive?.get() == true

    fun radioName(): String = radio?.name ?: ""

    fun atlas(): JSONObject {
        val s = session ?: return JSONObject()
        if (!linked() || !s.ready) return JSONObject()
        val data = s.atlas()
        return if (s === session && linked() && s.ready) data else JSONObject()
    }

    fun info(): JSONObject {
        val seen = JSONArray()
        for (f in seenRadios) seen.put(JSONObject().put("id", f.id).put("name", f.name).put("link", f.link))
        return JSONObject().put("state", state).put("permitted", scan.permitted()).put("scannedAt", scannedAt)
            .put("seen", seen).put("error", if (lastError.isNotEmpty()) lastError else scanNote).put("tx", tx.get()).put("rx", rx.get())
            .also { session?.addSurvey(it) }
    }

    fun editChannel(token: String, index: Int, name: String, stopUplink: Boolean, callback: (String) -> Unit) =
        linked() && radio?.id == own() && session?.editChannel(token, index, name, stopUplink, callback) == true

    fun archive(node: Long?) = if (node == null) history.list() else history.messages(node)
    fun clearHistory(node: Long): Boolean {
        session?.let { return it.clearHistory(node) }
        history.clear(node)
        return true
    }

    fun retryText(token: String, channel: Int, to: Long, id: Long) =
        session?.retryText(token, channel, to, id) == true

    fun markRead(token: String, ids: Set<String>) =
        linked() && radio?.id == own() && session?.markRead(token, ids) == true

    fun photo(token: String, channel: Int, peer: Long, action: String, id: String, data: String, original: String) =
        linked() && radio?.id == own() && session?.photo(token, channel, peer, action, id, data, original) == true

    fun sendPoint(token: String, channel: Int, to: Long, lat: Int, lon: Int) =
        session?.sendPoint(token, channel, to, lat, lon) == true

    fun sendText(token: String, channel: Int, to: Long, text: String) =
        session?.sendText(token, channel, to, text) == true

    fun auto(): Boolean = prefs.getBoolean("auto", false)

    private fun hashOf(id: String): Int = id.hashCode().let { if (it == 0) 1 else it }

    fun peerRadio(node: String, hash: Int) {
        if (hash == 0) peers.remove(node) else peers[node] = Pair(hash, elapsed())
    }

    private fun busyElsewhere(id: String): Boolean {
        val now = elapsed()
        peers.entries.removeIf { now - it.value.second > PEER_TTL_MS }
        val h = hashOf(id)
        return peers.values.any { it.first == h }
    }

    private fun announce(hash: Int) {
        announcedAt = elapsed()
        engine.announceRadio(hash)
    }

    fun wake() {
        if (running && session == null) maintain(foreground = true)
    }

    private fun profile() = engine.power.let { RadioSearch.choose(it.effective(), it.screenOn, it.charging) }

    private fun enabled() = own() != null || auto()
    private fun current(generation: Long) = running && generation == recovery.generation

    private fun reset(active: Boolean): LoraSession? {
        recovery.reset()
        recovery.adapt(profile())
        lastError = ""
        scanNote = ""
        state = if (active && enabled()) "scanning" else "off"
        return session
    }

    override fun startImpl() {
        synchronized(recovery) { reset(true) }
    }

    override fun stopImpl() {
        synchronized(recovery) { reset(false) }?.end()
    }

    override fun tickImpl() = maintain(foreground = false)

    private fun maintain(foreground: Boolean) {
        val mode = profile()
        if (synchronized(recovery) { running && recovery.adapt(mode) } && enabled()) changed()
        val s = session
        if (s != null) {
            // The mesh engine may have retired the bridge independently of
            // the physical station. Never retain a connected but unusable link.
            if (s.ready && state == "connected" && link?.alive?.get() == false) {
                s.end()
                return
            }
            val timeout = synchronized(recovery) {
                if (!running || session !== s) return
                val r = radio
                if (state == "connected" && r != null && s.ready && elapsed() - announcedAt >= ANNOUNCE_MS) announce(hashOf(r.id))
                !s.ready && elapsed() - handshakeStarted >= HELLO_MS
            }
            if (timeout) s.expireHandshake()
            return
        }
        val generation = synchronized(recovery) {
            if (!running || busy || session != null || !enabled()) return
            val now = elapsed()
            if (!recovery.due(now) && !recovery.bluetoothRestored(now, foreground) {
                own()?.startsWith("ble:") == true && scan.bluetoothIssue() == null
            }) return
            busy = true
            state = "scanning"
            recovery.begin()
            recovery.generation
        }
        changed()
        Thread({
            try {
                attempt(generation, mode)
            } catch (e: Exception) {
                Diag.w("lora discovery failed: ${e.javaClass.simpleName}")
                synchronized(recovery) {
                    if (current(generation) && session == null) waitForRadio("radio_scan_failed")
                }
            } finally {
                synchronized(recovery) { busy = false }
                changed()
            }
        }, "ripplo-lora").also { it.isDaemon = true }.start()
    }

    private fun waitForRadio(reason: String) {
        recovery.failed(reason, elapsed(), System.currentTimeMillis())
        state = "waiting"
        lastError = reason
    }

    private fun attempt(generation: Long, mode: RadioSearch) {
        val selected = synchronized(recovery) {
            if (!current(generation)) return
            own()
        }
        val (found, reason) = pick(selected, mode)
        if (found == null) {
            synchronized(recovery) { if (current(generation)) waitForRadio(reason) }
            return
        }
        lateinit var s: LoraSession
        synchronized(recovery) {
            if (!current(generation)) return
            state = "connecting"
            lastError = ""
            val isOwn = found.id == selected
            s = LoraSession(isOwn, { ready(generation, s, selected) }, { p ->
                val recipient = synchronized(recovery) {
                    if (current(generation) && session === s) link else null
                }
                recipient?.let {
                    rx.incrementAndGet()
                    it.fromAir(p)
                }
            }, { ended(generation, s) }, { if (session === s) changed() }, history, photoPacer = photoPacer,
                onArrival = { event ->
                    if (session === s && linked() && radio?.id == own()) RadioAlerts.arrive(ctx,event)
                })
            handshakeStarted = elapsed()
            session = s
        }
        changed()
        var opened: LoraRadio? = null
        try {
            val r = try {
                open(found, s)
            } catch (e: IOException) {
                if (!synchronized(recovery) { current(generation) && session === s }) throw e
                fallback(found, s, generation, mode) ?: throw e
            }
            opened = r
            synchronized(recovery) {
                if (!current(generation) || session !== s) throw IOException("cancelled")
                radio = r
                handshakeStarted = elapsed()
            }
            s.attach(r, selected)
        } catch (e: Exception) {
            Diag.w("lora connect ${found.link} failed: ${e.javaClass.simpleName}")
            synchronized(recovery) {
                if (current(generation) && session === s) {
                    lastError = when (e.message) {
                        "usb_permission" -> "usb_permission"
                        "usb_missing", "usb_busy" -> e.message!!
                        "bluetooth off" -> "bluetooth_off"
                        "bluetooth permission missing" -> "ble_permission"
                        else -> if (found.link == "ble") scan.bluetoothIssue() ?: "radio_connect_failed"
                            else "radio_connect_failed"
                    }
                    if (lastError == "usb_permission" && selected == found.id) {
                        privatePrefs.save("own" to null, "ownName" to null, "lastTcp" to null, "lastTcpName" to null)
                    }
                }
            }
            s.end()
            try { opened?.close() } catch (_: Exception) {}
        }
    }

    private fun pick(own: String?, mode: RadioSearch): Pair<LoraFound?, String> {
        val missing = "radio_not_found"
        if (own == null) {
            val wifi = scan.lan(3000, profile = mode)
            val now = elapsed()
            failed.entries.removeIf { it.value <= now }
            surveyRadios = wifi
            surveyAt = System.currentTimeMillis()
            seenRadios = wifi
            scannedAt = surveyAt
            val hit = wifi.firstOrNull { !failed.containsKey(it.id) && !busyElsewhere(it.id) }
            return hit to if (wifi.isEmpty()) missing else "radio_busy"
        }
        if (own.startsWith("usb:")) return LoraUsb.list(ctx).firstOrNull { it.id == own } to "usb_missing"
        val tcp = own.startsWith("tcp:")
        var ble = emptyList<LoraFound>()
        val bleIssue = if (tcp) null else scan.bluetoothIssue()
        if (!tcp && bleIssue == null) {
            // Paired radios can be opened by address without a high-power discovery sweep.
            scan.bonded().firstOrNull { it.id == own }?.let { return it to "" }
            val recent = surveyBleAt > 0 && elapsed() - surveyBleAt in 0 until 20000L
            ble = if (recent && surveyBle.any { it.id == own }) surveyBle else scan.ble(6000, own, mode)
            noteScan()
            scannedAt = System.currentTimeMillis()
            seenRadios = ble
            ble.firstOrNull { it.id == own }?.let { return it to "" }
        }
        val tail = privatePrefs.read("ownName")?.takeLast(4)?.lowercase()
        if (!tcp && tail.isNullOrBlank()) {
            return null to (bleIssue ?: if (scan.scanError.isEmpty()) missing else "radio_scan_failed")
        }
        val lan = scan.lan(3000, profile = mode)
        seenRadios = ble + lan
        surveyRadios = seenRadios
        surveyAt = System.currentTimeMillis()
        scannedAt = surveyAt
        lan.firstOrNull { it.id == own }?.let { return it to "" }
        if (tcp) {
            val ownHost = own.removePrefix("tcp:").substringBeforeLast(":")
            lan.firstOrNull { it.id.removePrefix("tcp:").substringBeforeLast(":") == ownHost }?.let { return it to "" }
            val lastName = privatePrefs.read("lastTcpName")
            if (privatePrefs.read("lastTcp") == own && lastName != null) {
                lan.firstOrNull { it.name == lastName }?.let { return it to "" }
            }
        }
        return lan.firstOrNull { !tail.isNullOrBlank() && it.name.lowercase().contains(tail) } to (bleIssue ?: missing)
    }

    private fun noteScan() {
        scanNote = if (scan.scanError.isNotEmpty()) scan.scanError else "ble devices in range: ${scan.seenBle}"
    }

    private fun open(f: LoraFound, s: LoraSession): LoraRadio {
        if (f.link == "usb") return LoraUsb.open(ctx, f.id, s)
        if (f.link == "ble") return LoraBle.connect(ctx, f.id.removePrefix("ble:"), s)
        val hostPort = f.id.removePrefix("tcp:")
        return LoraTcp.connect(hostPort.substringBeforeLast(":"), hostPort.substringAfterLast(":").toInt(), s)
    }

    private fun fallback(f: LoraFound, s: LoraSession, generation: Long, mode: RadioSearch): LoraRadio? {
        if (f.link != "ble") return null
        val tail = f.name.takeLast(4).lowercase()
        val lan = scan.lan(3000, profile = mode)
        val match = lan.firstOrNull { it.name.lowercase().contains(tail) } ?: return null
        if (!synchronized(recovery) { current(generation) && session === s }) return null
        Diag.i("lora radio busy over ble, trying wi-fi")
        return try {
            open(match, s)
        } catch (e: IOException) {
            null
        }
    }

    private fun ready(generation: Long, s: LoraSession, selected: String?) {
        synchronized(recovery) {
            if (!current(generation) || session !== s || !s.ready) return
            val r = radio ?: return
            sessionOwn = r.id == selected
            lastError = ""
            scanNote = ""
            if (sessionOwn) privatePrefs.save("ownName" to r.name)
            val l = LoraLink(engine) { p ->
                val ok = session === s && s.send(p)
                if (ok) tx.incrementAndGet()
                ok
            }
            link = l
            if (r.link == "tcp") privatePrefs.save("lastTcp" to r.id, "lastTcpName" to r.name)
            sessionAt = System.currentTimeMillis()
            recovery.connected(elapsed())
            state = "connected"
            announce(hashOf(r.id))
            Diag.stage("lora", "", "linked", "radio ready over ${r.link}")
            engine.addLink(l)
        }
        changed()
    }

    private fun ended(generation: Long, s: LoraSession) {
        synchronized(recovery) {
            if (session !== s) return
            val connected = link != null
            val wasBle = radio?.link == "ble"
            if (connected) announce(0)
            link?.close()
            link = null
            radio = null
            session = null
            sessionOwn = false
            if (current(generation)) {
                val reason = when {
                    s.timedOut -> "radio_handshake_timeout"
                    wasBle -> scan.bluetoothIssue() ?: if (connected) "radio_dropped" else "radio_connect_failed"
                    connected -> "radio_dropped"
                    lastError.isNotEmpty() -> lastError
                    else -> "radio_connect_failed"
                }
                if (enabled()) waitForRadio(reason) else {
                    state = "off"
                    lastError = reason
                }
            }
        }
        changed()
    }

    private fun changed() {
        engine.loraChanged()
    }

    fun pauseConnection(ticket: Long): Boolean {
        synchronized(recovery) {
            if (!running || !enabled() || session != null || state != "waiting" ||
                !recovery.pause(ticket, elapsed())) return false
        }
        changed()
        return true
    }

    fun retryConnection(ticket: Long): Boolean {
        synchronized(recovery) {
            if (!running || !enabled() || session != null || state != "waiting" || !recovery.expedite(ticket)) return false
            state = "scanning"
        }
        changed()
        wake()
        return true
    }

    fun connectOwn(id: String) {
        if (id.startsWith("usb:")) LoraUsb.request(ctx, id)
        synchronized(recovery) {
            privatePrefs.save("own" to id, "ownName" to null)
            failed.remove(id)
            reset(running)
        }?.end()
        changed()
        wake()
    }

    fun disconnect() {
        synchronized(recovery) {
            privatePrefs.save("own" to null, "ownName" to null, "lastTcp" to null, "lastTcpName" to null)
            radio?.let { failed[it.id] = elapsed() + FAIL_MS }
            reset(running)
        }?.end()
        changed()
    }

    fun setAuto(on: Boolean) {
        synchronized(recovery) {
            if (on == auto()) return
            prefs.edit { putBoolean("auto", on) }
            // Automatic Wi-Fi discovery is independent of the selected station.
            if (own() == null) reset(running) else null
        }?.end()
        changed()
    }

    private fun survey(withBle: Boolean): List<LoraFound> {
        val ble = if (withBle) scan.ble(6000) else emptyList()
        if (withBle) noteScan()
        val all = LinkedHashMap<String, LoraFound>()
        for (f in ble + scan.lan(3000, session == null, manual = true)) all.putIfAbsent(f.id, f)
        val list = all.values.toList()
        if (withBle) {
            surveyBle = ble
            surveyBleAt = elapsed()
        }
        surveyRadios = list
        seenRadios = list
        surveyAt = System.currentTimeMillis()
        scannedAt = surveyAt
        changed()
        return list
    }

    fun scanRadios(): JSONArray {
        val out = JSONArray()
        val list = LoraUsb.list(ctx) + survey(true)
        val ids = HashSet<String>()
        for (f in list + scan.bonded()) {
            if (ids.add(f.id)) out.put(JSONObject().put("id", f.id).put("name", f.name).put("link", f.link))
        }
        return out
    }

    private fun nearbyCount(): Int {
        val s = session
        if (radio != null && state == "connected" && s != null && s.ready) return 1 + s.heard(System.currentTimeMillis())
        return surveyRadios.size
    }

    private fun nearbyAt(): Long {
        val s = session
        if (radio != null && state == "connected" && s != null && s.ready) return if (s.nodesAt > 0L) s.nodesAt else sessionAt
        return surveyAt
    }

    fun status(): JSONObject = synchronized(recovery) {
        val o = JSONObject().put("state", state).put("auto", auto()).put("hopLimit", LoraProto.HOP_LIMIT).put("error", lastError)
            .put("selected", own() != null)
            .put("recovery", recovery.describe(elapsed(), System.currentTimeMillis()))
            .put("nearby", nearbyCount()).put("surveyAt", nearbyAt())
        val r = radio
        if (r != null && state == "connected") {
            o.put("radio", JSONObject().put("id", r.id).put("name", r.name))
            o.put("link", r.link)
            o.put("own", sessionOwn)
            if (sessionOwn) o.put("unread",session?.unreadCount() ?: 0)
        } else {
            o.put("own", false)
        }
        o
    }
}
