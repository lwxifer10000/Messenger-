package io.github.nahida4479.ripplo.bridge

import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.content.Context
import android.net.ConnectivityManager
import android.os.Process
import org.json.JSONObject

/** Device battery observations, never attributed to the app. No polling.
 * Store min and max per half hour; exclude incomplete old boundary buckets. */
internal object UsageHistory {
    const val STEP = 1_800_000L
    const val DAY = 48
    const val WEEK = DAY * 7
    private const val PREFS = "usage_ranges"

    fun add(values: MutableMap<Long, Int>, slot: Long, level: Int): Boolean {
        if (level !in 0..100 || slot < 0) return false
        val changed = values.keys.removeAll { it <= slot - WEEK || it > slot }
        val old = values[slot]
        val next = if (old == null) level * 101 + level else
            minOf(old / 101, level) * 101 + maxOf(old % 101, level)
        if (old == next) return changed
        values[slot] = next
        return true
    }

    fun range(values: Map<Long, Int>, slot: Long, span: Int): IntArray? {
        var min = 101
        var max = -1
        var count = 0
        for ((key, pair) in values) {
            if (key <= slot - span || key > slot || pair !in 0..10200 || pair / 101 > pair % 101) continue
            min = minOf(min, pair / 101)
            max = maxOf(max, pair % 101)
            count++
        }
        return if (count == 0) null else intArrayOf(min, max, count)
    }

    private fun read(ctx: Context): MutableMap<Long, Int> {
        val values = mutableMapOf<Long, Int>()
        for ((key, value) in ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).all) {
            val slot = key.toLongOrNull() ?: continue
            if (value is Int && value in 0..10200) values[slot] = value
        }
        return values
    }

    @Synchronized
    fun observe(ctx: Context, level: Int, now: Long) {
        val values = read(ctx)
        if (!add(values, now / STEP, level)) return
        val edit = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear()
        for ((slot, pair) in values) edit.putInt(slot.toString(), pair)
        edit.apply()
    }

    @Suppress("DEPRECATION")
    fun report(ctx: Context, sample: JSONObject): JSONObject {
        val now = System.currentTimeMillis()
        val values = synchronized(this) {
            observe(ctx, sample.optInt("level", -1), now)
            read(ctx)
        }
        val manager = ctx.getSystemService(NetworkStatsManager::class.java)
        val uid = Process.myUid()
        for ((name, span) in listOf("day" to DAY, "week" to WEEK)) {
            val result = JSONObject()
            range(values, now / STEP, span)?.let { range ->
                result.put("min", range[0]).put("max", range[1]).put("samples", range[2])
            }
            sample.put(name, result)
            if (manager == null) continue
            for ((key, type) in listOf("wifi" to ConnectivityManager.TYPE_WIFI,
                    "mobile" to ConnectivityManager.TYPE_MOBILE)) {
                runCatching {
                    val stats = manager.queryDetailsForUidTagState(type, null, now - span * STEP, now,
                        uid, NetworkStats.Bucket.TAG_NONE, NetworkStats.Bucket.STATE_ALL)
                        ?: return@runCatching
                    try {
                        var total = 0L
                        val bucket = NetworkStats.Bucket()
                        while (stats.hasNextBucket()) {
                            check(stats.getNextBucket(bucket))
                            if (bucket.uid == uid) {
                                require(bucket.rxBytes >= 0 && bucket.txBytes >= 0)
                                total = Math.addExact(total, Math.addExact(bucket.rxBytes, bucket.txBytes))
                            }
                        }
                        result.put(key, total)
                    } finally {
                        stats.close()
                    }
                }
            }
        }
        return sample
    }
}
