package io.github.nahida4479.ripplo.bridge

import android.Manifest
import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.*
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import org.json.JSONObject
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

// Manual foreground checks. Never return sensor data or network identifiers.
internal object DeviceCheck {
    @Suppress("DEPRECATION")
    fun usage(ctx: Context): JSONObject {
        val result = JSONObject()
        // Sample only on demand. PSS includes a proportional share of shared pages.
        runCatching { android.os.Debug.getPss() }.getOrNull()?.takeIf { it > 0 }?.let {
            result.put("pssBytes", it * 1024L)
        }
        runCatching {
            val info = android.app.ActivityManager.MemoryInfo()
            ctx.getSystemService(android.app.ActivityManager::class.java)?.let {
                it.getMemoryInfo(info)
                result.put("lowMemory", info.lowMemory)
            }
        }
        val manager = ctx.getSystemService(NetworkStatsManager::class.java) ?: return result
        val end = System.currentTimeMillis()
        for ((key, type) in listOf("wifi" to ConnectivityManager.TYPE_WIFI,
                "mobile" to ConnectivityManager.TYPE_MOBILE)) {
            for ((suffix, state) in listOf("" to NetworkStats.Bucket.STATE_ALL,
                    "Bg" to NetworkStats.Bucket.STATE_DEFAULT)) {
                try {
                    val stats = manager.queryDetailsForUidTagState(type, null, end - 86400000L, end,
                        Process.myUid(), NetworkStats.Bucket.TAG_NONE, state) ?: continue
                    try {
                        var total = 0L
                        val bucket = NetworkStats.Bucket()
                        while (stats.hasNextBucket()) {
                            check(stats.getNextBucket(bucket))
                            if (bucket.uid == Process.myUid()) total += bucket.rxBytes + bucket.txBytes
                        }
                        result.put(key + suffix, total)
                    } finally { stats.close() }
                } catch (_: Exception) { /* unavailable is distinct from zero */ }
            }
        }
        return result
    }

    @Suppress("MissingPermission")
    private fun camera(ctx: Context): Boolean {
        val manager = ctx.getSystemService(CameraManager::class.java) ?: return false
        val id = manager.cameraIdList.firstOrNull() ?: return false
        val done = CountDownLatch(1)
        val opened = AtomicBoolean()
        manager.openCamera(id, object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                camera.close()
                opened.set(true)
                done.countDown()
            }
            override fun onDisconnected(camera: CameraDevice) { camera.close(); done.countDown() }
            override fun onError(camera: CameraDevice, error: Int) { camera.close(); done.countDown() }
        }, Handler(Looper.getMainLooper()))
        return done.await(2, TimeUnit.SECONDS) && opened.get()
    }

    @Suppress("MissingPermission")
    private fun microphone(active: () -> Boolean): String {
        val format = AudioFormat.CHANNEL_IN_MONO
        val pcm = AudioFormat.ENCODING_PCM_16BIT
        val size = AudioRecord.getMinBufferSize(16000, format, pcm)
        if (size <= 0) return "failed"
        val mic = AudioRecord(MediaRecorder.AudioSource.MIC, 16000, format, pcm, maxOf(4096, size))
        val data = ShortArray(1024)
        try {
            if (!active()) return "skipped"
            mic.startRecording()
            val until = SystemClock.elapsedRealtime() + 1200
            var read = false
            while (active() && SystemClock.elapsedRealtime() < until) {
                val n = mic.read(data, 0, data.size, AudioRecord.READ_NON_BLOCKING)
                if (n < 0) return "failed"
                if (n > 0) read = true
                for (i in 0 until n) if (kotlin.math.abs(data[i].toInt()) > 64) return "signal"
                Thread.sleep(25)
            }
            return if (read) "quiet" else "failed"
        } finally {
            data.fill(0)
            runCatching { mic.stop() }
            mic.release()
        }
    }

    fun media(ctx: Context, active: () -> Boolean): JSONObject {
        val result = JSONObject()
        fun check(key: String, permission: String?, test: () -> String) {
            result.put(key, when {
                !active() -> "skipped"
                permission != null && ctx.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED -> "permission"
                else -> runCatching(test).getOrDefault("failed")
            })
        }
        check("mic", Manifest.permission.RECORD_AUDIO) { microphone(active) }
        check("camera", Manifest.permission.CAMERA) { if (camera(ctx)) "opened" else "failed" }
        check("output", null) {
            val tone = ToneGenerator(AudioManager.STREAM_MUSIC, 20)
            try {
                if (active() && tone.startTone(ToneGenerator.TONE_PROP_BEEP, 220)) {
                    Thread.sleep(260)
                    "tone"
                } else "failed"
            } finally { tone.release() }
        }
        return result
    }
}
