package io.github.nahida4479.ripplo.mesh

// Group frames have their own bounded Bluetooth picture profile. Individual
// video (tag 4) still needs Wi-Fi. Radio must never receive either stream.
internal fun allowsCallFrame(medium: String, tag: Int, size: Int): Boolean = when (medium) {
    "lan", "wifi-direct", "wifi-aware" -> tag == 4 || tag == 7
    "ble", "l2cap" -> tag == 7 && size in 1..8192
    else -> false
}

/** All paths in one selection lead to the same neighbor. Radio has its own node. */
internal interface LocalPath {
    val medium: String
    val kbps: Long
    val lastRx: Long
}

/** Accessed under MeshEngine's link lock. All timestamps use System.nanoTime(). */
internal class LinkSelection {
    private var preferred: String? = null
    private var candidate: LocalPath? = null
    private var candidateSince = 0L
    private var candidateRx = 0L
    var announced: String? = null

    private fun stale(path: LocalPath, now: Long): Boolean {
        // BLE pings are spaced 15s apart, LAN and L2CAP at most 10s.
        val timeout = when (path.medium) {
            "lora" -> return false
            "ble" -> 22_000_000_000L
            else -> 12_000_000_000L
        }
        return now - path.lastRx > timeout
    }

    fun <T : LocalPath> order(paths: MutableList<T>, now: Long) {
        if (paths.isEmpty()) return
        if (paths.size > 1) {
            paths.sortWith(compareBy<T> { stale(it, now) }.thenByDescending { it.kbps })
        }
        val best = paths.first()
        val current = paths.firstOrNull { it.medium == preferred }
        // A missing or silent link yields immediately. Do not bounce between
        // working paths on small bandwidth changes or a single late response.
        if (current != null && current !== best && !stale(current, now)) {
            if (stale(best, now) || best.kbps <= current.kbps + current.kbps / 4) {
                candidate = null
            } else {
                if (candidate !== best) {
                    candidate = best
                    candidateSince = now
                    candidateRx = best.lastRx
                }
                if (now - candidateSince >= 5_000_000_000L && best.lastRx > candidateRx) {
                    preferred = best.medium
                    candidate = null
                    return
                }
            }
            paths.remove(current)
            paths.add(0, current)
            return
        }
        candidate = null
        preferred = best.medium
    }
}
