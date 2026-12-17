package io.github.nahida4479.ripplo

/** Require touch, never a SIM. Do not infer the form factor from a
 * window's dimensions, orientation, temporary car mode or external dock. */
internal object MobileDevice {
    private val otherTypes = listOf(
        "android.hardware.type.watch", "android.hardware.type.automotive",
        "android.hardware.type.television", "android.software.leanback",
        "android.hardware.type.pc", "android.hardware.type.embedded",
        "android.hardware.type.xr"
    )

    fun supported(has: (String) -> Boolean) =
        has("android.hardware.touchscreen") && otherTypes.none(has)
}
