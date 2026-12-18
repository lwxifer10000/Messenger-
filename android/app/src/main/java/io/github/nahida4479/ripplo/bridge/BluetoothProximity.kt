package io.github.nahida4479.ripplo.bridge

import android.Manifest
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.github.nahida4479.ripplo.mesh.MeshEngine

// UI-scoped RSSI readings. No scanning, advertising data, location request,
// remote service discovery, storage, or Bluetooth address on the channel.
internal class BluetoothProximity(
    private val context: Context,
    messenger: BinaryMessenger,
    private val engine: MeshEngine,
    private val visible: () -> Boolean,
) {
    private val channel = MethodChannel(messenger, "messenger/proximity")
    private val main = Handler(Looper.getMainLooper())
    private val probes = mutableMapOf<String, Probe>()
    private val ranging = PeerRanging(context, engine)
    private var sequence = 0
    private val expire = Runnable { stop() }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "stop" -> { stop(); result.success(null) }
                "sample" -> {
                    val nodes = call.argument<List<String>>("nodes").orEmpty().toSet()
                    if (!visible() || nodes.isEmpty()) {
                        stop()
                        result.success(emptyMap<String, Any>())
                    } else try {
                        val calibrate = call.argument<List<String>>("calibrate").orEmpty().filter { it in nodes }
                        result.success(sample(nodes, calibrate))
                    } catch (_: SecurityException) {
                        stop()
                        result.error("permission", null, null)
                    } catch (_: RuntimeException) {
                        stop()
                        result.error("unavailable", null, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun sample(nodes: Set<String>, calibrate: List<String>): Map<String, Map<String, Int>> {
        main.removeCallbacks(expire)
        main.postDelayed(expire, 5500)
        val now = SystemClock.elapsedRealtime()
        val peers = engine.bluetoothPeers(nodes)
        // The UI requests the selected peer first. Keep a slot for them
        // even when a group already has eight active measurement clients.
        val priority = peers.keys.firstOrNull()
        for ((id, p) in probes.toMap()) {
            if (peers[id] != p.device || p.failed || now - p.lastSuccess > 12000) {
                probes.remove(id)
                p.close()
            }
        }
        if (context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
            throw SecurityException("bluetooth permission missing")
        }
        val manager = context.getSystemService(BluetoothManager::class.java)
        if (priority != null && priority !in probes && probes.size >= 8 && manager != null &&
            manager.getConnectionState(peers.getValue(priority), BluetoothProfile.GATT) == BluetoothProfile.STATE_CONNECTED) {
            peers.keys.lastOrNull { it in probes }?.let { probes.remove(it)?.close() }
        }
        val samples = peers.mapValues { (id, device) ->
            // Android only exposes readRemoteRssi on a GATT client. Attach
            // a read-only client to the existing LE connection, independently
            // of chat writes, even when Messenger acts as the GATT server.
            if (id !in probes && probes.size < 8 && manager != null &&
                manager.getConnectionState(device, BluetoothProfile.GATT) == BluetoothProfile.STATE_CONNECTED) {
                val p = Probe(device)
                probes[id] = p
                p.open()
            }
            probes[id]?.poll(now, id in calibrate) ?: emptyMap()
        }
        val eligible = calibrate.mapNotNull { id ->
            probes[id]?.takeIf { it.ready() && peers[id] == it.device }?.let { id to it }
        }.toMap()
        ranging.sample(eligible.keys.toList()) { id, distance ->
            val probe = eligible[id]
            if (probe != null && probes[id] === probe && visible() && probe.ready()) {
                probe.reference = distance
            }
        }
        return samples
    }

    private inner class Probe(val device: BluetoothDevice) : BluetoothGattCallback() {
        private var gatt: BluetoothGatt? = null
        private var serial = 0
        private var connected = false
        private var requested: Long? = null
        private var rssi: Int? = null
        var failed = false
        var lastSuccess = SystemClock.elapsedRealtime()

        fun open() {
            if (context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) throw SecurityException("bluetooth permission missing")
            gatt = device.connectGatt(context, false, this, BluetoothDevice.TRANSPORT_LE)
            failed = gatt == null
        }

        var reference: PeerDistance? = null
        fun ready() = connected && !failed && rssi != null

        fun poll(now: Long, calibrate: Boolean = false): Map<String, Int> {
            if (context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) throw SecurityException("bluetooth permission missing")
            // One outstanding read per GATT client. Without a request ID
            // a late callback cannot be attributed to a subsequent read.
            val start = requested
            if (start != null && now - start > 3000) {
                failed = true
                close()
                return emptyMap()
            }
            if (connected && start == null && (rssi == null || now - lastSuccess >= 1000)) {
                if (gatt?.readRemoteRssi() == true) requested = SystemClock.elapsedRealtime()
            }
            val level = rssi ?: return emptyMap()
            val age = now - lastSuccess
            if (age !in 0L..4800L) return emptyMap()
            val result = mutableMapOf("rssi" to level, "age" to age.toInt(), "sample" to serial)
            val distance = reference
            reference = null
            if (calibrate && distance != null && distance.matches(lastSuccess, now)) {
                result["distanceMm"] = distance.mm
            }
            return result
        }

        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) {
            main.post {
                if (gatt !== g) return@post
                connected = status == BluetoothGatt.GATT_SUCCESS && state == BluetoothProfile.STATE_CONNECTED
                if (connected && visible()) {
                    try { poll(SystemClock.elapsedRealtime()) } catch (_: RuntimeException) { failed = true; close() }
                } else {
                    failed = true
                    close()
                }
            }
        }

        override fun onReadRemoteRssi(g: BluetoothGatt, level: Int, status: Int) {
            main.post {
                if (gatt !== g || !connected || !visible()) return@post
                val start = requested ?: return@post
                requested = null
                if (status != BluetoothGatt.GATT_SUCCESS || level !in -125..-1 ||
                    SystemClock.elapsedRealtime() - start > 3000) return@post
                serial = ++sequence
                rssi = level
                // Treat the request time as the oldest possible measurement.
                lastSuccess = start
            }
        }

        fun close() {
            val old = gatt
            gatt = null
            connected = false
            requested = null
            reference = null
            rssi = null
            // Release our registration only. The mesh owns the connection.
            try {
                old?.close()
            } catch (_: SecurityException) {
                failed = true
            } catch (_: RuntimeException) {
                failed = true
            }
        }
    }

    fun stop() {
        ranging.stop()
        main.removeCallbacks(expire)
        probes.values.forEach { it.close() }
        probes.clear()
    }

    fun detach() {
        stop()
        channel.setMethodCallHandler(null)
    }
}
