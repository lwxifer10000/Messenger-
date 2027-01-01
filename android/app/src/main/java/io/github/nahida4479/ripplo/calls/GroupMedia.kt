package io.github.nahida4479.ripplo.calls

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.graphics.ImageFormat
import android.hardware.camera2.*
import android.media.*
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/** One camera and bounded, independent voice tracks for a small Wi-Fi room. */
internal class GroupMedia {
    private val worker = HandlerThread("MessengerGroupMedia").apply { start() }
    private val handler = Handler(worker.looper)
    private val main = Handler(Looper.getMainLooper())
    private val tracks = mutableMapOf<Int, AudioTrack>()
    private val pending = AtomicInteger()
    private val generation = AtomicInteger()
    private val latest = AtomicReference<ByteArray?>()
    private val demand = CameraDemand()
    private var captureHeight = 0
    private var deviceLimit = 720
    @Volatile private var failed = false
    @Volatile private var requested = false
    fun retryable() = requested
    @Volatile private var failureStage = "idle"
    private var device: CameraDevice? = null
    private var reader: ImageReader? = null
    private var session: CameraCaptureSession? = null

    fun play(source: Int, bytes: ByteArray, result: MethodChannel.Result) {
        if (source !in 0..3 || bytes.isEmpty() || bytes.size > 46080 || bytes.size % 2 != 0) {
            result.error("pcm", null, null)
            return
        }
        if (pending.incrementAndGet() > 12) {
            pending.decrementAndGet()
            result.error("audioBusy", null, null)
            return
        }
        handler.post {
            try {
                val track = tracks.getOrPut(source) {
                    AudioTrack.Builder().setAudioAttributes(AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                        .setAudioFormat(AudioFormat.Builder().setSampleRate(48000)
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                        .setBufferSizeInBytes(maxOf(24000, AudioTrack.getMinBufferSize(
                            48000, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)))
                        .build().also {
                            try { it.play() } catch (e: Exception) { it.release(); throw e }
                        }
                }
                check(track.write(bytes, 0, bytes.size, AudioTrack.WRITE_NON_BLOCKING) == bytes.size)
                main.post { result.success(null) }
            } catch (_: Exception) {
                main.post { result.error("groupAudio", null, null) }
            } finally { pending.decrementAndGet() }
        }
    }

    fun silence() {
        handler.post {
            tracks.values.forEach { it.release() }
            tracks.clear()
        }
    }

    private fun releaseCamera() {
        session?.close()
        session = null
        device?.close()
        device = null
        reader?.close()
        reader = null
        latest.set(null)
    }

    fun stop() {
        requested = false
        generation.incrementAndGet()
        handler.post { releaseCamera() }
    }

    // Only local camera output is passed here. Keep the orientation byte.
    fun compact(data: ByteArray, result: MethodChannel.Result) {
        val token = generation.get()
        if (!handler.post {
            val small = runCatching {
                if (generation.get() != token || data.size !in 5..60000) return@runCatching null
                val options = android.graphics.BitmapFactory.Options().apply { inSampleSize = 4 }
                val image = android.graphics.BitmapFactory.decodeByteArray(data, 1, data.size - 1, options)
                    ?: return@runCatching null
                try {
                    val out = java.io.ByteArrayOutputStream()
                    out.write(data[0].toInt())
                    if (image.compress(android.graphics.Bitmap.CompressFormat.JPEG, 32, out) &&
                        out.size() <= 8000) out.toByteArray() else null
                } finally { image.recycle() }
            }.getOrNull()
            result.success(if (token == generation.get()) small else null)
        }) result.success(null)
    }

    fun next(result: MethodChannel.Result) {
        val recent = demand.request(android.os.SystemClock.elapsedRealtime())
        if (failed) result.error("groupCamera", null, null)
        else result.success(latest.getAndSet(null).takeIf { recent })
    }

    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun start(activity: Activity, front: Boolean, adaptive: Boolean = false, smaller: Boolean = false) {
        val token = generation.incrementAndGet()
        val manager = activity.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val rotation = (activity.display?.rotation ?: Surface.ROTATION_0) * 90
        demand.request(android.os.SystemClock.elapsedRealtime())
        requested = true
        failed = false
        failureStage = "opening"
        latest.set(null)
        handler.post {
            if (generation.get() != token) return@post
            releaseCamera()
            fun fail(stage: String) {
                if (generation.compareAndSet(token, token + 1)) {
                    failureStage = stage
                    if (adaptive) android.util.Log.w("MessengerCamera", "reserve: " + stage)
                    failed = true
                    releaseCamera()
                }
            }
            try {
                val facing = if (front) CameraCharacteristics.LENS_FACING_FRONT else CameraCharacteristics.LENS_FACING_BACK
                val id = manager.cameraIdList.first { manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == facing }
                val props = manager.getCameraCharacteristics(id)
                val size = props[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]!!
                    .getOutputSizes(ImageFormat.JPEG)
                val preferred = CameraDemand.captureSize(size.map { it.width to it.height }, adaptive, smaller)
                    ?: error("No bounded JPEG output")
                val selected = size.first { it.width == preferred.first && it.height == preferred.second }
                captureHeight = selected.height
                deviceLimit = 720
                val sensor = props[CameraCharacteristics.SENSOR_ORIENTATION]!!
                val turns = OnionVideoCodec.cameraTurns(sensor, rotation, front)
                val images = ImageReader.newInstance(selected.width, selected.height, ImageFormat.JPEG, 2)
                reader = images
                var capturedAt = 0L
                images.setOnImageAvailableListener({ source ->
                    if (generation.get() != token) return@setOnImageAvailableListener
                    try {
                        source.acquireLatestImage()?.use { image ->
                            val buf = image.planes[0].buffer
                            val n = buf.remaining()
                            if (n in 4..(if (adaptive) 2097152 else 59999)) {
                                val data = ByteArray(n + 1)
                                val currentTurns = if (adaptive) OnionVideoCodec.cameraTurns(sensor,
                                    (activity.display?.rotation ?: Surface.ROTATION_0) * 90, front) else turns
                                data[0] = currentTurns.toByte()
                                buf.get(data, 1, n)
                                capturedAt = android.os.SystemClock.elapsedRealtime()
                                latest.set(data)
                            }
                        }
                    } catch (_: Exception) { fail("image") }
                }, handler)
                manager.openCamera(id, object : CameraDevice.StateCallback() {
                    override fun onOpened(cam: CameraDevice) {
                        if (generation.get() != token) { cam.close(); return }
                        device = cam
                        failureStage = "configuring"
                        try {
                            cam.createCaptureSession(listOf(images.surface), object : CameraCaptureSession.StateCallback() {
                                override fun onConfigured(s: CameraCaptureSession) {
                                    if (generation.get() != token) { s.close(); return }
                                    session = s
                                    failureStage = "capturing"
                                    try {
                                        val request = cam.createCaptureRequest(if (adaptive) CameraDevice.TEMPLATE_STILL_CAPTURE else CameraDevice.TEMPLATE_PREVIEW).apply {
                                            addTarget(images.surface)
                                            if (adaptive) OnionVideoCodec.rawCameraRequest(props, this)
                                            set(CaptureRequest.JPEG_QUALITY, CameraDemand.sourceQuality(adaptive).toByte())
                                        }.build()
                                        val power = activity.applicationContext.getSystemService(
                                            Context.POWER_SERVICE
                                        ) as android.os.PowerManager
                                        var nextCheck = 0L
                                        var delay = if (adaptive) 90L else 100L
                                        fun capture() {
                                            if (generation.get() != token) return
                                            try {
                                                val now = android.os.SystemClock.elapsedRealtime()
                                                // Stop producing unconsumed JPEGs. A returning viewer
                                                // requests a fresh frame, never a pre-pause snapshot.
                                                if (!demand.active(now)) {
                                                    latest.set(null)
                                                    handler.postDelayed({ capture() }, 300L)
                                                    return
                                                }
                                                val buffered = if (latest.get() == null) null else capturedAt
                                                if (demand.shouldCapture(now, buffered, adaptive)) {
                                                    s.capture(request, null, handler)
                                                }
                                                if (now >= nextCheck) {
                                                    nextCheck = now + 5000L
                                                    val saver = runCatching { power.isPowerSaveMode }.getOrDefault(false)
                                                    val thermal = runCatching { power.currentThermalStatus }.getOrDefault(0)
                                                    deviceLimit = CameraDemand.heightLimit(thermal, saver)
                                                    val conserve = saver || deviceLimit <= 240
                                                    delay = if (adaptive) (if (conserve) 180L else 90L) else (if (conserve) 330L else 80L)
                                                }
                                                handler.postDelayed({ capture() }, delay)
                                            } catch (_: Exception) { fail("capture") }
                                        }
                                        capture()
                                    } catch (_: Exception) { fail("request") }
                                }
                                override fun onConfigureFailed(s: CameraCaptureSession) { s.close(); fail("configure") }
                            }, handler)
                        } catch (_: Exception) { fail("configure") }
                    }
                    override fun onDisconnected(cam: CameraDevice) { cam.close(); fail("disconnected") }
                    override fun onError(cam: CameraDevice, error: Int) { cam.close(); fail("open" + error.coerceIn(1, 5)) }
                }, handler)
            } catch (_: Exception) { fail("open") }
        }
    }

    // Resize only local frames. Keep one latest image, no network queue.
    fun reserveImage(height: Int, result: MethodChannel.Result, maxBytes: Int = 60000) {
        require(height in setOf(144, 240, 360, 480, 720))
        require(maxBytes in 1800..60000)
        if (!requested) { result.error("cameraCancelled", null, null); return }
        val token = generation.get()
        handler.post {
            val frame = runCatching {
                if (token != generation.get()) return@runCatching null
                val recent = demand.request(android.os.SystemClock.elapsedRealtime())
                val data = latest.getAndSet(null) ?: return@runCatching null
                if (!recent) return@runCatching null
                // Network and device limits are independent. Clamp before
                // decoding so a hot device does not allocate an HD bitmap.
                val target = minOf(height, deviceLimit)
                val options = android.graphics.BitmapFactory.Options().apply {
                    inSampleSize = CameraDemand.sampleSize(captureHeight, target)
                }
                val raw = android.graphics.BitmapFactory.decodeByteArray(data, 1, data.size - 1, options)
                    ?: return@runCatching null
                val h = minOf(target, raw.height)
                val w = minOf(1280, raw.width * h / raw.height)
                val image = if (raw.width == w && raw.height == h) raw else
                    android.graphics.Bitmap.createScaledBitmap(raw, w, h, true)
                if (image !== raw) raw.recycle()
                try {
                    val out = java.io.ByteArrayOutputStream(16384)
                    var fallback: ByteArray? = null
                    var fallbackQuality = 0
                    // The byte target is soft: complex scenes can exceed it
                    // even at minimum quality. Return one valid bounded
                    // frame instead of treating compression as a HAL error.
                    // The sender paces by its actual byte length.
                    for (q in CameraDemand.jpegQualities(maxBytes, w, h)) {
                        if (CameraDemand.keepClearFrame(maxBytes, q, fallback != null)) break
                        out.reset()
                        out.write(data[0].toInt())
                        if (image.compress(android.graphics.Bitmap.CompressFormat.JPEG, q, out) &&
                            out.size() <= 60000) {
                            if (out.size() <= maxBytes) {
                                return@runCatching mapOf("bytes" to out.toByteArray(), "width" to w, "height" to h,
                                    "deviceLimited" to (target < height), "jpegQuality" to q)
                            }
                            fallback = out.toByteArray()
                            fallbackQuality = q
                        }
                    }
                    fallback?.let { mapOf("bytes" to it, "width" to w, "height" to h,
                        "deviceLimited" to (target < height), "jpegQuality" to fallbackQuality) }
                } finally { image.recycle() }
            }.getOrNull()
            main.post {
                if (!requested) result.error("cameraCancelled", null, null)
                else if (failed) result.error("camera", failureStage, null)
                else if (token != generation.get()) result.error("cameraCancelled", null, null)
                else result.success(frame)
            }
        }
    }

    fun close() { stop(); silence(); worker.quitSafely() }
}
