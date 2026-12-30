package io.github.nahida4479.ripplo.bridge

import android.content.Context
import android.net.TrafficStats
import android.os.BatteryManager
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONObject

/** A single local baseline. No receiver, periodic sampling or network request. */
internal data class UsageSample(
    val boot: Int, val elapsed: Long, val start: Long, val cpu: Long,
    val rx: Long, val tx: Long, val level: Int
) {
    fun validAfter(base: UsageSample) = boot == base.boot && elapsed >= base.elapsed &&
        (boot >= 0 || start == base.start) &&
        (rx < 0 || rx >= base.rx) && (tx < 0 || tx >= base.tx)

    fun report(base: UsageSample): JSONObject {
        require(validAfter(base))
        val data = JSONObject().put("seconds", (elapsed - base.elapsed) / 1000)
        if (base.rx >= 0 && rx >= base.rx) data.put("rx", rx - base.rx)
        if (base.tx >= 0 && tx >= base.tx) data.put("tx", tx - base.tx)
        if (start == base.start && cpu >= base.cpu) data.put("cpuMs", cpu - base.cpu)
        if (level in 0..100) {
            data.put("level", level)
            if (base.level in 0..100) data.put("initial", base.level)
        }
        return data
    }

    companion object {
        @Synchronized
        fun capture(ctx: Context, reset: Boolean): JSONObject {
            val p = ctx.getSharedPreferences("messenger_usage", Context.MODE_PRIVATE)
            val battery = ctx.getSystemService(BatteryManager::class.java)
            val uid = Process.myUid()
            val sample = UsageSample(
                runCatching { Settings.Global.getInt(ctx.contentResolver, Settings.Global.BOOT_COUNT) }.getOrDefault(-1),
                SystemClock.elapsedRealtime(), Process.getStartElapsedRealtime(), Process.getElapsedCpuTime(),
                TrafficStats.getUidRxBytes(uid), TrafficStats.getUidTxBytes(uid),
                battery?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: -1
            )
            var base = UsageSample(p.getInt("boot", -1), p.getLong("elapsed", -1),
                p.getLong("start", -1), p.getLong("cpu", -1), p.getLong("rx", -1),
                p.getLong("tx", -1), p.getInt("level", -1))
            val fresh = reset || base.elapsed < 0 || !sample.validAfter(base)
            if (fresh) {
                base = sample
                p.edit().putInt("boot", base.boot).putLong("elapsed", base.elapsed)
                    .putLong("start", base.start).putLong("cpu", base.cpu)
                    .putLong("rx", base.rx).putLong("tx", base.tx).putInt("level", base.level).apply()
            }
            return sample.report(base).put("fresh", fresh)
                .put("charging", battery?.isCharging)
                .put("saver", ctx.getSystemService(PowerManager::class.java)?.isPowerSaveMode)
        }
    }
}
