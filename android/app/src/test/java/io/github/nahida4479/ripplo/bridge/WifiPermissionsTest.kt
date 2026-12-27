package io.github.nahida4479.ripplo.bridge

import org.junit.Assert.*
import org.junit.Test

class WifiPermissionsTest {
    @Test fun legacyDiscoveryOnlyNeedsLocation() {
        for (api in 31..32) assertEquals(listOf("android.permission.ACCESS_FINE_LOCATION"),
            WifiPermissions.required(api).toList())
    }

    @Test fun nearbyGrantIsSufficientThroughAndroid16() {
        for (api in 33..36) assertEquals(listOf("android.permission.NEARBY_WIFI_DEVICES"),
            WifiPermissions.required(api).toList())
    }

    @Test fun android17RequiresLocalNetworkAlongsideNearbyDevices() {
        val grants = setOf("android.permission.NEARBY_WIFI_DEVICES", "android.permission.ACCESS_LOCAL_NETWORK")
        val required = WifiPermissions.required(37)
        assertEquals(grants, required.toSet())
        for (missing in grants) assertFalse(required.all((grants - missing)::contains))
    }
}
