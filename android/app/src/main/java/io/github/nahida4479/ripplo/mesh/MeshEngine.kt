package io.github.nahida4479.ripplo.mesh

import io.github.nahida4479.ripplo.bridge.WifiPermissions
import androidx.core.content.edit
import io.github.nahida4479.ripplo.commitChanges
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.wifi.WifiManager
import android.os.PowerManager
import io.github.nahida4479.ripplo.data.Inbox
import io.github.nahida4479.ripplo.platform.Diag
import io.github.nahida4479.ripplo.platform.Notifier
import io.github.nahida4479.ripplo.platform.Opener
import io.github.nahida4479.ripplo.transport.Link
import io.github.nahida4479.ripplo.transport.Transport
import io.github.nahida4479.ripplo.transport.ble.BleTransport
import io.github.nahida4479.ripplo.transport.lan.LanTransport
import io.github.nahida4479.ripplo.transport.lora.LoraTransport
import io.github.nahida4479.ripplo.transport.wifiaware.WifiAwareTransport
import io.github.nahida4479.ripplo.transport.wifidirect.WifiDirectTransport
import java.nio.ByteBuffer
import java.security.SecureRandom
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal class MeshEngine private constructor(internal val ctx: android.app.Application) : Router.Host {
    interface Listener {
        fun onPacket(packet: ByteArray, from: String)
        fun onNeighbor(node: String, up: Boolean, medium: String, kbps: Long)
        fun acceptsControl(): Boolean = false
        fun onDataStored() {}
        fun onStored(item: Inbox.Item): Boolean = false
        fun onLora() {}
        fun onLoraReach(dest: String) {}
    }

    internal val rx: ExecutorService = Executors.newSingleThreadExecutor { r -> daemon(r, "ripplo-rx") }
    private val sched: ScheduledExecutorService = Executors.newScheduledThreadPool(2) { r -> daemon(r, "ripplo-sched") }
    private val prefs: SharedPreferences = ctx.getSharedPreferences("ripplo_mesh", Context.MODE_PRIVATE)
    private val inbox = Inbox(ctx)
    @Volatile private var nearbyOff = prefs.getBoolean("nearbyOff", false)
    @Volatile private var directMesh = prefs.getBoolean("directMesh", false)
    @Volatile private var visibleCard: String? = null
    @Volatile private var visibleUntil = 0L
    @Volatile private var nodeTag: String = Packet.hex(Packet.newId())
    private val wake: PowerManager.WakeLock
    private val wifiLock: WifiManager.WifiLock
    private val multicastLock: WifiManager.MulticastLock
    private var tickCount = 0
    private var lonelySince = 0L
    private var lastForegroundScan = 0L
    internal val power = PowerPolicy(ctx) { applyPower() }.also {
        it.radioChanged = { medium, on -> retryUnavailable(medium, on) }
    }

    private fun grantedRadios(): Set<String> = buildSet {
        fun granted(permission: String) =
            ctx.checkSelfPermission(permission) == android.content.pm.PackageManager.PERMISSION_GRANTED
        if (granted(android.Manifest.permission.BLUETOOTH_SCAN) &&
            granted(android.Manifest.permission.BLUETOOTH_CONNECT) &&
            granted(android.Manifest.permission.BLUETOOTH_ADVERTISE)) add("ble")
        val wifi = if (android.os.Build.VERSION.SDK_INT >= 33)
            android.Manifest.permission.NEARBY_WIFI_DEVICES else android.Manifest.permission.ACCESS_FINE_LOCATION
        if (granted(wifi)) add("wifi-direct")
        if (android.os.Build.VERSION.SDK_INT >= 37 &&
            granted(WifiPermissions.LOCAL_NETWORK)) add("lan")
    }

    private var lastGranted = grantedRadios()

    internal fun retryUnavailable(medium: String? = null, on: Boolean = true) {
        sched.execute {
            synchronized(this) {
                if (medium != null && !on) {
                    transports.forEach { it.retryUnavailable(medium, false) }
                    return@synchronized
                }
                val granted = grantedRadios()
                val changed = if (medium == null) granted - lastGranted else setOf(medium)
                if (medium == null) lastGranted = granted
                if (running && !nearbyOff) {
                    for (radio in changed) transports.forEach {
                        it.retryUnavailable(radio, on, medium == null, allowed = radio in granted)
                    }
                }
            }
        }
    }
    private val lock = Any()
    private val selections = HashMap<String, LinkSelection>()
    private val byNode = HashMap<String, MutableList<Link>>()
    private val pending = HashSet<Link>()
    private val transports = ArrayList<Transport>()
    private val seen = HashMap<String, MutableMap<String, Long>>()
    @Volatile private var router: Router? = null
    @Volatile private var running = false
    @Volatile private var selfTag: ByteArray? = null
    private var tickTask: ScheduledFuture<*>? = null
    @Volatile private var listener: Listener? = null
    @Volatile private var jsAttached = false
    @Volatile private var loraOnly = false

    init {
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
        wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ripplo:mesh")
        wake.setReferenceCounted(false)
        val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        wifiLock = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "ripplo:wifi")
        wifiLock.setReferenceCounted(false)
        multicastLock = wm.createMulticastLock("ripplo:mdns")
        multicastLock.setReferenceCounted(false)
    }

    private val lockGuard = Any()

    private fun applyPower() {
        holdLocks(true)
    }

    private fun holdLocks(hold: Boolean) = synchronized(lockGuard) {
        val full = hold && running && !nearbyOff && power.fullLocks()
        try {
            if (full) wake.acquire(WAKE_LEASE_MS)
            else if (wake.isHeld) wake.release()
        } catch (_: RuntimeException) {
            Diag.w("mesh CPU lock unavailable")
        }
        try {
            if (full && !wifiLock.isHeld) wifiLock.acquire()
            else if (!full && wifiLock.isHeld) wifiLock.release()
        } catch (_: RuntimeException) {
            Diag.w("mesh Wi-Fi lock unavailable")
        }
        try {
            if (full && !multicastLock.isHeld) multicastLock.acquire()
            else if (!full && multicastLock.isHeld) multicastLock.release()
        } catch (_: RuntimeException) {
            Diag.w("mesh multicast lock unavailable")
        }
    }

    fun nodeTag(): String = nodeTag

    fun isRunning(): Boolean = running

    @Synchronized
    fun canBootstrapInbox(serviceEngine: Boolean, attached: Boolean) =
        PersistentInboxPolicy.canBootstrap(serviceEngine, attached, MeshService.active,
            running, background(), authenticatedTag, selfTag)

    fun background(): Boolean = prefs.getBoolean("background", true)

    fun setListener(l: Listener?) {
        listener = l
    }

    fun setJsAttached(v: Boolean) {
        jsAttached = v
    }

    private var resumeRetry: ScheduledFuture<*>? = null
    private var resumeGeneration = 0L
    private var authenticatedTag: ByteArray? = null

    private fun sealResume(self: ByteArray): String? = try {
        val protected = Shared.seal(Shared.metadataKey(ctx), self, "mesh/resume-v1")
        android.util.Base64.encodeToString(protected, android.util.Base64.NO_WRAP)
    } catch (error: Exception) {
        Diag.w("mesh resume unavailable " + error.javaClass.simpleName)
        null
    }

    private fun retryResume(self: ByteArray, generation: Long, attempt: Int) {
        val delay = PersistentInboxPolicy.retryDelay(attempt, background(), true) ?: return
        resumeRetry = sched.schedule({
            synchronized(this) {
                if (generation == resumeGeneration && running && background() && self.contentEquals(selfTag)) {
                    val sealed = sealResume(self)
                    if (sealed != null && prefs.commitChanges { putString("sealedTag", sealed).remove("pendingTag") }) {
                        authenticatedTag = self.copyOf()
                    } else {
                        retryResume(self, generation, attempt + 1)
                    }
                }
            }
        }, delay, TimeUnit.MILLISECONDS)
    }

    @Synchronized
    fun start(self: ByteArray, background: Boolean, launchService: Boolean,
              pause: Boolean = nearbyOff, direct: Boolean = directMesh) {
        val changed = pause != nearbyOff
        val other = selfTag?.contentEquals(self) == false
        nearbyOff = pause
        directMesh = direct
        if (pause || other) setHello("", true)
        resumeRetry?.cancel(false)
        val generation = ++resumeGeneration
        val edit = prefs.edit().remove("selfTag").remove("helloCard").remove("helloHidden")
            .putBoolean("background", background)
            .putBoolean("nearbyOff", pause).putBoolean("directMesh", direct)
        val sealed = if (background) sealResume(self) else null
        val previous = prefs.getString("sealedTag", null)
        edit.remove("pendingTag")
        when {
            sealed != null -> edit.putString("sealedTag", sealed)
            PersistentInboxPolicy.keepPrevious(background, authenticatedTag, self) -> Unit
            background && authenticatedTag == null && !other && !previous.isNullOrBlank() -> {
                // Cold start before opening the old tag. It is not authorized
                // until both authentication and the requested identity match.
                edit.putString("pendingTag", PersistentInboxPolicy.binding(previous, self))
            }
            else -> {
                edit.remove("sealedTag")
                authenticatedTag = null
            }
        }
        check(edit.commit())
        if (sealed != null) authenticatedTag = self.copyOf()
        else if (background) retryResume(self.copyOf(), generation, 0)
        if (!changed && running && self.contentEquals(selfTag)) {
            if (launchService) MeshService.launch(ctx)
            return
        }
        if (running) stop(false)
        suspendedForVisibility = false
        nodeTag = Packet.hex(Packet.newId())
        selfTag = self
        router = Router(this, self)
        running = true
        Diag.i("engine start node=" + nodeTag.substring(0, 8) + " self=" + Packet.hex(self).substring(0, 8))
        if (nearbyOff) {
            if (launchService) MeshService.launch(ctx)
            return
        }
        power.start()
        holdLocks(true)
        transports.add(WifiAwareTransport(ctx, this))
        transports.add(BleTransport(ctx, this))
        transports.add(LanTransport(ctx, this))
        transports.add(LoraTransport(ctx, this))
        try {
            val k = Class.forName("io.github.nahida4479.ripplo.transport.nearby.NearbyTransport")
            transports.add(k.getDeclaredConstructor(Context::class.java, MeshEngine::class.java).newInstance(ctx, this) as Transport)
        } catch (ignored: ReflectiveOperationException) {
            transports.add(WifiDirectTransport(ctx, this))
        }
        for (t in transports) sched.execute {
            synchronized(this) { if (running && !nearbyOff && t in transports) t.start() }
        }
        tickTask = sched.scheduleWithFixedDelay({ tick() }, TICK_SECONDS, TICK_SECONDS, TimeUnit.SECONDS)
        if (launchService) MeshService.launch(ctx)
    }

    @Synchronized
    fun resumeFromPrefs(): Boolean {
        if (running) return background()
        val saved = prefs.getString("sealedTag", null) ?: return false
        if (!PersistentInboxPolicy.resume(background(), saved)) return false
        // Let temporary keystore failures reach the bounded service retry.
        val key = Shared.metadataKey(ctx)
        val self = try {
            Shared.open(key, android.util.Base64.decode(saved, android.util.Base64.NO_WRAP), "mesh/resume-v1")
        } catch (_: IllegalArgumentException) {
            return false
        } catch (_: javax.crypto.AEADBadTagException) {
            return false
        }
        if (!PersistentInboxPolicy.matches(saved, prefs.getString("pendingTag", null), self)) {
            Diag.w("mesh resume rejected identity mismatch")
            return false
        }
        authenticatedTag = self.copyOf()
        start(self, true, false, pause = nearbyOff)
        return true
    }

    private var suspendedForVisibility = false

    @Synchronized
    internal fun suspendWhenIdle() {
        if (!running || background() || transferring()) return
        stop(false)
        suspendedForVisibility = true
    }

    @Synchronized
    internal fun restoreVisibility() {
        if (!suspendedForVisibility || running || background()) return
        val tag = selfTag ?: return
        start(tag, false, false)
    }

    fun stop() {
        stop(true)
    }

    @Synchronized
    private fun stop(clear: Boolean) {
        suspendedForVisibility = false
        running = false
        Diag.i("engine stop clear=$clear")
        holdLocks(false)
        power.stop()
        tickTask?.cancel(false)
        for (t in transports) t.stop()
        transports.clear()
        val all = ArrayList<Link>()
        synchronized(lock) {
            for (l in byNode.values) all.addAll(l)
            all.addAll(pending)
        }
        for (l in all) l.close()
        router = null
        if (clear) {
            resumeGeneration++
            resumeRetry?.cancel(false)
            authenticatedTag = null
            setHello("", true)
            prefs.edit { remove("selfTag").remove("sealedTag").remove("pendingTag").remove("helloCard") }
            ctx.stopService(Intent(ctx, MeshService::class.java))
        }
    }

    private fun tick() {
        val all = ArrayList<Link>()
        synchronized(lock) {
            for (l in byNode.values) all.addAll(l)
        }
        val now = System.nanoTime()
        tickCount++
        // Renew only from the existing scheduler. A stalled or stopped engine
        // cannot keep the CPU awake indefinitely. Leave short traffic locks alone.
        if (tickCount % 6 == 0 && power.fullLocks()) holdLocks(true)
        val stuck = ArrayList<Link>()
        synchronized(lock) {
            for (l in pending) if (now - l.born > 30L * 1000000000L) stuck.add(l)
        }
        for (l in stuck) {
            Diag.i("hello timeout close " + l.medium)
            l.close()
        }
        val idle = power.idleProfile()
        for (l in all) {
            if (l.medium == "lora") continue
            if (now - l.lastRx > QUIET_NANOS) {
                if (++l.strikes >= (if (l.medium == "ble" || l.medium == "l2cap") 6 else 2)) {
                    val node = l.node
                    Diag.i("quiet close " + l.medium + " node=" + (node?.substring(0, 8) ?: "none"))
                    l.close()
                }
                continue
            }
            l.strikes = 0
            val asked = l.pingStartNanos
            val due = asked == 0L || now - asked > QUIET_NANOS
            if (due && idle.pingDue(l.medium, tickCount)) sendPing(l)
        }
        // Notify pending senders even when a silent socket has not closed yet.
        val multiple = synchronized(lock) { byNode.filterValues { it.size > 1 }.keys }
        for (node in multiple) emitBest(node, changesOnly = true)
        val fn = forceNode
        if (fn != null) {
            if (System.currentTimeMillis() >= forceUntil) forceEnd(fn) else forceEnforce(fn)
        }
        val current = transports.toList()
        for (t in current) t.tick()
        val lonely = synchronized(lock) { byNode.isEmpty() }
        val nowMs = System.currentTimeMillis()
        if (tickCount % 12 == 0) synchronized(lock) {
            seen.values.removeAll { media ->
                media.values.removeAll { nowMs - it !in 0L until 120000L }
                media.isEmpty()
            }
            helloAt.values.removeAll { nowMs - it !in 0L until 5000L }
        }
        if (lonely) {
            if (lonelySince == 0L) lonelySince = nowMs
        } else {
            lonelySince = 0L
        }
        val lonelyTicks = power.lonelyTicks()
        if (lonelyTicks > 0 && tickCount % lonelyTicks == 0 && lonely && forceNode == null) {
            for (t in current) sched.execute { t.rescanNow() }
        }
        val probeTicks = power.probeTicks(!lonely, if (lonelySince == 0L) 0L else nowMs - lonelySince)
        if (probeTicks > 0 && tickCount % probeTicks == 0 && forceNode == null && !forcing()) {
            val name = if ((tickCount / probeTicks) % 2 == 0) "ble" else "wifi-direct"
            for (t in current) if (t.name() == name) sched.execute { t.probeNow() }
        }
    }

    private val helloAt = HashMap<String, Long>()

    private fun touchWake() = synchronized(lockGuard) {
        if (!running || nearbyOff || wake.isHeld) return@synchronized
        try {
            wake.acquire(30000)
        } catch (ignored: RuntimeException) {
        }
    }

    internal fun addLink(link: Link): Boolean {
        if (!running || nearbyOff) {
            link.close()
            return false
        }
        synchronized(lock) { pending.add(link) }
        Diag.i("link add " + link.medium + " outbound=" + link.outbound)
        link.start()
        link.send(Packet.make(Packet.LINK_HELLO, ByteArray(16), Packet.unhex(nodeTag)).encode())
        return true
    }

    internal fun hasFastLink(node: String): Boolean = synchronized(lock) {
        byNode[node]?.any { k ->
            val bleish = k.medium == "ble" || k.medium == "l2cap"
            k.medium == "lan" || k.medium == "wifi-aware" || (bleish && !k.note.contains("coded"))
        } ?: false
    }

    internal fun hasLink(node: String, medium: String): Boolean = synchronized(lock) {
        byNode[node]?.any { it.medium == medium } ?: false
    }

    internal fun linkDown(link: Link) {
        var down = false
        val node = link.node
        synchronized(lock) {
            pending.remove(link)
            if (node != null) {
                val l = byNode[node]
                if (l != null && l.remove(link) && l.isEmpty()) {
                    byNode.remove(node)
                    selections.remove(node)
                    down = true
                }
            }
        }
        Diag.i("link down " + link.medium + " node=" + (node?.substring(0, 8) ?: "none") + " last=" + down)
        if (node != null) Diag.stage(link.medium, node, "closed", "link down, last=$down")
        if (down && node != null) {
            router?.linkDown(node)
            emitBest(node, lost = link)
            scheduleRescan()
        } else if (node != null) {
            emitBest(node)
        }
    }

    private var lastRescan = 0L

    private fun scheduleRescan() {
        if (!running || forceNode != null) return
        val now = System.currentTimeMillis()
        synchronized(lock) {
            if (now - lastRescan < RESCAN_GAP_MS) return
            lastRescan = now
        }
        sched.schedule({
            if (running) {
                Diag.i("rescan after losing a neighbor")
                for (t in transports.toList()) t.rescanNow()
            }
        }, 1500, TimeUnit.MILLISECONDS)
    }

    // Serialize the snapshot with the event. An old disconnect must not
    // remove a replacement that registered while linkDown was running.
    private val neighborEvents = Any()

    private fun emitBest(node: String, changesOnly: Boolean = false, lost: Link? = null) {
        synchronized(neighborEvents) {
            val best = synchronized(lock) {
                val path = sortedLinks(node).firstOrNull()
                val choice = selections[node]
                if (path != null && choice != null) {
                    if (changesOnly && choice.announced == path.medium) return
                    choice.announced = path.medium
                }
                path
            }
            if (best != null) listener?.onNeighbor(node, true, best.medium, best.kbps)
            else if (lost != null) listener?.onNeighbor(node, false, lost.medium, lost.kbps)
        }
    }

    internal fun announceRadio(hash: Int) {
        val b = byteArrayOf(0xFE.toByte(), 3, (hash ushr 24).toByte(), (hash ushr 16).toByte(), (hash ushr 8).toByte(), hash.toByte())
        for (n in neighbors()) {
            if (n == RADIO_NODE) continue
            try {
                sendApp(n, b)
            } catch (ignored: RuntimeException) {
            }
        }
    }

    internal fun loraChanged() {
        listener?.onLora()
    }

    fun onForeground() {
        lora()?.wake()
        val now = System.currentTimeMillis()
        if (running && forceNode == null && now - lastForegroundScan >= FOREGROUND_SCAN_GAP_MS) {
            lastForegroundScan = now
            Diag.i("app opened: scanning for neighbors now")
            for (t in transports.toList()) sched.execute {
                t.rescanNow()
                if (t.name() != "wifi-direct") t.probeNow()
            }
        }
    }

    internal fun lora(): LoraTransport? = transports.toList().firstOrNull { it is LoraTransport } as LoraTransport?

    private fun sortedLinks(node: String): List<Link> = synchronized(lock) {
        val out = byNode[node]?.filterTo(ArrayList()) { it.alive.get() } ?: return emptyList()
        selections.getOrPut(node) { LinkSelection() }.order(out, System.nanoTime())
        out
    }

    internal fun onFrame(link: Link, frame: ByteArray) {
        val r = router
        if (r == null || !link.alive.get()) return
        val now = System.currentTimeMillis()
        if (now - link.windowStart >= 1000) {
            link.windowStart = now
            link.windowCount = 0
        }
        if (++link.windowCount > 200) return
        val p = try {
            Packet.decode(frame)
        } catch (e: IllegalArgumentException) {
            if (frame.size < Packet.HEADER || frame[0].toInt() == 1) link.close()
            return
        }
        when (p.type) {
            Packet.LINK_HELLO -> {
                if (p.payload.size < 16) {
                    link.close()
                    return
                }
                onHello(link, Packet.hex(p.payload.copyOf(16)))
            }
            Packet.PING -> {
                if (link.node != null && p.payload.size >= 16) {
                    link.send(Packet.make(Packet.PONG, ByteArray(16), p.payload.copyOf(16)).encode())
                }
            }
            Packet.PONG -> onPong(link, p)
            else -> {
                val from = link.node ?: return
                if (p.type == Packet.APP && p.payload.size == 2 && p.payload[0] == 0xFE.toByte()) {
                    for (t in transports.toList()) t.onPeerRequest(p.payload[1].toInt())
                    return
                }
                if (p.type == Packet.APP && p.payload.size == 6 && p.payload[0] == 0xFE.toByte() && p.payload[1] == 3.toByte()) {
                    var h = 0
                    for (i in 2 until 6) h = (h shl 8) or (p.payload[i].toInt() and 255)
                    lora()?.peerRadio(from, h)
                    return
                }
                if (p.type == Packet.DATA || p.type == Packet.ACK) touchWake()
                if (p.type == Packet.APP && p.payload.isNotEmpty() && p.payload[0] == '{'.code.toByte()) {
                    Diag.i("app in " + from.substring(0, 8) + " via " + link.medium + " " + p.payload.size + "B js=" + jsAttached)
                }
                r.onPacket(p, from)
            }
        }
    }

    private fun onHello(link: Link, tag: String) {
        if (link.node != null) return
        link.helloTag = tag
        link.helloHook?.accept(tag)
        if (tag == nodeTag) {
            link.close()
            return
        }
        if (forceVetoes(tag, link)) {
            Diag.stage("force", tag, "closed", "refused a ${link.medium} link while ${forceSpec} is forced")
            link.close()
            return
        }
        val toClose = ArrayList<Link>()
        var loser = false
        synchronized(lock) {
            if (!link.alive.get() || !pending.remove(link)) return
            val list = byNode.getOrPut(tag) { ArrayList() }
            val initNew = if (link.outbound) nodeTag else tag
            for (o in list) {
                if (o.medium != link.medium) continue
                val initOld = if (o.outbound) nodeTag else tag
                if (initNew < initOld) {
                    toClose.add(o)
                } else {
                    loser = true
                }
            }
            if (loser) {
                if (list.isEmpty()) byNode.remove(tag)
            } else {
                link.node = tag
                list.add(link)
            }
        }
        Diag.i("hello " + tag.substring(0, 8) + " via " + link.medium + " outbound=" + link.outbound + " loser=" + loser + " replaced=" + toClose.size)
        if (loser) {
            link.close()
            return
        }
        for (o in toClose) o.close()
        emitBest(tag)
        sendPing(link)
    }

    private val pingRandom = SecureRandom()

    private var videoScanAt = 0L

    fun checkVideoPath(node: String, discover: Boolean) {
        if (!running || loraOnly) return
        sched.execute {
            if (running && !loraOnly) {
                val paths = sortedLinks(node)
                for (link in paths) sendPing(link, videoCheck = true)
                // Reuse LAN discovery only on an explicit request over Bluetooth.
                // Leave the voice connection in place and respect forced transports.
                if (discover && forceNode == null && paths.isNotEmpty() &&
                    paths.all { it.medium == "ble" || it.medium == "l2cap" }) {
                    val now = System.nanoTime()
                    val scan = synchronized(lock) {
                        if (videoScanAt != 0L && now - videoScanAt < 20_000_000_000L) false
                        else {
                            videoScanAt = now
                            true
                        }
                    }
                    if (scan) transports.toList().firstOrNull { it is LanTransport }?.rescanNow()
                }
            }
        }
    }

    private fun sendPing(link: Link, videoCheck: Boolean = false): Unit = synchronized(link) {
        if (link.medium == "lora") return
        if (link.node == null || !link.alive.get()) return
        val now = System.nanoTime()
        val slow = link.medium == "ble" || link.medium == "l2cap" || link.note.contains("coded")
        if (videoCheck) {
            if (slow || !VideoProbe.canCheck(link.medium, now, link.probeAt, link.pingStartNanos)) return
        } else if (link.pingStartNanos != 0L && now - link.pingStartNanos <= QUIET_NANOS) {
            return // An on-demand check raced the periodic tick.
        }
        val filler = if (videoCheck) 16384
        else if (slow || power.idleProfile() != IdleProfile.NORMAL) 0 else VideoProbe.filler(
            now, link.lastVideoNanos, link.kbps, link.probeAt == 0L || now - link.probeAt > PROBE_NANOS
        )
        val probe = filler > 0
        val b = ByteBuffer.allocate(16 + filler)
        val nonce = pingRandom.nextLong()
        b.putLong(nonce).putLong(System.currentTimeMillis())
        val p = Packet.make(Packet.PING, ByteArray(16), b.array())
        link.pingNonce = nonce
        link.pingBits = (Packet.HEADER + b.capacity() + 4) * 8
        link.pingProbe = probe
        if (probe) link.probeAt = now
        link.pingStartNanos = now
        if (!link.send(p.encode())) link.pingStartNanos = 0L
    }

    private fun onPong(link: Link, p: Packet) {
        val node = link.node
        if (node == null || p.payload.size < 8) return
        synchronized(link) {
            if (link.pingStartNanos == 0L || ByteBuffer.wrap(p.payload).long != link.pingNonce) return
            val ms = maxOf(1L, (System.nanoTime() - link.pingStartNanos) / 1000000L)
            link.pingStartNanos = 0
            link.rttMs = ms
            if (!link.pingProbe) return
            link.kbps = maxOf(1L, link.pingBits / ms)
        }
        emitBest(node)
    }

    override fun sendOn(to: String, p: Packet, medium: String): Boolean {
        if (nearbyOff || loraOnly || p.type != Packet.DATA || to == RADIO_NODE) return false
        val bytes = p.encode()
        val sent = sortedLinks(to).any { link ->
            val allowed = when (medium) {
                "localWifi" -> link.medium in setOf("wifi-direct", "wifi-aware", "lan", "aware", "wifi")
                "bluetooth" -> link.medium in setOf("ble", "l2cap", "bluetooth")
                else -> false
            }
            allowed && link.send(bytes)
        }
        if (sent) touchWake()
        return sent
    }

    override fun send(to: String, p: Packet): Boolean {
        val bytes = p.encode()
        if (p.type == Packet.APP && (p.payload.firstOrNull()?.toInt() == 4 || p.payload.firstOrNull()?.toInt() == 7)) {
            if (loraOnly) return false
            val best = sortedLinks(to).firstOrNull() ?: return false
            if (!allowsCallFrame(best.medium, p.payload.first().toInt(), p.payload.size)) return false
            return best.send(bytes).also { sent ->
                if (sent && (p.payload.first().toInt() == 4 && p.payload.size > 31 ||
                        p.payload.size > 1024)) best.lastVideoNanos = System.nanoTime()
            }
        }
        val sent = sortedLinks(to).any { it.send(bytes) }
        if (sent && (p.type == Packet.DATA || p.type == Packet.ACK)) touchWake()
        return sent
    }

    override fun routed(dest: String, via: String) {
        if (via == RADIO_NODE) listener?.onLoraReach(dest)
    }

    override fun onlyVia(): String? = if (loraOnly) RADIO_NODE else null

    fun loraOnly(): Boolean = loraOnly

    fun setLoraOnly(on: Boolean) {
        loraOnly = on
        Diag.i("dev: own messages go " + (if (on) "over LoRa only" else "over every link"))
    }

    override fun relayAllowed(): Boolean = !nearbyOff && !directMesh && power.relayAllowed()

    override fun neighbors(): List<String> = synchronized(lock) { ArrayList(byNode.keys) }

    private val fileSession = java.util.concurrent.atomic.AtomicReference<DirectFile?>()

    fun transferring() = fileSession.get() != null
    fun startFile(session: DirectFile) = fileSession.compareAndSet(null, session).also {
        if (it) power.fileActivity(transferring())
    }
    fun endFile(session: DirectFile) = fileSession.compareAndSet(session, null).also {
        if (it) power.fileActivity(transferring())
    }

    fun sendFile(node: String, size: Long, payload: ByteArray): Boolean {
        if (loraOnly || payload.firstOrNull() != DirectFile.TAG) return false
        val packet = Packet(Packet.APP, 1, 0, Packet.newId(), ByteArray(16), payload).encode()
        if (packet.size > Packet.MAX_PACKET) return false
        val file = fileSession.get() ?: return false
        if (file.node != node || file.size != size) return false
        file.paceLocal()
        if (loraOnly || fileSession.get() !== file) return false
        val link = sortedLinks(node).firstOrNull { file.accepts(it.medium) } ?: return false
        touchWake()
        return link.send(packet)
    }

    override fun deliver(p: Packet, from: String) {
        if (p.type == Packet.APP && p.payload.firstOrNull() == DirectFile.TAG) {
            fileSession.get()?.takeIf { it.node == from }?.enqueue(p.payload)
            return
        }
        val l = listener
        // Tag 2 carries authenticated, transient app controls (including gc1).
        // Keep media off this path. Dart checks identity, membership and Wi-Fi.
        val control = p.type == Packet.APP && p.payload.firstOrNull()?.toInt() == 2 &&
            background() && l?.acceptsControl() == true
        if (l != null && (jsAttached || control)) l.onPacket(p.encode(), from)
        else if (p.type == Packet.APP) answerHello(p, from)
    }

    fun setHello(card: String, hidden: Boolean) {
        // Visibility is never restored, and repeated profile updates cannot extend it.
        if (hidden || nearbyOff || card.isBlank()) {
            visibleCard = null
            visibleUntil = 0L
        } else {
            if (visibleCard == null) visibleUntil = android.os.SystemClock.elapsedRealtime() + 600_000L
            visibleCard = card
        }
    }

    private fun visibleNow() = visibleCard != null && !nearbyOff &&
        android.os.SystemClock.elapsedRealtime() < visibleUntil

    private fun answerHello(p: Packet, from: String) {
        val card = visibleCard ?: return
        if (!visibleNow() || p.payload.isEmpty() || p.payload[0] != '{'.code.toByte()) return
        val now = System.currentTimeMillis()
        synchronized(lock) {
            if (now - (helloAt[from] ?: 0L) < 5000L) return
            helloAt[from] = now
        }
        try {
            val o = JSONObject(String(p.payload, Charsets.UTF_8))
            if (o.optString("t") != "hello" || o.optInt("r", 0) != 1) return
            sendApp(from, JSONObject().put("t", "hello").put("card", card).toString().toByteArray(Charsets.UTF_8))
        } catch (ignored: JSONException) {
        }
    }

    override fun acceptData(p: Packet, from: String): Boolean {
        val target = listener
        if (!jsAttached || target == null) return storeData(p, from)
        target.onPacket(p.encode(), from)
        return true
    }

    fun storeData(p: Packet, from: String): Boolean {
        if (p.payload.isNotEmpty() && p.payload[0].toInt() == 1) {
            if (!inbox.hasRoom()) return false
            val r = Opener.process(ctx, p.payload, selfTag, ::visibleNow)
            if (r != null) {
                val receiver = listener
                val deliver = if (r.retain && receiver != null && background()) receiver::onStored else null
                return r.store(inbox, deliver)
            }
        }
        if (!inbox.add(p.encode(), from)) return false
        if (p.payload.firstOrNull()?.toInt() in listOf(1, 3)) listener?.onDataStored()
        if (p.payload.isNotEmpty() && p.payload[0].toInt() == 1) Notifier.newMessage(ctx)
        return true
    }

    fun drainInbox(restart: Boolean = false, retainedOnly: Boolean = false, acceptData: Boolean = false): List<Inbox.Item> =
        inbox.drain(restart, retainedOnly, acceptData || !retainedOnly, waitingForKey = retainedOnly && !acceptData)

    fun inboxDrainDelay() = inbox.drainDelay() ?: inbox.pageDelay() ?: inbox.recoveryDelay()
    fun stageInbox(sealed: ByteArray): String? = inbox.storeLeased(sealed, handoff = true)?.receipt
    fun deferInboxOpen(receipt: String, missingKey: Boolean) = inbox.deferOpen(receipt, missingKey)
    fun keyAvailable() = inbox.keyAvailable()
    fun storageRetry(receipt: String) = inbox.storageRetry(receipt)
    fun allowLateRetry(receipt: String) = inbox.allowLateRetry(receipt)
    fun retryReleasedInbox(receipt: String, late: Boolean) = inbox.retryReleased(receipt, late)
    fun confirmInbox(receipt: String): Boolean = inbox.confirm(receipt)

    fun dropCall(callId: String?) {
        inbox.removeCall(callId)
    }

    fun requeue(it: Inbox.Item) {
        inbox.requeue(it)
    }

    fun sendFromJs(bytes: ByteArray, via: String? = null): Int {
        val r = router ?: throw IllegalStateException("not started")
        val p = Packet.decode(bytes)
        if (p.type != Packet.DATA && p.type != Packet.DISCOVER && p.type != Packet.REPLY) throw IllegalArgumentException("type")
        if (nearbyOff || (directMesh && (p.type == Packet.DISCOVER ||
                p.type == Packet.DATA && (loraOnly || via == null || via in setOf("radio", "local", RADIO_NODE))))) return 0
        if (loraOnly && p.type == Packet.DATA) {
            val tag = RADIO_NODE
            Diag.i("lora-only send " + Packet.hex(p.id).substring(0, 8) + " lora link=" + neighbors().contains(tag))
        }
        val n = r.onPacket(p, Router.SELF, via)
        return if (p.type == Packet.REPLY) neighbors().size else n
    }

    fun sendApp(node: String, payload: ByteArray): Boolean {
        val p = Packet(Packet.APP, 1, 0, Packet.newId(), ByteArray(16), payload)
        if (p.encode().size > Packet.MAX_PACKET) throw IllegalArgumentException("size")
        return send(node, p)
    }

    internal fun noteSeen(node: String?, medium: String) {
        if (node.isNullOrEmpty()) return
        synchronized(lock) {
            seen.getOrPut(node) { HashMap() }[medium] = System.currentTimeMillis()
        }
    }

    internal fun askPeerWifiDirect(node: String): Boolean = try {
        sendApp(node, byteArrayOf(0xFE.toByte(), 2))
    } catch (e: RuntimeException) {
        false
    }

    internal fun askPeerAdvertise(node: String): Boolean = try {
        sendApp(node, byteArrayOf(0xFE.toByte(), 1))
    } catch (e: RuntimeException) {
        false
    }

    private val forceLock = Any()
    @Volatile private var forceNode: String? = null
    @Volatile private var forceSpec = ""
    @Volatile private var forceUntil = 0L
    @Volatile private var forceDial = 0L
    @Volatile private var forceDialAt = 0L

    internal fun forcing(): Boolean = System.currentTimeMillis() < forceDial

    private fun forceFamily(medium: String, spec: String): Boolean {
        val m = spec.substringBefore(":")
        return if (m == "ble") medium == "ble" || medium == "l2cap" else medium == m
    }

    private fun phyWrong(l: Link, spec: String): Boolean {
        if (l.note.isEmpty()) return false
        val coded = l.note.contains("coded")
        return (spec == "ble:coded" && !coded) || (spec == "ble:1m" && coded)
    }

    private fun forceMatches(l: Link, spec: String): Boolean {
        if (!forceFamily(l.medium, spec)) return false
        val coded = l.note.contains("coded")
        return when (spec) {
            "ble:coded" -> coded
            "ble:1m" -> !coded
            else -> true
        }
    }

    private fun forceVetoes(node: String, link: Link): Boolean {
        if (node != forceNode || System.currentTimeMillis() >= forceUntil) return false
        return !forceFamily(link.medium, forceSpec) || phyWrong(link, forceSpec)
    }

    private fun forceEnforce(node: String) {
        val spec = forceSpec
        val out = synchronized(lock) { byNode[node]?.filter { !forceFamily(it.medium, spec) || phyWrong(it, spec) } ?: emptyList() }
        for (l in out) {
            Diag.stage("force", node, "closed", "dropped a ${l.medium} link that does not match $spec")
            l.close()
        }
    }

    internal fun forceDialing() {
        val n = forceNode ?: return
        if (forceDialAt != 0L || System.currentTimeMillis() >= forceDial) return
        forceDialAt = System.currentTimeMillis()
        Diag.stage("force", n, "dialing", "peer found, ${FORCE_MS / 1000} s to bring the link up")
    }

    fun forceEnd(node: String?) {
        synchronized(forceLock) {
            if (node != null && node != forceNode) return
            forceDialAt = 0L
            forceNode = null
            forceSpec = ""
            forceUntil = 0L
            forceDial = 0L
        }
    }

    private fun describeLinks(node: String): String = synchronized(lock) {
        byNode[node]?.joinToString(", ") { it.medium + (if (it.note.isEmpty()) "" else " (" + it.note + ")") }
    } ?: "none"

    private fun forceLora(node: String): String? {
        val l = lora()
        if (l == null || !l.linked()) return "Forced lora to ${node.take(8)} failed: no LoRa radio is connected (state ${l?.state() ?: "none"})"
        synchronized(forceLock) {
            forceNode = node
            forceSpec = "lora"
            forceDialAt = 0L
            forceDial = 0L
            forceUntil = System.currentTimeMillis() + FORCE_HOLD_MS
        }
        val doomed = synchronized(lock) { byNode[node]?.let { ArrayList(it) } ?: ArrayList<Link>() }
        Diag.stage("force", node, "linked", "lora forced: closing ${doomed.size} direct links, messages to this phone now travel over LoRa only until Close")
        for (k in doomed) k.close()
        return null
    }

    fun forceConnect(node: String, spec: String): String? {
        if (spec == "lora") return forceLora(node)
        val p = spec.split(":", limit = 2)
        val t = transports.toList().firstOrNull { it.name() == p[0] }
            ?: return "Forced $spec to ${node.take(8)} failed: transport ${p[0]} does not exist in this build"
        val mark = Diag.mark()
        val start = System.currentTimeMillis()
        val before = describeLinks(node)
        synchronized(forceLock) {
            if (start < forceDial) return "Forced connection to ${node.take(8)} not started: another forced attempt is still running"
            forceNode = node
            forceSpec = spec
            forceDialAt = 0L
            forceDial = start + FORCE_FIND_MS + FORCE_MS
            forceUntil = start + FORCE_HOLD_MS
        }
        Diag.stage("force", node, "attempt", "$spec: up to ${FORCE_FIND_MS / 1000} s to find the peer, then ${FORCE_MS / 1000} s to connect; links before: $before; dropping them")
        if (p[0] == "wifi-direct") {
            val asked = askPeerWifiDirect(node)
            Diag.stage("wifi-direct", node, "scanning", if (asked) "asked the other phone to start Wi-Fi Direct discovery" else "could not ask the other phone to start Wi-Fi Direct discovery (no link)")
            try { Thread.sleep(700) } catch (ignored: InterruptedException) {}
        }
        val doomed = synchronized(lock) { byNode[node]?.let { ArrayList(it) } ?: ArrayList<Link>() }
        for (l in doomed) l.close()
        val res = java.util.concurrent.atomic.AtomicReference<Boolean?>(null)
        val worker = Thread({
            res.set(try { t.forceConnect(node, if (p.size > 1) p[1] else "") } catch (e: Exception) {
                Diag.w("force ${p[0]} threw $e")
                false
            })
        }, "ripplo-force")
        worker.isDaemon = true
        worker.start()
        var matched: Link? = null
        while (System.currentTimeMillis() < (if (forceDialAt == 0L) start + FORCE_FIND_MS else forceDialAt + FORCE_MS)) {
            matched = synchronized(lock) { byNode[node]?.firstOrNull { forceMatches(it, spec) } }
            if (matched != null || res.get() == false) break
            try { Thread.sleep(150) } catch (e: InterruptedException) { break }
        }
        if (matched == null) matched = synchronized(lock) { byNode[node]?.firstOrNull { forceMatches(it, spec) } }
        if (matched != null) {
            forceDial = 0L
            Diag.stage("force", node, "linked", "${matched.medium} up after ${System.currentTimeMillis() - start} ms; other links to this phone stay blocked until Close")
            return null
        }
        val now = describeLinks(node)
        val dialed = forceDialAt != 0L
        val why = when {
            res.get() == false -> "the transport refused to start (see its last step below)"
            !dialed -> "the peer was not found over $spec within ${FORCE_FIND_MS / 1000} s, so no connection was even attempted"
            else -> "the peer was found and dialed, but no $spec link came up within ${FORCE_MS / 1000} s"
        }
        val n8 = node.take(8)
        val steps = Diag.since(mark).filter { (it.contains(" $n8 ") || it.contains("force") || it.contains(" ${p[0]} ")) && !it.contains("scan hit") }.takeLast(16)
        forceEnd(node)
        for (x in transports.toList()) sched.execute { x.tick() }
        val msg = "Forced $spec to $n8 failed: $why. Links before: $before. Links now: $now. Steps:\n" + steps.joinToString("\n").ifEmpty { "(no transport reported any step)" }
        Diag.stage("force", node, "failed", msg)
        return msg
    }

    fun closeLinks(node: String, medium: String) {
        val out = synchronized(lock) {
            byNode[node]?.filter { k -> k.medium == medium || (medium == "ble" && k.medium == "l2cap") } ?: emptyList()
        }
        for (k in out) k.close()
    }

    fun transportsJson(): JSONArray {
        val out = JSONArray()
        for (t in transports.toList()) {
            try {
                out.put(JSONObject().put("name", t.name()).put("running", t.running).put("unsupported", t.unsupported()))
            } catch (ignored: JSONException) {
            }
        }
        return out
    }

    @Synchronized
    fun rangingPeer(node: String): android.net.wifi.aware.PeerHandle? {
        if (!running || !hasLink(node, "wifi-aware")) return null
        return transports.filterIsInstance<WifiAwareTransport>().firstOrNull()?.rangingPeer(node)
    }

    fun bluetoothPeers(visible: Set<String>): Map<String, android.bluetooth.BluetoothDevice> {
        val links = synchronized(lock) {
            visible.mapNotNull { node ->
                byNode[node]?.firstOrNull {
                    it.alive.get() && (it.medium == "ble" || it.medium == "l2cap")
                }?.let { node to it }
            }
        }
        return links.mapNotNull { (node, link) ->
            link.bluetoothPeer?.takeIf { link.alive.get() }?.let { node to it }
        }.toMap()
    }

    fun neighborsJson(): JSONArray {
        val out = JSONArray()
        for (node in neighbors()) {
            val links = sortedLinks(node)
            if (links.isEmpty()) continue
            try {
                val o = JSONObject()
                o.put("node", node)
                o.put("medium", links[0].medium)
                o.put("kbps", links[0].kbps)
                if (links[0].medium == "lora") o.put("name", lora()?.radioName() ?: "")
                o.put("rttMs", links[0].rttMs)
                val ls = JSONArray()
                for (l in links) ls.put(JSONObject().put("medium", l.medium).put("kbps", l.kbps).put("rttMs", l.rttMs).put("outbound", l.outbound).put("note", l.note))
                o.put("links", ls)
                val sn = JSONArray()
                val now = System.currentTimeMillis()
                synchronized(lock) {
                    seen[node]?.forEach { (k, v) -> if (now - v < 120000L) sn.put(k) }
                }
                o.put("seen", sn)
                out.put(o)
            } catch (ignored: JSONException) {
            }
        }
        return out
    }

    companion object {
        private val RADIO_NODE = Packet.hex(io.github.nahida4479.ripplo.transport.lora.LoraLink.TAG)
        private const val QUIET_NANOS = 30L * 1000000000L
        private const val TICK_SECONDS = 5L
        private const val WAKE_LEASE_MS = 90_000L
        private const val FOREGROUND_SCAN_GAP_MS = 20000L
        private const val RESCAN_GAP_MS = 8000L
        private const val FORCE_MS = 20000L
        private const val FORCE_FIND_MS = 15000L
        private const val FORCE_HOLD_MS = 10L * 60L * 1000L
        private const val PROBE_NANOS = 120L * 1000000000L
        private var instance: MeshEngine? = null

        @JvmStatic
        @Synchronized
        fun get(ctx: Context): MeshEngine =
            instance ?: MeshEngine(ctx.applicationContext as android.app.Application).also { instance = it }

        internal fun nominalKbps(medium: String): Long = when (medium) {
            "lan", "wifi-aware", "wifi-direct" -> 20000
            "l2cap" -> 300
            "lora" -> 1
            else -> 50
        }

        private fun daemon(r: Runnable, name: String): Thread = Thread(r, name).apply { isDaemon = true }
    }
}
