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

// One user-selected content URI at a time. No public staging file, permanent
// URI grants, automatic viewers or installation intents.
internal class ChatDocuments : FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private val worker = Executors.newSingleThreadExecutor()
    private var host: ActivityPluginBinding? = null
    private var channel: MethodChannel? = null
    private class Request(val result: MethodChannel.Result, val bytes: ByteArray?, val call: MethodCall)
    private data class Source(val uri: Uri, val size: Long, val token: String)
    @Volatile private var picked: Source? = null
    @Volatile private var active: DirectFile? = null
    private var savedVideo: Pair<String, Uri>? = null
    private var movie: MovieDialog? = null
    private var activePipe: FilePipe? = null
    private val main = Handler(Looper.getMainLooper())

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
            try {
                if (sending) requireNotNull(ctx.contentResolver.openInputStream(uri)).use(file::send)
                else file.receive(requireNotNull(ctx.contentResolver.openOutputStream(uri, "wt")))
                ok = true
            } catch (_: Exception) {
                if (pipe == null) file.abort() else file.cancel()
                if (!sending) runCatching { android.provider.DocumentsContract.deleteDocument(ctx.contentResolver, uri) }
            } finally {
                if (pipe == null) engine.endFile(file) else pipe.release()
                main.post {
                    if (active === file) { active = null; activePipe = null }
                    if (ok && !sending && channel != null) {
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
        channel = MethodChannel(binding.binaryMessenger, "messenger/documents").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        savedVideo = null
        movie?.dismiss()
        pending = null
        picked = null
        activePipe?.release(cancel = true)
        active?.cancel()
        worker.shutdownNow()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        host = binding
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        movie?.dismiss()
        movie = null
        host?.removeActivityResultListener(this)
        host = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges()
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

    @Suppress("DEPRECATION")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "discardPick") {
            if (picked?.token == call.argument<String>("token")) picked = null
            return result.success(null)
        }
        if (call.method == "stop") {
            activePipe?.release(cancel = true)
            active?.cancel()
            if (pending?.call?.method == "saveStream") {
                // Keep the request reserved until Android returns its original URI.
                cancelledPicker = true
            }
            picked = null
            return result.success(null)
        }
        val activity = host?.activity ?: return result.error("unavailable", null, null)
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
            picked = null
            return transfer(activity.applicationContext, src.uri, call, result, true)
        }
        val gallery = call.method == "pickGallery"
        val videos = gallery && call.argument<Boolean>("videos") == true
        if ((gallery || call.method == "pick") && (picked != null || active != null)) {
            return result.error("busy", null, null)
        }
        val export = call.method == "save" || call.method == "saveStream"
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
                if (request.bytes == null) {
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

    private fun prepareGallery(ctx: Context, request: Request, uris: List<Uri>) {
        val cr = ctx.contentResolver
        val rows = mutableListOf<Map<String, Any>>()
        val cached = mutableListOf<File>()
        var large: Source? = null
        for (uri in uris) {
            try {
                require(uri.scheme == "content" && !uri.authority.isNullOrEmpty() &&
                    !uri.authority.orEmpty().startsWith(ctx.packageName))
                val mime = requireNotNull(cr.getType(uri))
                require(mime.startsWith("video/") ||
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
                if (stream && length <= 0) throw IOException("Missing media size")
                if (DocumentIO.galleryStream(length) || stream) {
                    when {
                        request.call.argument<Boolean>("large") != true -> rows.add(mapOf("error" to "fileTooBig"))
                        large != null -> rows.add(mapOf("error" to "galleryOne"))
                        else -> {
                            val src = Source(uri, length, java.util.UUID.randomUUID().toString())
                            large = src
                            val info = if (mime.startsWith("video/"))
                                runCatching { PreviewFrame.extract(ctx, uri) }.getOrNull() else null
                            if (mime.startsWith("video/") && videoType(name) == null && ext != "bin") name += ".$ext"
                            rows.add(mapOf("token" to src.token, "size" to length, "name" to name,
                                "type" to mime) + info.orEmpty())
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
                rows.add(mapOf("error" to "galleryLimit"))
            } catch (_: Exception) {
                rows.add(mapOf("error" to "documentError"))
            }
        }
        main.post {
            if (pending !== request) {
                cached.forEach { it.delete() }
            } else {
                pending = null
                picked = large
                request.result.success(rows)
            }
        }
    }

    companion object { private const val REQUEST = 7106 }
}
