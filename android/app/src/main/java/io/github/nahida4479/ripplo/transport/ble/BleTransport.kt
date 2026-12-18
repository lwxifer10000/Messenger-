package io.github.nahida4479.ripplo.transport.ble

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.github.nahida4479.ripplo.mesh.PowerPolicy
import io.github.nahida4479.ripplo.mesh.IdleProfile
import android.os.ParcelUuid
import io.github.nahida4479.ripplo.mesh.Awaiter
import io.github.nahida4479.ripplo.mesh.MeshEngine
import io.github.nahida4479.ripplo.platform.Diag
import io.github.nahida4479.ripplo.transport.Link
import io.github.nahida4479.ripplo.transport.ble.coded.BleCoded
import io.github.nahida4479.ripplo.transport.ble.coded.CodedAdvertiser
import io.github.nahida4479.ripplo.transport.ble.l2cap.BleL2cap
import io.github.nahida4479.ripplo.transport.StreamLink
import io.github.nahida4479.ripplo.transport.Transport
import java.io.IOException
import java.util.Collections
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.min

internal class BleTransport(ctx: Context, engine: MeshEngine) : Transport(ctx, engine) {
    companion object {
        val SERVICE: UUID = UUID.fromString("6f2a0001-5c3e-4b7a-9d1e-2b9c6e1a0f01")
        val RX: UUID = UUID.fromString("6f2a0002-5c3e-4b7a-9d1e-2b9c6e1a0f01")
        val TX: UUID = UUID.fromString("6f2a0003-5c3e-4b7a-9d1e-2b9c6e1a0f01")
        val PSM: UUID = UUID.fromString("6f2a0004-5c3e-4b7a-9d1e-2b9c6e1a0f01")
        val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private const val MAX_CLIENTS = 5
        private const val NONCE_ID = 0xFFFF
        private const val DIAL_GRACE_MS = 12000L
    }

    private var mgr: BluetoothManager? = null
    private var adapter: BluetoothAdapter? = null
    private var server: BluetoothGattServer? = null
    private var txChar: BluetoothGattCharacteristic? = null
    private var advertiser: BluetoothLeAdvertiser? = null
    private var scanner: BluetoothLeScanner? = null
    @Volatile private var separateCoded = true
    private val serverLinks = ConcurrentHashMap<String, ServerLink>()
    private val mtus = ConcurrentHashMap<String, Int>()
    private val attempts = HashMap<String, Long>()
    private val addrNode = ConcurrentHashMap<String, String>()
    private val hits = ConcurrentHashMap<String, Hit>()
    private val phyNotes = ConcurrentHashMap<String, String>()
    private val fails = ConcurrentHashMap<String, Int>()
    private val since = ConcurrentHashMap<String, Long>()
    @Volatile private var nonce = newNonce()
    private val inboundSock = ConcurrentHashMap<String, StreamLink>()
    private val codedAdv = CodedAdvertiser()
    private val scanPlan = BleScanPlan()
    private var lastCleanup = 0L
    @Volatile private var lastAdvProfile = IdleProfile.NORMAL
    @Volatile private var lastAdvStart = 0L
    @Volatile private var forceNode: String? = null
    @Volatile private var boostCoded = false
    private val active = HashSet<String>()
    private val l2cap = BleL2cap(engine, { running }, active, addrNode, phyNotes, inboundSock)
    private val mine: MutableSet<Link> = Collections.synchronizedSet(HashSet<Link>())
    private val main = Handler(Looper.getMainLooper())

    private class Hit(val device: BluetoothDevice, val phy: Int, val at: Long) {
        val isCoded: Boolean get() = BleCoded.isCoded(phy)
    }

    private fun newNonce(): ByteArray = ByteArray(4).also { java.security.SecureRandom().nextBytes(it) }

    private fun nonceInt(b: ByteArray): Long =
        ((b[0].toLong() and 0xFF) shl 24) or ((b[1].toLong() and 0xFF) shl 16) or ((b[2].toLong() and 0xFF) shl 8) or (b[3].toLong() and 0xFF)

    private fun peerShouldDial(r: ScanResult, a: String, now: Long): Boolean {
        val pn = r.scanRecord?.getManufacturerSpecificData(NONCE_ID)
        if (pn == null || pn.size != 4) return false
        if (nonceInt(nonce) < nonceInt(pn)) return false
        val first = since[a] ?: now
        return now - first < DIAL_GRACE_MS
    }

    private fun codedOn(): Boolean = BleCoded.supported(adapter)

    override fun name(): String = "ble"

    override fun startImpl() {
        if (!ctx.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) throw UnsupportedOperationException("no ble")
        if (Build.VERSION.SDK_INT >= 31) {
            if (!has(Manifest.permission.BLUETOOTH_SCAN) || !has(Manifest.permission.BLUETOOTH_ADVERTISE) ||
                !has(Manifest.permission.BLUETOOTH_CONNECT)
            ) throw SecurityException("ble permissions")
        } else if (!has(Manifest.permission.ACCESS_FINE_LOCATION)) {
            throw SecurityException("location")
        }
        val m = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?
        mgr = m
        val a = m?.adapter
        adapter = a
        if (a == null || !a.isEnabled) throw IllegalStateException("bluetooth off")
        if (Build.VERSION.SDK_INT >= 29) {
            try { l2cap.startServer(a) } catch (ignored: Exception) { }
        }
        openServer()
        startScan()
    }

    override fun stopImpl() {
        synchronized(scanLock) {
            main.removeCallbacksAndMessages(null)
            restartPending = false
            boostCoded = false
            stopScans()
        }
        stopAdvertising()
        hits.clear()
        fails.clear()
        since.clear()
        advertiser = null
        val all = synchronized(mine) { mine.toTypedArray() }
        for (l in all) l.close()
        try {
            server?.close()
        } catch (_: SecurityException) {
            Diag.w("BLE permission revoked during cleanup")
        } catch (e: RuntimeException) {
            Diag.w("BLE cleanup failed: " + e.javaClass.simpleName)
        }
        server = null
        l2cap.stop()
        synchronized(active) { active.clear(); attempts.clear() }
    }

    override fun forceConnect(node: String, option: String): Boolean {
        val coded = "coded" == option
        val phy = if (coded) "coded" else "1m"
        if (adapter == null || !running) {
            Diag.stage("ble", node, "rejected", "BLE transport not running")
            return false
        }
        Diag.stage("ble", node, "attempt", phy)
        forceNode = node
        var started = 0
        if (!hasHit(coded)) {
            val asked = engine.askPeerAdvertise(node)
            Diag.stage("ble", node, "scanning", (if (asked) "asked the other phone to advertise, " else "") + "restarting scan, waiting for a $phy hit")
            boostCoded = coded
            restartScan()
            val end = SystemClock.elapsedRealtime() + 15000
            while (!hasHit(coded) && SystemClock.elapsedRealtime() < end && running && engine.forcing()) {
                try { Thread.sleep(500) } catch (e: InterruptedException) { break }
            }
            if (coded) {
                main.postDelayed({
                    boostCoded = false
                    restartScan()
                }, 3000)
            }
        }
        if (hasHit(coded)) {
            val settle = SystemClock.elapsedRealtime() + 3000
            while (!freeHit(coded) && SystemClock.elapsedRealtime() < settle && running) {
                try { Thread.sleep(200) } catch (e: InterruptedException) { break }
            }
            if (freeHit(coded)) {
                engine.forceDialing()
                started = connectHits(coded)
            } else {
                Diag.stage("ble", node, "rejected", "a $phy connection attempt is already running, try again in 20 s")
                return false
            }
        }
        Diag.i("ble force $phy started=$started")
        if (started == 0) Diag.stage("ble", node, "rejected", "no $phy advertising seen from the other phone (is it on the new version, Bluetooth on, in range?)")
        return started > 0
    }

    private fun dialInProgress(): Boolean = synchronized(mine) {
        mine.any { it is ClientLink && !it.registered && it.alive.get() }
    }

    private fun freeHit(coded: Boolean): Boolean {
        val now = SystemClock.elapsedRealtime()
        for (h in hits.values) {
            if (now - h.at > 20000 || h.isCoded != coded) continue
            synchronized(active) { if (!active.contains(h.device.address)) return true }
        }
        return false
    }

    private fun hasHit(coded: Boolean): Boolean {
        val now = SystemClock.elapsedRealtime()
        return hits.values.any { now - it.at <= 20000 && it.isCoded == coded }
    }

    override fun onPeerRequest(kind: Int) {
        if (kind == 1) {
            Diag.i("peer asked us to advertise")
            main.postDelayed({ restartAdvertising() }, 2500)
        }
    }

    private fun connectHits(coded: Boolean): Int {
        val now = SystemClock.elapsedRealtime()
        var started = 0
        val want = forceNode
        val mapped = want != null && hits.values.any { want == addrNode[it.device.address] }
        for (h in ArrayList(hits.values)) {
            if (now - h.at > 60000 || h.isCoded != coded) continue
            val a = h.device.address
            if (mapped && want != addrNode[a]) continue
            val added = synchronized(active) { active.add(a) }
            if (!added) continue
            ClientLink(h.device, BleCoded.mask(coded)).connect()
            started++
        }
        return started
    }

    override fun rescan() {
        if (adapter?.isEnabled != true || engine.forcing()) return
        if (scanPlan.canRescan(SystemClock.elapsedRealtime())) restartScan()
    }

    override fun tickImpl() {
        val a = adapter
        if (a == null || !a.isEnabled) {
            stop()
            return
        }
        val now = SystemClock.elapsedRealtime()
        val power = engine.power
        val age = now - lastAdvStart
        val changeMode = advertiser != null && age >= 5000 && power.idleProfile() != lastAdvProfile
        if (server != null && (changeMode ||
                (age > 120000 && serverLinks.isEmpty() && engine.neighbors().isEmpty()))) restartAdvertising()
        if (now - lastCleanup >= 60000) {
            lastCleanup = now
            for ((key, hit) in hits) {
                if (now - hit.at <= 120000 || !hits.remove(key, hit)) continue
                val address = key.substringBefore('/')
                if (hits.containsKey("$address/c") || hits.containsKey("$address/1")) continue
                since[address]?.let { if (it <= hit.at) since.remove(address, it) }
                synchronized(active) {
                    if (address !in active) fails.remove(address)
                }
            }
        }
        if (!boostCoded && scanPlan.refresh(now, power.lowPowerScan(), power.effective() == PowerPolicy.SAVER)) restartScan()
    }

    override fun probe() {
        if (!codedOn() || boostCoded || engine.forcing()) return
        Diag.stage("ble", "", "scanning", "periodic BLE Coded scan")
        boostCoded = true
        restartScan()
        main.postDelayed({
            boostCoded = false
            restartScan()
        }, 6000)
    }

    private fun stopAdvertising() {
        try {
            advertiser?.stopAdvertising(advCb)
        } catch (_: SecurityException) {
            Diag.w("BLE advertising permission revoked")
        } catch (e: RuntimeException) {
            Diag.w("BLE stop advertising failed: " + e.javaClass.simpleName)
        }
        codedAdv.stop(advertiser)
    }

    private fun restartAdvertising() {
        if (!running || server == null) return
        nonce = newNonce()
        stopAdvertising()
        try { startAdvertise() } catch (e: Exception) { Diag.w("ble re-advertise failed $e") }
    }

    private val scanLock = Any()
    @Volatile private var restartPending = false
    private val restartRun = Runnable {
        synchronized(scanLock) {
            restartPending = false
            if (!running || adapter == null) return@Runnable
            // A second Android callback may have extended the cooldown.
            if (scanPlan.delay(SystemClock.elapsedRealtime()) > 0) {
                restartScan()
                return@Runnable
            }
            try { startScan() } catch (_: SecurityException) {
                Diag.w("BLE scan permission revoked")
            } catch (e: Exception) {
                Diag.w("ble re-scan failed $e")
                scanFailed(false)
            }
        }
    }

    private fun restartScan() {
        synchronized(scanLock) {
            if (!running || adapter == null || restartPending) return
            restartPending = main.postDelayed(restartRun, scanPlan.delay(SystemClock.elapsedRealtime()))
        }
    }

    private fun scanFailed(throttled: Boolean) {
        scanPlan.failure(SystemClock.elapsedRealtime(), throttled)
        restartScan()
    }

    private fun stopScans() {
        val standard = scanCb
        val coded = codedScanCb
        scanCb = null
        codedScanCb = null
        for (cb in listOfNotNull(standard, coded)) {
            try {
                scanner?.stopScan(cb)
            } catch (_: SecurityException) {
                Diag.w("BLE scan permission revoked")
            } catch (e: RuntimeException) {
                Diag.w("BLE stop scan failed: " + e.javaClass.simpleName)
            }
        }
        scanner = null
    }

    private fun openServer() {
        if (ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) throw SecurityException("ble permissions")
        val srv = mgr!!.openGattServer(ctx, serverCb)
        server = srv
        if (srv == null) throw IllegalStateException("no gatt server")
        val svc = BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
        val rx = BluetoothGattCharacteristic(RX, BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE)
        val tx = BluetoothGattCharacteristic(TX, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0)
        txChar = tx
        tx.addDescriptor(BluetoothGattDescriptor(CCCD, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        val psm = BluetoothGattCharacteristic(PSM, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ)
        svc.addCharacteristic(rx)
        svc.addCharacteristic(tx)
        svc.addCharacteristic(psm)
        check(srv.addService(svc)) { "GATT service registration failed" }
    }

    private fun startAdvertise() {
        if (ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_ADVERTISE) != PackageManager.PERMISSION_GRANTED) throw SecurityException("ble permissions")
        lastAdvStart = SystemClock.elapsedRealtime()
        val adv = adapter!!.bluetoothLeAdvertiser
        advertiser = adv
        if (adv == null) return
        val profile = engine.power.idleProfile()
        val mode = when (profile) {
            IdleProfile.NORMAL -> AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY
            IdleProfile.BALANCED -> AdvertiseSettings.ADVERTISE_MODE_BALANCED
            IdleProfile.SAVER -> AdvertiseSettings.ADVERTISE_MODE_LOW_POWER
        }
        val s = AdvertiseSettings.Builder()
            .setAdvertiseMode(mode)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .setConnectable(true)
            .setTimeout(0)
            .build()
        val d = AdvertiseData.Builder()
            .setIncludeDeviceName(false)
            .addServiceUuid(ParcelUuid(SERVICE))
            .addManufacturerData(NONCE_ID, nonce)
            .build()
        adv.startAdvertising(s, d, advCb)
        lastAdvProfile = profile
        if (codedOn()) codedAdv.start(adv, d)
    }

    private fun startScan() = synchronized(scanLock) {
        stopScans()
        val low = engine.power.lowPowerScan()
        scanPlan.start(SystemClock.elapsedRealtime(), low)
        val sc = adapter?.bluetoothLeScanner
        if (sc == null) {
            scanFailed(false)
            return@synchronized
        }
        scanner = sc
        val standard = ScanCb(false)
        scanCb = standard
        val f = ScanFilter.Builder().setServiceUuid(ParcelUuid(SERVICE)).build()
        val boost = boostCoded
        val mode = if (boost) ScanSettings.SCAN_MODE_LOW_LATENCY else if (low) ScanSettings.SCAN_MODE_LOW_POWER else ScanSettings.SCAN_MODE_BALANCED
        val coded = Build.VERSION.SDK_INT >= 26 && codedOn()
        val b = ScanSettings.Builder().setScanMode(mode)
        if (coded && !separateCoded) b.setLegacy(false).setPhy(ScanSettings.PHY_LE_ALL_SUPPORTED)
        try {
            sc.startScan(listOf(f), b.build(), standard)
        } catch (e: SecurityException) {
            stopScans()
            throw e
        } catch (e: Exception) {
            Diag.w("ble scan start failed $e")
            scanFailed(false)
            return@synchronized
        }
        var dedicated = false
        if (coded && separateCoded) {
            try {
                val cs = ScanSettings.Builder().setScanMode(mode).setLegacy(false).setPhy(BluetoothDevice.PHY_LE_CODED).build()
                val extra = ScanCb(true)
                codedScanCb = extra
                sc.startScan(listOf(f), cs, extra)
                dedicated = true
            } catch (e: SecurityException) {
                stopScans()
                throw e
            } catch (e: Exception) {
                Diag.w("ble dedicated coded scan failed $e")
                separateCoded = false
                restartScan()
            }
        }
        Diag.stage("ble", "", "started", if (!coded) "scanning 1M" else if (dedicated) "scanning 1M + dedicated coded scanner" else "scanning 1M + coded")
    }

    private val advCb = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings?) {
            Diag.i("ble advertising")
            Diag.stage("ble", "", "started", "advertising 1M")
        }

        override fun onStartFailure(errorCode: Int) {
            Diag.w("ble advertise failed $errorCode")
            Diag.stage("ble", "", "failed", "advertise errorCode=$errorCode")
        }
    }

    @Volatile private var scanCb: ScanCb? = null
    @Volatile private var codedScanCb: ScanCb? = null

    private inner class ScanCb(val dedicated: Boolean) : ScanCallback() {
        private fun current() = if (dedicated) codedScanCb === this else scanCb === this

        override fun onScanFailed(errorCode: Int) = synchronized(scanLock) {
            if (!current()) return@synchronized
            Diag.w("ble scan failed $errorCode dedicated=$dedicated")
            Diag.stage("ble", "", "failed", "scan errorCode=$errorCode")
            if (errorCode == SCAN_FAILED_ALREADY_STARTED) return@synchronized
            if (dedicated && separateCoded) separateCoded = false
            // SCAN_FAILED_SCANNING_TOO_FREQUENTLY (also returned on older Android).
            scanFailed(errorCode == 6)
        }

        override fun onScanResult(callbackType: Int, result: ScanResult?) {
            if (!running || !current() || result == null) return
            val d = result.device
            val a = d.address
            val phy = if (Build.VERSION.SDK_INT >= 26) result.primaryPhy else BluetoothDevice.PHY_LE_1M
            val coded = Build.VERSION.SDK_INT >= 26 && phy == BluetoothDevice.PHY_LE_CODED
            val now = SystemClock.elapsedRealtime()
            scanPlan.hit(now)
            val key = a + (if (coded) "/c" else "/1")
            val prev = hits[key]
            if (prev == null || now - prev.at > 30000) {
                since[a] = now
                Diag.i("ble scan hit " + a + (if (coded) " coded" else ""))
            }
            hits[key] = Hit(d, phy, now)
            if (engine.forcing()) return
            val failed = (fails[a] ?: 0) > 0
            if (coded) {
                val oneM = hits[a + "/1"]
                if (oneM != null && now - oneM.at < 20000 && !failed) return
            } else {
                val c = hits[a + "/c"]
                if (failed && c != null && now - c.at < 20000) return
            }
            val known = addrNode[a]
            if (known != null && (engine.hasLink(known, "ble") || engine.hasLink(known, "l2cap"))) return
            if (coded && known != null && engine.hasFastLink(known)) return
            if (dialInProgress()) return
            if (peerShouldDial(result, a, now)) return
            synchronized(active) {
                if (active.contains(a) || active.size >= MAX_CLIENTS) return
                val last = attempts[a]
                if (last != null && now - last < 15000) return
                attempts[a] = now
                if (attempts.size > 200) attempts.clear()
                active.add(a)
            }
            ClientLink(d, BleCoded.mask(coded)).connect()
        }
    }

    private fun respond(device: BluetoothDevice, request: Int, status: Int, offset: Int, data: ByteArray?): Boolean {
        return try {
            server?.sendResponse(device, request, status, offset, data) == true
        } catch (_: SecurityException) {
            Diag.w("BLE response permission revoked")
            serverLinks[device.address]?.close()
            false
        }
    }

    private val serverCb = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService?) {
            if (server == null || status != BluetoothGatt.GATT_SUCCESS || service?.uuid != SERVICE) return
            try {
                startAdvertise()
            } catch (_: SecurityException) {
                Diag.w("BLE advertising permission revoked")
            } catch (_: IllegalStateException) {
                Diag.w("Bluetooth unavailable during service registration")
            }
        }

        override fun onConnectionStateChange(device: BluetoothDevice?, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                val a = device!!.address
                mtus.remove(a)
                serverLinks.remove(a)?.close()
                main.postDelayed({
                    if (mine.isEmpty() && SystemClock.elapsedRealtime() - lastAdvStart > 20000) restartAdvertising()
                }, 1500)
            }
        }

        override fun onPhyRead(device: BluetoothDevice?, txPhy: Int, rxPhy: Int, status: Int) {
            val a = device!!.address
            val n = BleCoded.phyNote(rxPhy)
            phyNotes[a] = n
            serverLinks[a]?.note = n
            val l2 = inboundSock[a]
            if (l2 != null && l2.alive.get()) l2.note = n
            Diag.i("ble server $n $a")
        }

        override fun onMtuChanged(device: BluetoothDevice?, mtu: Int) {
            Diag.i("ble server mtu $mtu")
            mtus[device!!.address] = mtu
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice?, requestId: Int, descriptor: BluetoothGattDescriptor?,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?
        ) {
            device ?: return
            if (responseNeeded && !respond(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)) return
            if (CCCD != descriptor?.uuid || value == null || value.isEmpty()) return
            val a = device.address
            if (value[0].toInt() != 0) {
                Diag.i("ble server link up $a")
                if (serverLinks.containsKey(a)) return
                val l = ServerLink(device)
                serverLinks[a] = l
                mine.add(l)
                if (!engine.addLink(l)) {
                    l.close()
                    return
                }
                try {
                    server?.readPhy(device)
                } catch (_: SecurityException) {
                    l.close()
                } catch (_: RuntimeException) {
                    Diag.w("BLE PHY unavailable")
                }
            } else {
                serverLinks.remove(a)?.close()
            }
        }

        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice?, requestId: Int, characteristic: BluetoothGattCharacteristic?,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?
        ) {
            device ?: return
            if (responseNeeded && !respond(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, null)) return
            val l = serverLinks[device.address]
            if (l == null || value == null || RX != characteristic?.uuid) return
            val v = value.clone()
            engine.rx.execute { l.onBytes(v, 0, v.size) }
        }

        override fun onCharacteristicReadRequest(device: BluetoothDevice?, requestId: Int, offset: Int, characteristic: BluetoothGattCharacteristic?) {
            device ?: return
            if (PSM != characteristic?.uuid) {
                respond(device, requestId, BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, offset, null)
                return
            }
            val v = l2cap.psmBytes
            if (offset !in 0..v.size) {
                respond(device, requestId, BluetoothGatt.GATT_INVALID_OFFSET, offset, null)
                return
            }
            respond(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, v.copyOfRange(offset, v.size))
        }

        override fun onNotificationSent(device: BluetoothDevice?, status: Int) {
            serverLinks[device!!.address]?.notifyDone?.signal(status == BluetoothGatt.GATT_SUCCESS)
        }
    }

    private inner class ServerLink(val device: BluetoothDevice) : Link(this@BleTransport.engine, "ble", false) {
        override val bluetoothPeer get() = device
        val notifyDone = Awaiter()

        override fun writeFrame(frame: ByteArray) {
            val m = mtus[device.address]
            val chunk = max(20, min((m ?: 23) - 3, 512))
            for (o in 0 until frame.size step chunk) {
                val slice = frame.copyOfRange(o, o + min(chunk, frame.size - o))
                notifyDone.reset()
                if (!notify(slice)) throw IOException("notify failed")
                if (!notifyDone.await(8000)) throw IOException("notify timeout")
            }
        }

        @Suppress("DEPRECATION")
        private fun notify(slice: ByteArray): Boolean {
            if (ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) return false
            val s = server ?: return false
            val c = txChar!!
            synchronized(c) {
                if (Build.VERSION.SDK_INT >= 33) {
                    return s.notifyCharacteristicChanged(device, c, false, slice) == BluetoothStatusCodes.SUCCESS
                }
                c.setValue(slice)
                return s.notifyCharacteristicChanged(device, c, false)
            }
        }

        override fun closeImpl() {
            mine.remove(this)
            serverLinks.remove(device.address, this)
            try {
                server?.cancelConnection(device)
            } catch (_: SecurityException) {
                Diag.w("BLE permission revoked during cleanup")
            } catch (e: RuntimeException) {
                Diag.w("BLE cleanup failed: " + e.javaClass.simpleName)
            }
        }
    }

    private inner class ClientLink(val device: BluetoothDevice, val phyMask: Int) : Link(this@BleTransport.engine, "ble", true) {
        override val bluetoothPeer get() = device
        val writeDone = Awaiter()
        @Volatile var gatt: BluetoothGatt? = null
        @Volatile var mtu = 23
        @Volatile var registered = false
        var rxChar: BluetoothGattCharacteristic? = null
        var psmChar: BluetoothGattCharacteristic? = null

        fun connect() {
            gatt = try {
                device.connectGatt(ctx, false, cb, BluetoothDevice.TRANSPORT_LE, phyMask)
            } catch (_: SecurityException) {
                Diag.w("BLE connect permission revoked")
                null
            } catch (e: Exception) {
                null
            }
            if (gatt == null) {
                Diag.stage("ble", device.address, "failed", "connectGatt error")
                close()
                return
            }
            Diag.stage("ble", device.address, "connecting", "")
            main.postDelayed({
                if (!registered) {
                    Diag.stage("ble", device.address, "timeout", "no link after 20 s")
                    close()
                }
            }, 20000)
        }

        private fun finish(psm: Int) {
            if (!alive.get()) return
            registered = true
            fails.remove(device.address)
            Diag.i("ble client link up ${device.address} psm=$psm")
            if (!engine.addLink(this)) {
                Diag.stage("ble", device.address, "rejected", "engine did not accept the link")
                close()
                return
            }
            Diag.stage("ble", device.address, "linked", "psm=$psm")
            if (psm > 0 && Build.VERSION.SDK_INT >= 29) l2cap.connect(device, psm, note)
        }

        private fun psmRead(v: ByteArray?, status: Int) {
            val psm = if (status == BluetoothGatt.GATT_SUCCESS && v != null && v.size >= 2) {
                ((v[0].toInt() and 0xFF) shl 8) or (v[1].toInt() and 0xFF)
            } else {
                0
            }
            finish(psm)
        }

        private val cb = object : BluetoothGattCallback() {
            override fun onConnectionStateChange(g: BluetoothGatt?, status: Int, newState: Int) {
                Diag.i("ble client state ${device.address} status=$status new=$newState")
                if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                    Diag.stage("ble", device.address, "connected", "GATT up, discovering services")
                    if (g == null || !alive.get()) return close()
                    try {
                        g.readPhy()
                        if (!g.requestMtu(517) && !g.discoverServices()) close()
                    } catch (_: SecurityException) {
                        close()
                    }
                } else {
                    if (!registered) Diag.stage("ble", device.address, "failed", "GATT status=$status new=$newState")
                    else Diag.stage("ble", device.address, "closed", "status=$status")
                    close()
                }
            }

            override fun onPhyRead(g: BluetoothGatt?, txPhy: Int, rxPhy: Int, status: Int) {
                note = BleCoded.phyNote(rxPhy)
                Diag.i("ble client $note ${device.address}")
            }

            override fun onMtuChanged(g: BluetoothGatt?, m: Int, status: Int) {
                Diag.i("ble client mtu $m status=$status")
                if (status == BluetoothGatt.GATT_SUCCESS) mtu = m
                try {
                    if (!alive.get() || g?.discoverServices() != true) close()
                } catch (_: SecurityException) {
                    close()
                }
            }

            override fun onServicesDiscovered(g: BluetoothGatt?, status: Int) {
                if (g == null || !alive.get()) return close()
                val svc = if (status == BluetoothGatt.GATT_SUCCESS) g.getService(SERVICE) else null
                if (svc == null) {
                    val found = if (status == BluetoothGatt.GATT_SUCCESS) g.services.joinToString(",") { it.uuid.toString().take(8) } else "-"
                    Diag.i("ble no service ${device.address} status=$status services=[$found] phy=$note")
                    close()
                    return
                }
                rxChar = svc.getCharacteristic(RX)
                val tx = svc.getCharacteristic(TX)
                psmChar = svc.getCharacteristic(PSM)
                val d = tx?.getDescriptor(CCCD)
                if (rxChar == null || tx == null || d == null) {
                    close()
                    return
                }
                try {
                    if (!g.setCharacteristicNotification(tx, true) || !writeDescriptor(g, d)) close()
                } catch (_: SecurityException) {
                    close()
                }
            }

            override fun onDescriptorWrite(g: BluetoothGatt?, d: BluetoothGattDescriptor?, status: Int) {
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    close()
                    return
                }
                val pc = psmChar
                if (pc != null && Build.VERSION.SDK_INT >= 29) {
                    if (g == null || !alive.get()) return close()
                    try {
                        if (!g.readCharacteristic(pc)) finish(0)
                    } catch (_: SecurityException) {
                        close()
                    }
                } else {
                    finish(0)
                }
            }

            override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray, status: Int) {
                psmRead(value, status)
            }

            @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
            override fun onCharacteristicRead(g: BluetoothGatt?, c: BluetoothGattCharacteristic?, status: Int) {
                if (Build.VERSION.SDK_INT < 33) psmRead(c!!.value, status)
            }

            override fun onCharacteristicWrite(g: BluetoothGatt?, c: BluetoothGattCharacteristic?, status: Int) {
                writeDone.signal(status == BluetoothGatt.GATT_SUCCESS)
            }

            override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
                feed(value)
            }

            @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
            override fun onCharacteristicChanged(g: BluetoothGatt?, c: BluetoothGattCharacteristic?) {
                if (Build.VERSION.SDK_INT < 33) feed(c!!.value)
            }
        }

        init {
            mine.add(this)
        }

        private fun feed(value: ByteArray?) {
            if (value == null || !registered) return
            val v = value.clone()
            engine.rx.execute { onBytes(v, 0, v.size) }
        }

        @Suppress("DEPRECATION")
        private fun writeDescriptor(g: BluetoothGatt, d: BluetoothGattDescriptor): Boolean {
            if (ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) return false
            if (Build.VERSION.SDK_INT >= 33) {
                return g.writeDescriptor(d, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) == BluetoothStatusCodes.SUCCESS
            }
            d.setValue(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
            return g.writeDescriptor(d)
        }

        @Suppress("DEPRECATION")
        private fun writeChar(v: ByteArray): Boolean {
            if (ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) return false
            val g = gatt ?: return false
            val c = rxChar!!
            if (Build.VERSION.SDK_INT >= 33) {
                return g.writeCharacteristic(c, v, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == BluetoothStatusCodes.SUCCESS
            }
            c.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            c.setValue(v)
            return g.writeCharacteristic(c)
        }

        override fun writeFrame(frame: ByteArray) {
            val chunk = max(20, min(mtu - 3, 512))
            for (o in 0 until frame.size step chunk) {
                val slice = frame.copyOfRange(o, o + min(chunk, frame.size - o))
                writeDone.reset()
                if (!writeChar(slice)) throw IOException("write failed")
                if (!writeDone.await(8000)) throw IOException("write timeout")
            }
        }

        override fun closeImpl() {
            mine.remove(this)
            if (!registered) fails.merge(device.address, 1, Int::plus)
            val peer = node ?: helloTag
            if (peer != null) addrNode[device.address] = peer
            synchronized(active) { active.remove(device.address) }
            val g = gatt
            if (g != null) {
                try {
                    g.disconnect()
                } catch (_: SecurityException) {
                    Diag.w("BLE permission revoked during cleanup")
                } catch (e: RuntimeException) {
                    Diag.w("BLE cleanup failed: " + e.javaClass.simpleName)
                }
                try {
                    g.close()
                } catch (_: SecurityException) {
                    Diag.w("BLE permission revoked during cleanup")
                } catch (e: RuntimeException) {
                    Diag.w("BLE cleanup failed: " + e.javaClass.simpleName)
                }
            }
        }
    }
}
