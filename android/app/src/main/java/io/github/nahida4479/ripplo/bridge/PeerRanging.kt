package io.github.nahida4479.ripplo.bridge

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.wifi.rtt.RangingRequest
import android.net.wifi.rtt.RangingResult
import android.net.wifi.rtt.RangingResultCallback
import android.net.wifi.rtt.WifiRttManager
import android.os.Build
import android.os.SystemClock
import io.github.nahida4479.ripplo.mesh.MeshEngine

/** A short-lived independent distance reference for a simultaneous BLE read. */
internal data class PeerDistance(val mm: Int, val measured: Long) {
    fun matches(rssiAt: Long, now: Long) =
        now - measured in 0L..2200L && kotlin.math.abs(measured - rssiAt) <= 900

    companion object {
        fun checked(mm: Int, spread: Int, successes: Int, measured: Long, start: Long, now: Long): PeerDistance? {
            if (mm !in 1500..15000 || successes < 4 || spread !in 0..minOf(750, mm / 5)) return null
            if (measured !in start..now || now - start > 2000) return null
            return PeerDistance(mm, measured)
        }
    }
}

/** At most one RTT burst at a time, for a known peer already on both links.
 * No prompts, access-point scan, GPS reads or changes to the peer's publisher.
 * A failed or unsupported burst must never affect the Bluetooth measurement.
 */
internal class PeerRanging(private val context: Context, private val engine: MeshEngine) {
    private var revision = 0L
    private var next = 0L
    private var cursor = 0
    private var cooldown = 0L

    fun stop() { revision++ }

    @SuppressLint("MissingPermission")
    fun sample(nodes: List<String>, onResult: (String, PeerDistance) -> Unit) {
        val now = SystemClock.elapsedRealtime()
        if (nodes.isEmpty() || now < next || now < cooldown) return
        next = now + 2500
        try {
            if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_RTT) ||
                context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED ||
                (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.NEARBY_WIFI_DEVICES) !=
                    PackageManager.PERMISSION_GRANTED) ||
                context.getSystemService(LocationManager::class.java)?.isLocationEnabled != true) return
            val manager = context.getSystemService(WifiRttManager::class.java) ?: return
            if (!manager.isAvailable) return
            for (offset in nodes.indices) {
                val index = (cursor + offset) % nodes.size
                val id = nodes[index]
                val peer = engine.rangingPeer(id) ?: continue
                cursor = (index + 1) % nodes.size
                val request = RangingRequest.Builder().addWifiAwarePeer(peer).build()
                val token = ++revision
                manager.startRanging(request, context.mainExecutor, object : RangingResultCallback() {
                    override fun onRangingFailure(code: Int) {
                        if (revision == token) cooldown = SystemClock.elapsedRealtime() + 15000
                    }

                    override fun onRangingResults(results: List<RangingResult>) {
                        if (revision != token || engine.rangingPeer(id) !== peer) return
                        val r = results.singleOrNull() ?: return
                        if (r.status != RangingResult.STATUS_SUCCESS || r.peerHandle != peer) return
                        val distance = PeerDistance.checked(r.distanceMm, r.distanceStdDevMm,
                            r.numSuccessfulMeasurements, r.rangingTimestampMillis, now,
                            SystemClock.elapsedRealtime()) ?: return
                        onResult(id, distance)
                    }
                })
                return
            }
        } catch (_: RuntimeException) {
            cooldown = now + 30000
        }
    }
}
