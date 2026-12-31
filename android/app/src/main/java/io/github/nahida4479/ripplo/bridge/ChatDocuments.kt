package io.github.nahida4479.ripplo.bridge

import android.app.Activity
import android.net.Uri
import android.os.Build
import android.webkit.MimeTypeMap
import java.io.File
import java.io.OutputStream
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.github.nahida4479.ripplo.mesh.DirectFile
import io.github.nahida4479.ripplo.mesh.FilePipe
import io.github.nahida4479.ripplo.mesh.MeshEngine
import android.content.Intent
import android.provider.OpenableColumns
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.IOException
import java.util.concurrent.Executors

internal object DocumentIO {
    const val LIMIT = 20 * 1024 * 1024
    class TooLarge : IOException()

    fun galleryStream(size: Long): Boolean {
        if (size > DirectFile.OTHER_MAX) throw TooLarge()
        return size > LIMIT
    }

    // Only inline gallery items get a thumbnail cache file. Even a provider
    // reporting a stale or unknown size cannot copy gigabytes into the cache.
    fun cacheInline(input: InputStream, output: OutputStream, declared: Long): Long {
        val buffer = ByteArray(64 * 1024)
        var size = 0L
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            if (n == 0) throw IOException()
            size += n
            if (size > LIMIT) throw IOException("Unreliable media size")
            output.write(buffer, 0, n)
        }
        if (size == 0L || declared > 0 && size != declared) throw IOException()
        return size
    }

    fun read(input: InputStream, declared: Long?): ByteArray {
        if (declared != null && declared > LIMIT) throw TooLarge()
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(32768)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (count == 0) throw IOException()
            if (out.size() + count > LIMIT) throw TooLarge()
            out.write(buffer, 0, count)
        }
        if (declared != null && declared > 0 && out.size().toLong() < declared) throw IOException()
        return out.toByteArray()
    }
}

// Read only one selected content URI at a time. No public staging file, permanent
// URI grants, automatic viewers or installation intents.
internal class ChatDocuments : FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener,
    PluginRegistry.RequestPermissionsResultListener {
    private val thumbnails = Executors.newSingleThreadExecutor()
    private var galleryAccess: MethodChannel.Result? = null
    private var capture: ComposerMedia.Capture? = null
    private val worker = Executors.newSingleThreadExecutor()
    // A user-paused encryption must not stall downloads, saves or the picker.
    private val sealing = Executors.newSingleThreadExecutor()
    private val leases = Executors.newSingleThreadExecutor()
    private var host: ActivityPluginBinding? = null
    private var channel: MethodChannel? = null
    private class Request(val result: MethodChannel.Result, val bytes: ByteArray?, val call: MethodCall)
    private data class Source(val uri: Uri, val size: Long, val token: String, val temporary: File? = null) {
        val gate = XftpGate()
        var unit = XftpFile.PART
        var parts: XftpFile.Parts? = null
        @Volatile var fingerprints: ByteArray? = null
        fun discard() {
            gate.cancel()
            parts?.close()
            temporary?.delete()
        }
    }
    @Volatile private var picked: Source? = null
    // Main-thread ownership. Keep private files on disk, never batch their bytes.
    private val inlineDocuments = mutableMapOf<String, Source>()
    private val queued = mutableListOf<Source>()
    private fun clearSelection() {
        picked?.discard()
        picked = null
        queued.forEach { it.temporary?.delete() }
        queued.clear()
    }
    @Volatile private var active: DirectFile? = null
    private var savedVideo: Pair<String, Uri>? = null
    private lateinit var application: Context
    private var movie: MovieDialog? = null
    private var activePipe: FilePipe? = null
    private val main = Handler(Looper.getMainLooper())

    // Decode the actual stream, never trust an extension or a peer-supplied
    // path. Pass just a bounded private file across the Flutter bridge.
    private fun storePhoto(ctx: Context, uri: Uri, source: File?, size: Long, token: String, file: DirectFile, video: Boolean) {
        val folder = File(ctx.cacheDir, "chat-photos").apply { mkdirs() }
        val copy = File.createTempFile("view-", ".img", folder)
        try {
            val result = if (video) {
                require(size in 1L..20971520L)
                val clean = PrivateMedia.filter(ctx, source?.let { Uri.fromFile(it) } ?: uri, true, size)
                try {
                    require(clean.length() in 1L..20971520L)
                    clean.copyTo(copy, overwrite = true)
                } finally { clean.delete() }
                "video/mp4"
            } else ChatPhoto.prepare(ctx, uri, source, size, copy)
            commit(file, "photoReady", mapOf("file" to token, "path" to copy.absolutePath, "mime" to result))
        } finally {
            copy.delete()
        }
    }

    private fun commit(file: DirectFile, method: String, args: Any) {
            val committed = java.util.concurrent.CompletableFuture<Boolean>()
            main.post {
                val bridge = channel
                if (active !== file || bridge == null) {
                    committed.complete(false)
                } else bridge.invokeMethod(method, args, object : MethodChannel.Result {
                    override fun success(value: Any?) { committed.complete(value == true) }
                    override fun error(code: String, message: String?, details: Any?) { committed.complete(false) }
                    override fun notImplemented() { committed.complete(false) }
                })
            }
            check(committed.get(30, java.util.concurrent.TimeUnit.SECONDS))
    }

    private fun transfer(ctx: Context, uri: Uri, call: MethodCall, result: MethodChannel.Result, sending: Boolean) {
        val engine = MeshEngine.get(ctx)
        val node = call.argument<String>("node") ?: ""
        val key = call.argument<ByteArray>("key")
        val size = call.argument<Number>("size")?.toLong() ?: 0L
        val stream = call.argument<String>("file")
        val allowed = if (stream == null) node.isNotEmpty() && size > DocumentIO.LIMIT
            else node.isEmpty() && size in 1..DirectFile.OTHER_MAX
        if (key == null || key.size != 32 || !allowed || active != null) {
            return result.error("invalid", null, null)
        }
        lateinit var file: DirectFile
        var pipe: FilePipe? = null
        file = DirectFile(node, size, key, { frame ->
            if (stream != null) pipe?.write(frame) == true else engine.sendFile(node, size, frame)
        }, { done ->
            main.post { if (active === file) channel?.invokeMethod("progress", done) }
        }, repair = call.argument<Boolean>("repair") == true, recovery = { waiting ->
            main.post { if (active === file) channel?.invokeMethod("recovering", waiting) }
        })
        if (stream != null) {
            pipe = FilePipe(stream, file)
            if (!pipe.register()) return result.error("busy", null, null)
        } else if (!engine.startFile(file)) return result.error("busy", null, null)
        active = file
        activePipe = pipe
        if (stream != null) channel?.invokeMethod("streamReady", stream)
        worker.execute {
            var ok = false
            val photo = stream != null && call.argument<Boolean>("photo") == true
            val albumVideo = call.argument<Boolean>("albumVideo") == true
            var temp: File? = null
            try {
                if (sending) {
                    requireNotNull(ctx.contentResolver.openInputStream(uri)).use(file::send)
                    // The peer has already committed the transfer. Never turn
                    // a failed local preview into a retry of the original.
                    if (photo) runCatching { storePhoto(ctx, uri, null, size, stream, file, albumVideo) }
                } else if (photo) {
                    val raw = ChatPhoto.temporary(ctx, size)
                    temp = raw
                    file.receive(raw.outputStream()) {
                        storePhoto(ctx, uri, raw, size, stream, file, albumVideo)
                    }
                } else if (call.method == "receivePrivate") {
                    require(size in 1..104857600L)
                    val dest = XftpFile.attachment(ctx.noBackupFilesDir, requireNotNull(call.argument<String>("localId")))
                    dest.parentFile!!.mkdirs()
                    check(android.os.StatFs(dest.parentFile!!.path).availableBytes > XftpFile.wireSize(size) + 32L * 1024 * 1024)
                    check(dest.createNewFile())
                    temp = dest
                    val secret = ByteArray(32).also { java.security.SecureRandom().nextBytes(it) }
                    file.receive(XftpFile.sink(dest.outputStream(), size, secret)) {
                        check(dest.length() == XftpFile.wireSize(size))
                        commit(file, "privateReady", secret)
                        temp = null
                    }
                } else file.receive(requireNotNull(ctx.contentResolver.openOutputStream(uri, "wt")))
                ok = true
            } catch (_: Exception) {
                if (pipe == null) file.abort() else file.cancel()
                if (!sending && !photo && uri != Uri.EMPTY) runCatching { android.provider.DocumentsContract.deleteDocument(ctx.contentResolver, uri) }
            } finally {
                temp?.delete()
                if (pipe == null) engine.endFile(file) else pipe.release()
                main.post {
                    if (active === file) { active = null; activePipe = null }
                    if (ok && !sending && !photo && uri != Uri.EMPTY && channel != null) {
                        val id = call.argument<String>("offerId")
                        savedVideo = if (id != null && videoType(call.argument("name")) != null) id to uri else null
                    }
                    result.success(ok)
                }
            }
        }
    }
    private var pending: Request? = null
    private var cancelledPicker = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        application = binding.applicationContext
        leases.execute { runCatching { XftpSources.expire(application) } }
        val cache = application.cacheDir
        worker.execute {
            runCatching { XftpFile.cleanStaging(application.filesDir) }
            // Only disposable gallery/render files, never resumable encrypted parts.
            val cutoff = System.currentTimeMillis() - 24 * 3600000L
            for ((folder, prefixes) in listOf(
                "att" to listOf("filtered-", "gallery-"),
                "chat-photos" to listOf("in-", "view-")
            )) {
                runCatching {
                    File(cache, folder).listFiles()?.forEach { file ->
                        if (file.isFile && prefixes.any { file.name.startsWith(it) } &&
                            file.lastModified() in 1L until cutoff) file.delete()
                    }
                }
            }
        }
        channel = MethodChannel(binding.binaryMessenger, "messenger/documents").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        inlineDocuments.clear()
        savedVideo = null
        movie?.dismiss()
        pending = null
        clearSelection()
        activePipe?.release(cancel = true)
        active?.cancel()
        thumbnails.shutdownNow()
        sealing.shutdownNow()
        leases.shutdown()
        worker.shutdownNow()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        host = binding
        binding.addActivityResultListener(this)
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        movie?.dismiss()
        movie = null
        host?.removeActivityResultListener(this)
        host?.removeRequestPermissionsResultListener(this)
        host = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges()
        galleryAccess?.success(null)
        galleryAccess = null
        capture?.file?.delete()
        capture = null
        pending?.result?.success(null)
        pending = null
    }

    private fun videoType(name: String?): String? =
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(
            name.orEmpty().substringAfterLast('.', "").lowercase()
        )?.takeIf { it.startsWith("video/") }

    private fun play(activity: Activity, call: MethodCall): Boolean {
        val token = call.argument<String>("token")
        val id = call.argument<String>("offerId")
        val uri = if (token != null) picked?.takeIf { it.token == token }?.uri
            else savedVideo?.takeIf { it.first == id }?.second
        if (uri == null || movie != null || activity.isFinishing) return false
        val dialog = MovieDialog(activity, call.argument<String>("name").orEmpty(),
            call.argument<String>("close") ?: "Close")
        val view = android.widget.VideoView(activity)
        val controls = android.widget.MediaController(activity)
        dialog.body.addView(view, android.widget.FrameLayout.LayoutParams(
            -1, -1, android.view.Gravity.CENTER))
        dialog.setOnDismissListener {
            controls.hide()
            view.stopPlayback()
            if (movie === dialog) movie = null
        }
        view.setMediaController(controls)
        view.setVideoURI(uri)
        dialog.show()
        movie = dialog
        view.start()
        return true
    }

    private fun startCamera(activity: Activity, request: Request) {
        try {
            val item = ComposerMedia.capture(activity, request.call.argument<Boolean>("videos") == true)
            capture = item
            activity.startActivityForResult(item.intent, REQUEST)
        } catch (_: Exception) {
            capture?.file?.delete()
            capture = null
            pending = null
            request.result.error("camera", null, null)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, results: IntArray): Boolean {
        if (requestCode == MEDIA_ACCESS) {
            val result = galleryAccess ?: return false
            galleryAccess = null
            result.success(results.any { it == android.content.pm.PackageManager.PERMISSION_GRANTED })
            return true
        }
        if (requestCode != CAMERA_ACCESS) return false
        val request = pending?.takeIf { it.call.argument<Boolean>("camera") == true } ?: return false
        val activity = host?.activity
        if (activity != null && ComposerMedia.allowed(activity, android.Manifest.permission.CAMERA)) {
            startCamera(activity, request)
        } else {
            pending = null
            request.result.error("camera", null, null)
        }
        return true
    }

    @Suppress("DEPRECATION")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "appStorage") {
            val ctx = application
            worker.execute {
                val sizes = runCatching {
                    val manager = ctx.getSystemService(android.app.usage.StorageStatsManager::class.java)
                    val stats = requireNotNull(manager).queryStatsForUid(
                        android.os.storage.StorageManager.UUID_DEFAULT, android.os.Process.myUid()
                    )
                    listOf(stats.dataBytes, stats.cacheBytes, ctx.filesDir.usableSpace)
                }.getOrNull()
                main.post { result.success(sizes) }
            }
            return
        }
        if (call.method == "appTraffic") {
            val uid = android.os.Process.myUid()
            val rx = android.net.TrafficStats.getUidRxBytes(uid)
            val tx = android.net.TrafficStats.getUidTxBytes(uid)
            result.success(if (rx >= 0 && tx >= 0) listOf(rx, tx) else null)
            return
        }
        if (call.method == "privateVideo"  || call.method == "privateImage") {
            val ctx = host?.activity?.applicationContext ?: return result.error("unavailable", null, null)
            val bytes = call.arguments as? ByteArray ?: return result.error("invalid", null, null)
            worker.execute {
                try {
                    val clean = PrivateMedia.inline(ctx, bytes, call.method == "privateVideo")
                    main.post { result.success(clean) }
                } catch (_: Exception) { main.post { result.error("privateMediaError", null, null) } }
            }
            return
        }
        if (call.method == "releaseDocument") {
            inlineDocuments.remove(call.argument<String>("token"))
            return result.success(null)
        }
        if (call.method == "readDocument") {
            val src = inlineDocuments[call.argument<String>("token")] ?: return result.error("stale", null, null)
            worker.execute {
                try {
                    val bytes = requireNotNull(application.contentResolver.openInputStream(src.uri)).use {
                        DocumentIO.read(it, src.size)
                    }
                    if (src.size > 0) require(bytes.size.toLong() == src.size)
                    result.success(bytes)
                } catch (_: DocumentIO.TooLarge) {
                    result.error("too_big", null, null)
                } catch (_: Exception) {
                    result.error("failed", null, null)
                }
            }
            return
        }
        if (call.method == "discardPick") {
            val token = call.argument<String>("token")
            if (picked?.token == token) {
                picked?.discard()
                picked = queued.removeFirstOrNull()
            } else queued.firstOrNull { it.token == token }?.let {
                queued.remove(it)
                it.temporary?.delete()
            }
            return result.success(null)
        }
        if (call.method == "stop") {
            activePipe?.release(cancel = true)
            active?.cancel()
            if (pending?.call?.method == "saveStream") {
                // Keep the request reserved until Android returns its original URI.
                cancelledPicker = true
            }
            clearSelection()
            return result.success(null)
        }
        if (call.method == "deletePrivate") {
            val id = call.argument<String>("localId")
            worker.execute {
                runCatching { XftpFile.attachment(application.noBackupFilesDir, requireNotNull(id)).delete() }
                result.success(null)
            }
            return
        }
        if (call.method == "receivePrivate" || call.method == "receivePhoto") {
            if (pending != null) return result.error("busy", null, null)
            if (call.method == "receivePhoto" && (call.argument<Boolean>("photo") != true || call.argument<String>("file") == null))
                return result.error("invalid", null, null)
            return transfer(application, Uri.EMPTY, call, result, false)
        }
        if (call.method == "xftpPause" || call.method == "xftpForget" ||
            call.method == "xftpReopen" || call.method == "xftpRetain") {
            val id = call.argument<String>("id") ?: return result.error("invalid", null, null)
            val src = picked
            if (call.method == "xftpPause" || call.method == "xftpRetain") {
                if (src == null || src.token != call.argument<String>("token") ||
                    src.size !in (XftpFile.MAX + 1)..XftpFile.MAX_TOTAL || src.temporary != null)
                    return result.success(false)
                if (call.method == "xftpPause") src.gate.pause(call.argument<Boolean>("pause") == true)
            }
            val ctx = application
            leases.execute {
                try {
                    when (call.method) {
                        "xftpPause" -> {
                            XftpSources.pause(ctx, id, call.argument<Boolean>("pause") == true)
                            result.success(true)
                        }
                        "xftpForget" -> {
                            XftpSources.forget(ctx, id)
                            result.success(true)
                        }
                        "xftpRetain" -> result.success(src != null && src === picked &&
                            XftpSources.retain(ctx, id, src.uri))
                        else -> {
                            val size = call.argument<Number>("size")?.toLong() ?: 0L
                            val (status, uri) = XftpSources.reopen(ctx, id,
                                call.argument<Boolean>("explicit") == true)
                            main.post {
                                if (status == XftpSources.Status.PAUSED) {
                                    result.success(mapOf("paused" to true))
                                } else if (uri == null || size !in (XftpFile.MAX + 1)..XftpFile.MAX_TOTAL) {
                                    result.success(null)
                                } else if (channel == null || host == null || pending != null ||
                                    picked != null || queued.isNotEmpty() || active != null) {
                                    result.error("busy", null, null)
                                } else {
                                    val restored = Source(uri, size, java.util.UUID.randomUUID().toString())
                                    picked = restored
                                    result.success(restored.token)
                                }
                            }
                        }
                    }
                } catch (_: Exception) {
                    result.error("unavailable", null, null)
                }
            }
            return
        }
        if (call.method == "xftpPlan") {
            val src = picked
            if (src == null || src.token != call.argument<String>("token") ||
                src.size != call.argument<Number>("size")?.toLong() ||
                src.size <= XftpFile.MAX || src.size > XftpFile.MAX_TOTAL || src.parts != null)
                return result.error("stale", null, null)
            val unit = call.argument<Number>("unit")?.toLong() ?: XftpFile.PART
            if (unit != XftpFile.PART && unit != XftpFile.SLICE) return result.error("invalid", null, null)
            src.unit = unit
            sealing.execute {
                try {
                    val bytes = requireNotNull(application.contentResolver.openInputStream(src.uri)).use { input ->
                        XftpFile.fingerprints(input, src.size, unit) {
                            src.gate.checkpoint()
                            picked === src
                        }
                    }
                    check(picked === src)
                    src.fingerprints = bytes
                    result.success(bytes)
                } catch (_: Exception) {
                    result.error("failed", null, null)
                }
            }
            return
        }
        if (call.method == "xftpCapacity") {
            val size = call.argument<Number>("size")?.toLong() ?: 0L
            worker.execute {
                val space = runCatching { android.os.StatFs(application.filesDir.path).availableBytes }
                    .getOrElse { return@execute result.error("failed", null, null) }
                val fits = if (call.argument<Boolean>("multipart") == true)
                    XftpFile.hasPartsSpace(space, size, call.argument<Number>("offset")?.toLong() ?: 0L,
                        call.argument<Number>("unit")?.toLong() ?: XftpFile.PART)
                    else XftpFile.hasSpace(space, size)
                if (fits) result.success(true)
                else result.error("no_space", null, null)
            }
            return
        }
        if (call.method == "xftpDigest") {
            val ctx = application
            thumbnails.execute {
                result.success(runCatching {
                    val size = requireNotNull(call.argument<Number>("size")).toLong()
                    val file = call.argument<String>("localId")?.let {
                        XftpFile.attachment(ctx.noBackupFilesDir, it)
                    } ?: XftpFile.privateFile(ctx.filesDir, requireNotNull(call.argument<String>("path")))
                    check(file.length() == XftpFile.wireSize(size))
                    val key = requireNotNull(call.argument<ByteArray>("key"))
                    file.inputStream().use { XftpFile.digest(it, key, size) }
                }.getOrNull())
            }
            return
        }
        if (call.method == "xftpSeal" || call.method == "xftpCheck") {
            val ctx = application
            val sending = call.method == "xftpSeal"
            val src = if (sending) picked else null
            val size = call.argument<Number>("size")?.toLong() ?: 0L
            if (size !in 1..XftpFile.MAX) return result.error("too_big", null, null)
            val offset = call.argument<Number>("offset")?.toLong() ?: 0L
            if (sending) {
                if (src == null || src.token != call.argument<String>("token"))
                    return result.error("stale", null, null)
                if (src.size > XftpFile.MAX) {
                    if (src.size > XftpFile.MAX_TOTAL || offset !in 0L until src.size ||
                        offset % src.unit != 0L || size != minOf(src.unit, src.size - offset) ||
                        src.fingerprints == null) return result.error("stale", null, null)
                    if (src.parts == null) src.parts = XftpFile.Parts(src.size, offset, src.fingerprints, src.unit)
                    // Retain the pick until Dart discards it, even on failure.
                } else {
                    if (src.size != size || offset != 0L) return result.error("stale", null, null)
                    picked = queued.removeFirstOrNull()
                }
            }
            val executor = if (src?.parts != null) sealing else worker
            executor.execute {
                try {
                    val file = XftpFile.privateFile(ctx.filesDir, requireNotNull(call.argument<String>("path")))
                    if (src != null) {
                        if (!XftpFile.hasSpace(android.os.StatFs(ctx.filesDir.path).availableBytes, size)) {
                            result.error("no_space", null, null)
                            return@execute
                        }
                        val key = XftpFile.stage(file) { output ->
                            fun open() = src.gate.wrap(requireNotNull(ctx.contentResolver.openInputStream(src.uri)))
                            src.parts?.sealNext(offset, size, output, ::open)
                                ?: open().use { input -> XftpFile.seal(input, output, size) }
                        }
                        if (file.length() != XftpFile.wireSize(size)) {
                            file.delete()
                            error("invalid encrypted length")
                        }
                        result.success(key)
                    } else {
                        val key = requireNotNull(call.argument<ByteArray>("key"))
                        result.success(XftpFile.verifiedCopy(file, key, size))
                    }
                } catch (_: Exception) {
                    result.error("failed", null, null)
                } finally {
                    if (src?.parts == null) src?.temporary?.delete()
                }
            }
            return
        }
        val activity = host?.activity ?: return result.error("unavailable", null, null)
        if (call.method == "recentMedia" || call.method == "recentThumbnail") {
            val ctx = activity.applicationContext
            thumbnails.execute {
                val value = runCatching {
                    if (call.method == "recentMedia") ComposerMedia.recent(ctx)
                    else ComposerMedia.thumbnail(ctx, ComposerMedia.item(
                        call.argument<Number>("id")?.toLong() ?: 0L,
                        call.argument<Boolean>("video") == true))
                }.getOrNull()
                main.post { result.success(value) }
            }
            return
        }
        if (call.method == "requestMedia") {
            if (galleryAccess != null || pending != null) return result.error("busy", null, null)
            galleryAccess = result
            try {
                activity.requestPermissions(ComposerMedia.permissions(Build.VERSION.SDK_INT), MEDIA_ACCESS)
            } catch (_: RuntimeException) {
                galleryAccess = null
                result.success(false)
            }
            return
        }
        if (call.method == "previewGallery") {
            val id = call.argument<String>("offerId")
            val uri = savedVideo?.takeIf { it.first == id }?.second ?: return result.success(null)
            val context = activity.applicationContext
            worker.execute {
                val preview = runCatching { PreviewFrame.extract(context, uri) }.getOrNull()
                main.post { result.success(if (savedVideo?.first == id) preview else null) }
            }
            return
        }
        if (call.method == "playGallery") {
            return result.success(runCatching { play(activity, call) }.getOrDefault(false))
        }
        if (pending != null) return result.error("busy", null, null)
        if (call.method == "sendStream") {
            val src = picked
            if (src == null || src.token != call.argument<String>("token") ||
                src.size != call.argument<Number>("size")?.toLong()) return result.error("stale", null, null)
            picked = queued.removeFirstOrNull()
            return transfer(activity.applicationContext, src.uri, call, object : MethodChannel.Result by result {
                override fun success(value: Any?) {
                    src.temporary?.delete()
                    result.success(value)
                }
                override fun error(code: String, message: String?, details: Any?) {
                    src.temporary?.delete()
                    result.error(code, message, details)
                }
            }, true)
        }
        val gallery = call.method == "pickGallery"
        val videos = gallery && call.argument<Boolean>("videos") == true
        if ((gallery || call.method == "pick") && (picked != null || active != null)) {
            return result.error("busy", null, null)
        }
        if (gallery && call.argument<Boolean>("camera") == true) {
            if (galleryAccess != null) return result.error("busy", null, null)
            val request = Request(result, null, call)
            pending = request
            if (ComposerMedia.allowed(activity, android.Manifest.permission.CAMERA)) {
                startCamera(activity, request)
            } else try {
                activity.requestPermissions(arrayOf(android.Manifest.permission.CAMERA), CAMERA_ACCESS)
            } catch (_: RuntimeException) {
                pending = null
                result.error("camera", null, null)
            }
            return
        }
        val recents = call.argument<List<Map<String, Any>>>("recents")
        if (gallery && recents != null) {
            if (recents.size !in 1..galleryLimit(call)) return result.error("invalid", null, null)
            val uris = recents.map {
                val id = (it["id"] as? Number)?.toLong() ?: 0L
                val video = it["video"] as? Boolean
                if (id <= 0L || video == null) return result.error("invalid", null, null)
                ComposerMedia.item(id, video)
            }.distinct()
            val ctx = activity.applicationContext
            val request = Request(result, null, call)
            pending = request
            worker.execute { prepareGallery(ctx, request, uris) }
            return
        }
        val recent = call.argument<Number>("recent")?.toLong()
        if (gallery && recent != null) {
            if (recent <= 0L) return result.error("invalid", null, null)
            val ctx = activity.applicationContext
            val request = Request(result, null, call)
            pending = request
            worker.execute { prepareGallery(ctx, request, listOf(ComposerMedia.item(recent, videos))) }
            return
        }
        val export = call.method == "save" || call.method == "saveStream" || call.method == "xftpSave"
        if (!gallery && !export && call.method != "pick") return result.notImplemented()
        val bytes = if (export) call.argument<ByteArray>("bytes") else null
        val intent = if (export) {
            val name = call.argument<String>("name").orEmpty()
            if ((call.method == "save" && (bytes == null || bytes.size > DocumentIO.LIMIT)) || name.isBlank() ||
                name.length > 200 || name.any { it == '/' || it == '\\' || it.isISOControl() }) {
                return result.error("invalid", null, null)
            }
            Intent(Intent.ACTION_CREATE_DOCUMENT).setType(videoType(name) ?: "application/octet-stream")
                .putExtra(Intent.EXTRA_TITLE, name)
        } else if (gallery && Build.VERSION.SDK_INT >= 33) {
            // No media library permission or permanent read grants.
            Intent(android.provider.MediaStore.ACTION_PICK_IMAGES).apply {
                if (videos) type = "video/*"
                val limit = galleryLimit(call)
                if (limit > 1) putExtra(android.provider.MediaStore.EXTRA_PICK_IMAGES_MAX, limit)
            }
        } else Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*").apply {
            if (call.argument<Boolean>("xftp") == true)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            if (!gallery && galleryLimit(call) > 1) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            if (gallery) {
                if (videos) type = "video/*"
                else putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, galleryLimit(call) > 1)
            }
        }
        if (!gallery || Build.VERSION.SDK_INT < 33) {
            intent.addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        }
        cancelledPicker = false
        pending = Request(result, bytes, call)
        try {
            activity.startActivityForResult(intent, REQUEST)
        } catch (_: RuntimeException) {
            pending = null
            result.error("unavailable", null, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val request = pending ?: return false
        pending = null
        val ctx = host?.activity?.applicationContext
        val shot = capture
        if (shot != null) {
            capture = null
            if (resultCode != Activity.RESULT_OK || ctx == null || shot.file.length() <= 0) {
                shot.file.delete()
                request.result.success(null)
            } else {
                // Capture is complete. Retain the app's own access only.
                runCatching { ctx.revokeUriPermission(shot.uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION) }
                pending = request
                worker.execute { prepareGallery(ctx, request, listOf(shot.uri), shot) }
            }
            return true
        }
        if (request.call.method == "pick" && request.call.hasArgument("limit") &&
            resultCode == Activity.RESULT_OK && ctx != null && data != null && !cancelledPicker) {
            val clip = data.clipData
            val limit = galleryLimit(request.call)
            if (clip != null && clip.itemCount > limit) {
                request.result.error("limit", null, null)
                return true
            }
            val uris = if (clip == null) listOfNotNull(data.data)
                else (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }.distinct()
            pending = request
            worker.execute { prepareGallery(ctx, request, uris) }
            return true
        }
        if (request.call.method == "pickGallery" && resultCode == Activity.RESULT_OK && ctx != null && data != null) {
            val clip = data.clipData
            val uris = if (clip == null) listOfNotNull(data.data) else
                (0 until minOf(clip.itemCount, galleryLimit(request.call))).mapNotNull { clip.getItemAt(it).uri }
            pending = request
            worker.execute { prepareGallery(ctx, request, uris.distinct()) }
            return true
        }
        val uri = data?.data
        if (cancelledPicker || resultCode != Activity.RESULT_OK || uri == null || ctx == null) {
            request.result.success(null)
            return true
        }
        if (uri.scheme != "content" || uri.authority.isNullOrEmpty() ||
            uri.authority.orEmpty().startsWith(ctx.packageName)) {
            request.result.error("invalid", null, null)
            return true
        }
        if (request.call.method == "saveStream") {
            transfer(ctx, uri, request.call, request.result, false)
            return true
        }
        worker.execute {
            try {
                val cr = ctx.contentResolver
                if (request.call.method == "xftpSave") {
                    val requestCall = request.call
                    val size = requireNotNull(requestCall.argument<Number>("size")).toLong()
                    val parts = requestCall.argument<List<Map<String, Any>>>("parts")
                    var opened = false
                    fun destination() = requireNotNull(cr.openOutputStream(uri, "wt")).also { opened = true }
                    try {
                        if (parts != null) {
                            require(parts.size in 2..XftpFile.MAX_PARTS)
                            XftpFile.exportParts(parts.map {
                                XftpFile.Piece(XftpFile.privateFile(ctx.filesDir, it["path"] as String),
                                    it["key"] as ByteArray, (it["size"] as Number).toLong())
                            }, size, ::destination)
                        } else {
                            val file = requestCall.argument<String>("localId")?.let { XftpFile.attachment(ctx.noBackupFilesDir, it) }
                                ?: XftpFile.privateFile(ctx.filesDir, requireNotNull(requestCall.argument<String>("path")))
                            val key = requireNotNull(requestCall.argument<ByteArray>("key"))
                            check(file.length() == XftpFile.wireSize(size))
                            XftpFile.export(file, key, size, ::destination)
                        }
                    } catch (e: Exception) {
                        if (opened) runCatching { cr.delete(uri, null, null) }
                        throw e
                    }
                    request.result.success(true)
                } else if (request.bytes == null) {
                    var name: String? = null
                    var size: Long? = null
                    val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
                    cr.query(uri, columns, null, null, null)?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val n = cursor.getColumnIndex(columns[0])
                            val s = cursor.getColumnIndex(columns[1])
                            if (n >= 0) name = cursor.getString(n)?.take(512)
                            if (s >= 0 && !cursor.isNull(s)) size = cursor.getLong(s)
                        }
                    }
                    val length = size ?: -1L
                    if ((length > DocumentIO.LIMIT || (length > 0 && request.call.argument<Boolean>("stream") == true)) &&
                        request.call.argument<Boolean>("large") == true) {
                        val src = Source(uri, length, java.util.UUID.randomUUID().toString())
                        picked = src
                        request.result.success(mapOf("name" to name, "size" to length, "token" to src.token))
                        return@execute
                    }
                    val bytes = requireNotNull(cr.openInputStream(uri)).use { DocumentIO.read(it, size) }
                    request.result.success(mapOf("name" to name, "bytes" to bytes))
                } else {
                    requireNotNull(cr.openOutputStream(uri, "wt")).use { it.write(request.bytes) }
                    request.result.success(true)
                }
            } catch (_: DocumentIO.TooLarge) {
                request.result.error("too_big", null, null)
            } catch (_: Exception) {
                request.result.error("failed", null, null)
            }
        }
        return true
    }

    private fun galleryLimit(call: MethodCall) = (call.argument<Int>("limit") ?: 1).coerceIn(1, 10)

    private fun prepareGallery(ctx: Context, request: Request, uris: List<Uri>, shot: ComposerMedia.Capture? = null) {
        val cr = ctx.contentResolver
        val rows = mutableListOf<Map<String, Any>>()
        val cached = mutableListOf<File>()
        val sources = mutableListOf<Source>()
        val documents = request.call.method == "pick"
        val inline = mutableListOf<Source>()
        for (uri in uris) {
            try {
                require(uri.scheme == "content" && !uri.authority.isNullOrEmpty() &&
                    (uri == shot?.uri || !uri.authority.orEmpty().startsWith(ctx.packageName)))
                val mime = if (documents) "application/octet-stream" else requireNotNull(cr.getType(uri))
                require(documents || mime.startsWith("video/") ||
                    request.call.argument<Boolean>("videos") != true && mime.startsWith("image/"))
                val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
                    ?.takeIf { it.matches(Regex("[a-zA-Z0-9]{1,10}")) } ?: "bin"
                var name = "Messenger.$ext"
                var length = -1L
                val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
                cr.query(uri, columns, null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val n = cursor.getColumnIndex(columns[0])
                        val s = cursor.getColumnIndex(columns[1])
                        if (n >= 0) name = cursor.getString(n)?.take(512) ?: name
                        if (s >= 0 && !cursor.isNull(s)) length = cursor.getLong(s)
                    }
                }
                if (length <= 0) length = runCatching {
                    cr.openAssetFileDescriptor(uri, "r")?.use { it.length }
                }.getOrNull() ?: -1L
                val stream = request.call.argument<Boolean>("stream") == true
                if (documents) {
                    val multipart = request.call.argument<Boolean>("xftp") == true && stream
                    if (multipart && length > XftpFile.MAX_TOTAL) throw DocumentIO.TooLarge()
                    val direct = multipart || DocumentIO.galleryStream(length) || stream
                    if (direct && request.call.argument<Boolean>("large") != true) throw DocumentIO.TooLarge()
                    if (direct && length <= 0) throw IOException()
                    val src = Source(uri, length, java.util.UUID.randomUUID().toString())
                    if (direct) sources.add(src) else inline.add(src)
                    rows.add(mapOf("name" to name, "size" to length,
                        (if (direct) "token" else "inline") to src.token))
                    continue
                }
                if (stream && length <= 0) throw IOException("Missing media size")
                if (DocumentIO.galleryStream(length) || stream) {
                    when {
                        request.call.argument<Boolean>("large") != true -> rows.add(mapOf("error" to "fileTooBig"))
                        sources.isNotEmpty() && !stream -> rows.add(mapOf("error" to "galleryOne"))
                        else -> {
                            val video = mime.startsWith("video/")
                            val copy = PrivateMedia.filter(ctx, uri, video, length)
                            try {
                                val type = if (video) "video/mp4" else "image/jpeg"
                                val cleanUri = Uri.fromFile(copy)
                                val size = copy.length()
                                if (DocumentIO.galleryStream(size) || stream) {
                                    val src = Source(cleanUri, size, java.util.UUID.randomUUID().toString(), copy)
                                    val info = if (video) runCatching { PreviewFrame.extract(ctx, cleanUri) }.getOrNull() else null
                                    sources.add(src)
                                    rows.add(mapOf("token" to src.token, "size" to size, "type" to type,
                                        "name" to if (video) "Messenger.mp4" else "Messenger.jpg") + info.orEmpty())
                                } else {
                                    cached.add(copy)
                                    rows.add(mapOf("path" to copy.path, "type" to type, "size" to size))
                                }
                            } catch (e: Exception) { copy.delete(); throw e }
                        }
                    }
                } else {
                    val cache = File(ctx.cacheDir, "att").also { it.mkdirs() }
                    val file = File.createTempFile("gallery-", ".$ext", cache)
                    try {
                        val bytes = requireNotNull(cr.openInputStream(uri)).use { input ->
                            file.outputStream().use { DocumentIO.cacheInline(input, it, length) }
                        }
                        cached.add(file)
                        rows.add(mapOf("path" to file.path, "type" to mime, "size" to bytes))
                    } catch (e: Exception) {
                        file.delete()
                        throw e
                    }
                }
            } catch (_: DocumentIO.TooLarge) {
                rows.add(mapOf("error" to if (documents) "fileTooBig" else "galleryLimit"))
            } catch (_: Exception) {
                rows.add(mapOf("error" to if (documents) "documentError" else "privateMediaError"))
            }
        }
        main.post {
            shot?.file?.delete()
            if (pending !== request) {
                sources.forEach { it.temporary?.delete() }
                cached.forEach { it.delete() }
            } else {
                pending = null
                picked = sources.firstOrNull()
                queued.addAll(sources.drop(1))
                inline.forEach { inlineDocuments[it.token] = it }
                request.result.success(if (documents) mapOf("items" to rows) else rows)
            }
        }
    }

    companion object {
        private const val REQUEST = 7184
        private const val CAMERA_ACCESS = 7185
        private const val MEDIA_ACCESS = 7186
    }
}
