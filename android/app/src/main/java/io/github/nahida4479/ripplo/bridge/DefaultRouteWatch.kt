package io.github.nahida4479.ripplo.bridge

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper

/** Only a generation and transport class cross the platform channel. */
internal class RouteChanges {
    private var last: Triple<Long?, String, Boolean>? = null
    var generation = 0L
        private set

    fun update(handle: Long?, transport: String, validated: Boolean): Boolean {
        val value = Triple(handle, transport, validated)
        if (value == last) return false
        last = value
        generation++
        return true
    }
}

/** Observe Android's default without binding the process or requesting a second network. */
internal class DefaultRouteWatch(context: Context, private val publish: (Long, String, Boolean) -> Unit) {
    private val cm = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val changes = RouteChanges()
    private var registered = false
    private val refresh = Runnable { if (registered) read(false) }
    private val callback = object : ConnectivityManager.NetworkCallback() {
        private fun update() {
            // Read the current default after the callbacks settle. A delayed onLost
            // for the previous network must not tear down the new one.
            main.removeCallbacks(refresh)
            main.postDelayed(refresh, 180)
        }

        override fun onAvailable(network: Network) = update()
        override fun onLost(network: Network) = update()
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
            val valid = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
            if (changes.update(network?.networkHandle, kind, valid) || force) {
                publish(changes.generation, kind, valid)
            }
        } catch (_: RuntimeException) {
            if (changes.update(null, "unknown", false) || force) publish(changes.generation, "unknown", false)
        }
    }

    fun stop() {
        if (!registered) return
        registered = false
        main.removeCallbacks(refresh)
        try {
            cm?.unregisterNetworkCallback(callback)
        } catch (_: RuntimeException) { }
    }
}
