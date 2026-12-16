package io.github.nahida4479.ripplo.sms

import android.Manifest
import android.app.role.RoleManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.provider.Telephony.Sms
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import io.github.nahida4479.ripplo.bridge.SimInput

internal class SmsBridge : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.NewIntentListener, PluginRegistry.ActivityResultListener,
    PluginRegistry.RequestPermissionsResultListener {
    private val main = Handler(Looper.getMainLooper())
    private var host: ActivityPluginBinding? = null
    private var channel: MethodChannel? = null
    private lateinit var ctx: Context
    private var pending: MethodChannel.Result? = null
    private var draft: Map<String, String>? = null
    private var watching = false
    private val changed = Runnable { channel?.invokeMethod("changed", null) }
    private val warningListener = SharedPreferences.OnSharedPreferenceChangeListener { _, _ ->
        if (watching) main.post(changed)
    }
    private val observer = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) {
            main.removeCallbacks(changed)
            main.postDelayed(changed, 200)
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        ctx = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "messenger/nativeSms").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        watch(false)
        channel?.setMethodCallHandler(null)
        channel = null
        pending = null
        draft = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        attach(binding)
        binding.activity.intent?.let { onNewIntent(it) }
    }

    private fun attach(binding: ActivityPluginBinding) {
        host = binding
        binding.addOnNewIntentListener(this)
        binding.addActivityResultListener(this)
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        host?.removeOnNewIntentListener(this)
        host?.removeActivityResultListener(this)
        host?.removeRequestPermissionsResultListener(this)
        host = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = attach(binding)

    override fun onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges()
        pending?.success(false)
        pending = null
        watch(false)
    }

    override fun onNewIntent(intent: Intent): Boolean {
        // Treat every external request as untrusted. No send, role request,
        // automatic read receipt or subscription choice can originate here.
        draft = when (intent.action) {
            SmsNotice.OPEN -> emptyMap()
            Intent.ACTION_SENDTO -> {
                val uri = intent.data ?: return false
                if (uri.scheme !in listOf("sms", "smsto", "mms", "mmsto")) return false
                val raw = uri.encodedSchemeSpecificPart.orEmpty()
                val target = Uri.decode(raw.substringBefore('?'))
                val query = raw.substringAfter('?', "").split('&').firstOrNull { it.startsWith("body=") }
                val body = intent.getStringExtra("sms_body") ?: intent.getStringExtra(Intent.EXTRA_TEXT)
                    ?: Uri.decode(query?.substringAfter('=') ?: "")
                if (body.length > SmsRules.LIMIT || (target.isNotEmpty() && SimInput.number(target) == null)) {
                    mapOf("invalid" to "true")
                } else mapOf("address" to SimInput.number(target).orEmpty(), "body" to body)
            }
            else -> {
                if (intent.action?.startsWith(SmsNotice.REPLY) != true) return false
                val number = SmsNotice.recipient(intent) ?: return false
                val text = android.app.RemoteInput.getResultsFromIntent(intent)
                    ?.getCharSequence(SmsNotice.INPUT)?.toString().orEmpty()
                if (!SimInput.body(text)) mapOf("invalid" to "true")
                else mapOf("address" to number, "body" to text)
            }
        }
        channel?.invokeMethod("open", null)
        return true
    }

    private fun watch(on: Boolean) {
        if (on == watching) return
        if (on) {
            check(SmsStore.ready(ctx))
            ctx.contentResolver.registerContentObserver(Sms.CONTENT_URI, true, observer)
            SmsStore.warnings(ctx).registerOnSharedPreferenceChangeListener(warningListener)
        } else {
            main.removeCallbacks(changed)
            SmsStore.warnings(ctx).unregisterOnSharedPreferenceChangeListener(warningListener)
            ctx.contentResolver.unregisterContentObserver(observer)
        }
        watching = on
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != ROLE) return false
        val request = pending
        pending = null
        request?.success(SmsStore.owns(ctx))
        return true
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, results: IntArray): Boolean {
        if (requestCode != PERMS) return false
        val request = pending
        pending = null
        val ok = results.isNotEmpty() && results.all { it == 0 }
        if (permissions.contains(Manifest.permission.READ_CONTACTS) && ok && SmsStore.ready(ctx)) {
            try { SmsContacts.enable(ctx, true) } catch (_: RuntimeException) {
                request?.success(false)
                return true
            }
        }
        request?.success(ok)
        return true
    }

    @Suppress("DEPRECATION")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        fun number(key: String) = call.argument<Number>(key)?.toLong() ?: 0L
        try {
            when (call.method) {
                "take" -> { val value = draft; draft = null; result.success(value) }
                "watch" -> { watch(call.argument<Boolean>("enabled") == true); result.success(null) }
                "channelSettings" -> {
                    val activity = checkNotNull(host?.activity)
                    activity.startActivity(SmsNotice.channelSettings(ctx, call.argument<String>("address").orEmpty()))
                    result.success(null)
                }
                "contactEditor" -> {
                    val activity = checkNotNull(host?.activity)
                    val number = call.argument<String>("address").orEmpty()
                    SmsStore.reader.execute {
                        try {
                            val intent = SmsContacts.editor(ctx, number)
                            main.post {
                                try {
                                    check(host?.activity === activity && SmsStore.ready(ctx))
                                    activity.startActivity(intent)
                                    result.success(null)
                                } catch (_: RuntimeException) { result.error("unavailable", null, null) }
                            }
                        } catch (_: Exception) { main.post { result.error("unavailable", null, null) } }
                    }
                }
                "role", "permissions", "mmsReceive", "phone", "contactsOn", "contactsOff", "settings" -> {
                    val activity = host?.activity ?: return result.error("unavailable", null, null)
                    if (pending != null) return result.error("busy", null, null)
                    if (call.method == "contactsOff" || (call.method == "contactsOn" &&
                        SmsStore.granted(ctx, Manifest.permission.READ_CONTACTS))) {
                        SmsContacts.enable(ctx, call.method == "contactsOn")
                        result.success(true)
                        return
                    }
                    if (call.method == "settings") {
                        activity.startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS))
                        result.success(null)
                        return
                    }
                    if (call.method == "role") {
                        val intent = if (Build.VERSION.SDK_INT >= 29) {
                            val roles = checkNotNull(activity.getSystemService(RoleManager::class.java))
                            check(roles.isRoleAvailable(RoleManager.ROLE_SMS))
                            roles.createRequestRoleIntent(RoleManager.ROLE_SMS)
                        } else Intent(Sms.Intents.ACTION_CHANGE_DEFAULT).putExtra(Sms.Intents.EXTRA_PACKAGE_NAME, ctx.packageName)
                        pending = result
                        activity.startActivityForResult(intent, ROLE)
                    } else {
                        check(SmsStore.owns(ctx))
                        val keys = when (call.method) {
                            "phone" -> arrayOf(Manifest.permission.READ_PHONE_STATE)
                            "mmsReceive" -> arrayOf(Manifest.permission.RECEIVE_MMS)
                            "contactsOn" -> arrayOf(Manifest.permission.READ_CONTACTS)
                            else -> SmsStore.permissions
                        }
                        pending = result
                        activity.requestPermissions(keys, PERMS)
                    }
                }
                "mmsList", "mmsPhoto", "mmsDelete", "mmsSend", "mmsDownload", "mmsLimit",
                "status", "list", "read", "segments", "send", "ackWarning",
                "organize", "drafts", "saveDraft", "deleteDraft", "pinned", "people" ->
                    (if (call.method in setOf("list", "pinned", "people")) SmsStore.reader else SmsStore.io).execute {
                    try {
                        val thread = number("thread")
                        val sub = call.argument<Number>("sim")?.toInt() ?: -1
                        val body = call.argument<String>("body").orEmpty()
                        val address = call.argument<String>("address").orEmpty()
                        val draftId = call.argument<String>("draftId").orEmpty()
                        val query = SmsFolders.fold(call.argument<String>("query").orEmpty().trim())
                        val value: Any = when (call.method) {
                            "mmsLimit" -> MmsStore.limit(ctx, sub)
                            "mmsList" -> MmsStore.list(ctx, number("count").toInt())
                            "mmsPhoto" -> MmsStore.photo(ctx, call.argument<String>("id").orEmpty(),
                                number("index").toInt())
                            "mmsDelete" -> { MmsStore.remove(ctx, call.argument<String>("id").orEmpty()); true }
                            "mmsDownload" -> { MmsStore.download(ctx, call.argument<String>("id").orEmpty(), sub); true }
                            "mmsSend" -> {
                                MmsStore.send(ctx, address, body, sub, requireNotNull(call.argument<List<ByteArray>>("photos")))
                                true
                            }
                            "status" -> SmsStore.status(ctx)
                            "pinned" -> SmsStore.pinned(ctx, query)
                            "people" -> SmsContacts.lookup(ctx, call.argument<List<String>>("addresses").orEmpty())
                            "ackWarning" -> {
                                SmsStore.acknowledge(ctx, call.argument<String>("kind").orEmpty(), number("stamp"))
                                true
                            }
                            "list" -> SmsStore.rows(ctx, thread, number("before"),
                                call.argument<String>("folder") ?: "inbox", query)
                            "organize" -> {
                                SmsFolders.change(ctx, call.argument<String>("action").orEmpty(), thread, address)
                                true
                            }
                            "drafts" -> SmsDrafts.list(ctx, query)
                            "saveDraft" -> { SmsDrafts.save(ctx, draftId, address, body, sub); true }
                            "deleteDraft" -> { SmsDrafts.remove(ctx, draftId); true }
                            "read" -> {
                                SmsStore.read(ctx, thread, number("through"), call.argument<List<Number>>("ids").orEmpty())
                                true
                            }
                            "segments" -> SmsStore.segments(ctx, sub, body)
                            "send" -> SmsStore.send(ctx, address, body, sub, number("parts").toInt(),
                                call.argument<Boolean>("report") == true)
                            else -> error("Invalid SMS method")
                        }
                        main.post { result.success(value) }
                    } catch (_: Exception) {
                        main.post { result.error("sms_failed", null, null) }
                    }
                }
                else -> result.notImplemented()
            }
        } catch (_: RuntimeException) {
            if (pending === result) pending = null
            result.error("unavailable", null, null)
        }
    }

    companion object { private const val ROLE = 7663; private const val PERMS = 7664 }
}
