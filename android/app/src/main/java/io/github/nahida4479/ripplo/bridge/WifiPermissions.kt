package io.github.nahida4479.ripplo.bridge

import android.Manifest

/** Discovery and LAN sockets have separate grants for Android 17 targets. */
internal object WifiPermissions {
    // Permission names are strings in the manifest and in requestPermissions.
    // Keep the mapping usable on older runtimes and in host-side tests.
    private const val NEARBY = "android.permission.NEARBY_WIFI_DEVICES"
    const val LOCAL_NETWORK = "android.permission.ACCESS_LOCAL_NETWORK"

    fun required(api: Int): Array<String> = when {
        api >= 37 -> arrayOf(NEARBY, LOCAL_NETWORK)
        api >= 33 -> arrayOf(NEARBY)
        else -> arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
    }
}
