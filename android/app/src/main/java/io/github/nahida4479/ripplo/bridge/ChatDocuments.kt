package io.github.nahida4479.ripplo.bridge

import android.app.Activity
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
    private class Request(val result: MethodChannel.Result, val bytes: ByteArray?)
    private var pending: Request? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "messenger/documents").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        pending = null
        worker.shutdownNow()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        host = binding
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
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

    @Suppress("DEPRECATION")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = host?.activity ?: return result.error("unavailable", null, null)
        if (pending != null) return result.error("busy", null, null)
        val export = call.method == "save"
        if (!export && call.method != "pick") return result.notImplemented()
        val bytes = if (export) call.argument<ByteArray>("bytes") else null
        val intent = if (export) {
            val name = call.argument<String>("name").orEmpty()
            if (bytes == null || bytes.size > DocumentIO.LIMIT || name.isBlank() ||
                name.length > 200 || name.any { it == '/' || it == '\\' || it.isISOControl() }) {
                return result.error("invalid", null, null)
            }
            Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/octet-stream")
                .putExtra(Intent.EXTRA_TITLE, name)
        } else Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*")
        intent.addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        pending = Request(result, bytes)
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
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || ctx == null) {
            request.result.success(null)
            return true
        }
        if (uri.scheme != "content" || uri.authority.isNullOrEmpty() ||
            uri.authority.orEmpty().startsWith(ctx.packageName)) {
            request.result.error("invalid", null, null)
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

    companion object { private const val REQUEST = 7106 }
}
