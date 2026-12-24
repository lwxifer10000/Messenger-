package io.github.nahida4479.ripplo.bridge

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.PowerManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper

/** Only a generation and transport class cross the platform channel. */
internal class RouteChanges {
    private data class Snapshot(val handle: Long?, val transport: String, val usable: Boolean, val link: Int)
    private var last: Snapshot? = null
    val usable: Boolean get() = last?.usable == true
    var generation = 0L
        private set

    fun update(handle: Long?, transport: String, validated: Boolean, link: Int = 0): Boolean {
        val value = Snapshot(handle, transport, validated, link)
        if (value == last) return false
        last = value
        generation++
        return true
    }
}

/** Only a real exit (including a maintenance window) warrants a check. */
internal class IdleTransitions {
    private var idle = false
    fun update(current: Boolean): Boolean {
        val exited = idle && !current
        idle = current
        return exited
    }
}

/** Observe Android's default without binding the process or requesting a second network. */
internal class DefaultRouteWatch(
    private val context: Context,
    private val idleExit: () -> Unit,
    private val publish: (Long, String, Boolean) -> Unit) {
    private val cm = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val changes = RouteChanges()
    private var registered = false
    private val power = context.getSystemService(PowerManager::class.java)
    private var listening = false
    private val idle = IdleTransitions()
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (!listening || intent.action != PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED) return
            val current = power?.isDeviceIdleMode ?: return
            if (!idle.update(current)) return
            // A route change already triggers its own recovery. A maintenance
            // window on an unchanged, validated route otherwise goes unnoticed.
            val before = changes.generation
            read(false)
            if (before == changes.generation && changes.usable) idleExit()
        }
    }

    private fun observeIdle() {
        if (listening || power == null) return
        val filter = IntentFilter(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
        try {
            idle.update(power.isDeviceIdleMode)
            if (Build.VERSION.SDK_INT >= 33) {
                context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                context.registerReceiver(receiver, filter)
            }
            listening = true
        } catch (_: SecurityException) {
            // Keep the network callback and existing maintenance schedule.
        }
    }

    private val blockedNetworks = mutableSetOf<Network>()
    private val refresh = Runnable { if (registered) read(false) }
    private val callback = object : ConnectivityManager.NetworkCallback() {
        private fun update() {
            // Read the current default after the callbacks settle. A delayed onLost
            // for the previous network must not tear down the new one.
            // Bound coalescing even during continuous signal fluctuations.
            main.post {
                if (registered && !main.hasCallbacks(refresh)) main.postDelayed(refresh, 180)
            }
        }

        override fun onAvailable(network: Network) = update()
        override fun onLost(network: Network) {
            main.post { blockedNetworks.remove(network) }
            update()
        }
        override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) = update()
        override fun onBlockedStatusChanged(network: Network, blocked: Boolean) {
            main.post {
                if (registered && blocked) blockedNetworks.add(network)
                else blockedNetworks.remove(network)
            }
            update()
        }
        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = update()
    }

    fun start() {
        try {
            if (!registered) {
                val service = cm ?: return
                service.registerDefaultNetworkCallback(callback)
                registered = true
            }
            read(true)
            observeIdle()
        } catch (_: RuntimeException) {
            // The existing retry timer still works if callbacks are unavailable.
        }
    }

    private fun read(force: Boolean) {
        try {
            val service = cm ?: return
            val network = service.activeNetwork
            val caps = network?.let { service.getNetworkCapabilities(it) }
            val kind = when {
                network == null -> "none"
                caps == null -> "other"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                else -> "other"
            }
            val valid = network != null && network !in blockedNetworks &&
                caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
            // An IP lease or route can change while the network handle stays
            // constant. Keep only a process-local change token, never the IPs.
            val link = network?.let { service.getLinkProperties(it) }?.let {
                listOf(it.interfaceName, it.linkAddresses.toSet(), it.routes.toSet(), it.dnsServers).hashCode()
            } ?: 0
            if (changes.update(network?.networkHandle, kind, valid, link) || force) {
                publish(changes.generation, kind, valid)
            }
        } catch (_: RuntimeException) {
            if (changes.update(null, "unknown", false) || force) publish(changes.generation, "unknown", false)
        }
    }

    fun stop() {
        if (!registered) return
        registered = false
        if (listening) {
            listening = false
            try {
                context.unregisterReceiver(receiver)
            } catch (_: IllegalArgumentException) {
                // Already unregistered during engine shutdown.
            }
        }
        blockedNetworks.clear()
        main.removeCallbacks(refresh)
        try {
            cm?.unregisterNetworkCallback(callback)
        } catch (_: RuntimeException) { }
    }
}
