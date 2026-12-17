package io.github.nahida4479.ripplo.bridge

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.Telephony
import android.telephony.SmsMessage
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.concurrent.Executors

internal object SimInput {
    private val dialable = Regex("\\+?[0-9]{3,15}")
    private val separators = Regex("[ ().-]")
    fun number(value: String?): String? = value?.takeIf { it.length <= 64 }
        ?.replace(separators, "")?.takeIf { dialable.matches(it) }
    fun body(value: String?): Boolean = value != null && value.length <= 1000 && '\u0000' !in value
    fun selectedRow(scheme: String?, authority: String?, row: String?): Boolean =
        scheme == "content" && authority == "com.android.contacts" &&
            row != null && row.toLongOrNull()?.let { it > 0 } == true && row.all { it in '0'..'9' }
}

/** User-mediated SIM actions only. No READ_CONTACTS, SEND_SMS or CALL_PHONE. */
internal class SimActions : FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private var channel: MethodChannel? = null
    private var host: ActivityPluginBinding? = null
    private var pending: MethodChannel.Result? = null
    private var shareCard = false
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "messenger/sim").also { it.setMethodCallHandler(this) }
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
        pending?.success(null)
        pending = null
    }

    @Suppress("DEPRECATION")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = host?.activity ?: return result.error("unavailable", null, null)
        if (pending != null) return result.error("busy", null, null)
        try {
            when (call.method) {
                "saveCard" -> {
                    val number = SimInput.number(call.argument("number")) ?: return result.error("invalid", null, null)
                    val name = call.argument<String>("name").orEmpty().take(80)
                    val intent = Intent(Intent.ACTION_INSERT, ContactsContract.Contacts.CONTENT_URI)
                        .putExtra(ContactsContract.Intents.Insert.NAME, name)
                        .putExtra(ContactsContract.Intents.Insert.PHONE, number)
                    activity.startActivity(intent)
                    result.success(true)
                }
                "pickPhone", "pickCard" -> {
                    shareCard = call.method == "pickCard"
                    pending = result
                    val intent = Intent(Intent.ACTION_PICK).setType(Phone.CONTENT_TYPE)
                    activity.startActivityForResult(intent, REQUEST)
                }
                "segments" -> {
                    val body = call.argument<String>("body")
                    if (!SimInput.body(body)) return result.error("invalid", null, null)
                    result.success(SmsMessage.calculateLength(body!!, false)[0])
                }
                "compose", "dial" -> {
                    val number = SimInput.number(call.argument<String>("number"))
                        ?: return result.error("invalid", null, null)
                    val intent = if (call.method == "dial") {
                        Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", number, null))
                    } else {
                        val body = call.argument<String>("body")
                        if (!SimInput.body(body)) return result.error("invalid", null, null)
                        Intent(Intent.ACTION_SENDTO, Uri.fromParts("smsto", number, null)).apply {
                            Telephony.Sms.getDefaultSmsPackage(activity)?.let { setPackage(it) }
                            putExtra("sms_body", body)
                        }
                    }
                    activity.startActivity(intent)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (_: RuntimeException) {
            pending = null
            result.error("unavailable", null, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val request = pending ?: return false
        val uri = data?.data
        val resolver = host?.activity?.contentResolver
        if (resultCode != Activity.RESULT_OK || uri == null || resolver == null) {
            pending = null
            request.success(null)
            return true
        }
        // Query only the user-selected phone row with its temporary URI grant.
        if (!SimInput.selectedRow(uri.scheme, uri.authority, uri.lastPathSegment)) {
            pending = null
            request.error("invalid", null, null)
            return true
        }
        val card = shareCard
        worker.execute {
            val value = try {
                resolver.query(uri, arrayOf(Phone.NUMBER, ContactsContract.Data.MIMETYPE, Phone.DISPLAY_NAME), null, null, null)?.use {
                    if (it.count != 1 || !it.moveToFirst() || it.getString(1) != Phone.CONTENT_ITEM_TYPE) null
                    else SimInput.number(it.getString(0))?.let { number ->
                        if (card) mapOf("number" to number, "name" to it.getString(2).orEmpty().take(80))
                        else number
                    }
                }
            } catch (_: RuntimeException) { null }
            main.post {
                if (pending === request) {
                    pending = null
                    if (value != null) request.success(value) else request.error("invalid", null, null)
                }
            }
        }
        return true
    }

    companion object { private const val REQUEST = 7162 }
}
