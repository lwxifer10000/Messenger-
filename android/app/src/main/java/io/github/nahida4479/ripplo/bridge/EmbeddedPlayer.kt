package io.github.nahida4479.ripplo.bridge

import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.webkit.*
import android.widget.*
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel

// Reconstruct trusted embed URLs from identifiers. Message text and HTML
// never cross the platform channel or enter the document.
internal object VideoProvider {
    fun embed(provider: String, id: String): String? = when {
        provider == "youtube" && Regex("[a-zA-Z0-9_-]{11}").matches(id) ->
            "https://www.youtube-nocookie.com/embed/$id?playsinline=1&rel=0&autoplay=1"
        provider == "tiktok" && Regex("[0-9]{10,24}").matches(id) ->
            "https://www.tiktok.com/player/v1/$id?autoplay=1&controls=1"
        else -> null
    }

    fun sameSite(provider: String, host: String) = when (provider) {
        "youtube" -> host in setOf("www.youtube-nocookie.com", "www.youtube.com", "m.youtube.com", "youtube.com")
        "tiktok" -> host in setOf("www.tiktok.com", "m.tiktok.com", "tiktok.com", "vm.tiktok.com", "vt.tiktok.com")
        else -> false
    }
}

private fun Context.dp(n: Int) = (resources.displayMetrics.density * n).toInt()

internal class MovieDialog(activity: Activity, title: String, close: String) :
    Dialog(activity, android.R.style.Theme_Material_NoActionBar) {
    val body = FrameLayout(activity)
    val bar = LinearLayout(activity).apply {
        gravity = Gravity.CENTER_VERTICAL
        setBackgroundColor(Color.rgb(22, 24, 29))
        addView(TextView(activity).apply {
            text = title
            setTextColor(Color.WHITE)
            textSize = 17f
            isSingleLine = true
            ellipsize = android.text.TextUtils.TruncateAt.END
            setPadding(context.dp(16), 0, 0, 0)
        }, LinearLayout.LayoutParams(0, -2, 1f))
    }
    fun action(label: String, block: () -> Unit) {
        bar.addView(TextView(context).apply {
            text = label
            gravity = Gravity.CENTER
            setTextColor(Color.rgb(113, 179, 255))
            textSize = 15f
            setPadding(context.dp(12), 0, context.dp(12), 0)
            setOnClickListener { block() }
        }, -2, context.dp(52))
    }
    init {
        window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        setContentView(LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.BLACK)
            addView(bar, -1, -2)
            addView(body, LinearLayout.LayoutParams(-1, 0, 1f))
        })
        action(close) { dismiss() }
    }
}

internal class EmbeddedPlayer : FlutterPlugin, ActivityAware {
    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private var dialog: MovieDialog? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "messenger/player").also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "play") return@setMethodCallHandler result.notImplemented()
                val a = activity
                if (a == null || a.isFinishing || dialog != null) {
                    return@setMethodCallHandler result.success(false)
                }
                val provider = call.argument<String>("provider").orEmpty()
                val id = call.argument<String>("id").orEmpty()
                val url = VideoProvider.embed(provider, id)
                    ?: return@setMethodCallHandler result.success(false)
                try {
                    show(a, provider, id, url, call.argument<String>("close") ?: "Close",
                        call.argument<String>("page") ?: "Website")
                    result.success(true)
                } catch (_: RuntimeException) {
                    dialog?.dismiss()
                    dialog = null
                    result.success(false)
                }
            }
        }
    }

    @Suppress("SetJavaScriptEnabled")
    private fun show(a: Activity, provider: String, id: String, url: String, close: String, page: String) {
        val youtube = provider == "youtube"
        val modal = MovieDialog(a, if (youtube) "YouTube" else "TikTok", close)
        val web = WebView(a)
        val progress = ProgressBar(a)
        val site = if (youtube) "https://m.youtube.com/watch?v=$id" else "https://www.tiktok.com/@_/video/$id"
        var browsing = false
        var full: View? = null
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            javaScriptCanOpenWindowsAutomatically = false
            mediaPlaybackRequiresUserGesture = false
            setSupportMultipleWindows(false)
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, false)
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val u = request.url
                return u.scheme != "https" || u.userInfo != null || u.port !in listOf(-1, 443) ||
                    !VideoProvider.sameSite(provider, u.host.orEmpty()) || (request.isForMainFrame && !browsing)
            }
            override fun onPageFinished(view: WebView, url: String) {
                progress.visibility = View.GONE
            }
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                modal.dismiss()
                return true
            }
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()
            override fun onShowCustomView(view: View, callback: CustomViewCallback) {
                if (full != null) return callback.onCustomViewHidden()
                full = view
                modal.body.addView(view, -1, -1)
            }
            override fun onHideCustomView() {
                full?.let { modal.body.removeView(it) }
                full = null
            }
        }
        modal.body.addView(web, -1, -1)
        modal.body.addView(progress, FrameLayout.LayoutParams(-2, -2, Gravity.CENTER))
        modal.action(page) {
            browsing = true
            progress.visibility = View.VISIBLE
            web.loadUrl(site)
        }
        modal.setOnDismissListener {
            if (dialog === modal) dialog = null
            modal.body.removeAllViews()
            web.destroy()
        }
        modal.show()
        dialog = modal
        val ratio = if (youtube) "16/9" else "9/16"
        val width = if (youtube) "177.7778vh" else "56.25vh"
        // Android app ID as the HTTPS referrer for the official iframe player.
        val html = """<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
          <meta name="referrer" content="strict-origin-when-cross-origin">
          <style>body{margin:0;display:grid;place-items:center;height:100vh;background:#000}
          iframe{border:0;width:min(100vw,$width);aspect-ratio:$ratio}</style>
          <iframe allowfullscreen allow="autoplay; encrypted-media; fullscreen; picture-in-picture" src="$url"></iframe>"""
        web.loadDataWithBaseURL("https://" + a.packageName + "/", html, "text/html", "UTF-8", null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) { activity = binding.activity }
    override fun onDetachedFromActivity() {
        dialog?.dismiss()
        dialog = null
        activity = null
    }
    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        onDetachedFromActivity()
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
