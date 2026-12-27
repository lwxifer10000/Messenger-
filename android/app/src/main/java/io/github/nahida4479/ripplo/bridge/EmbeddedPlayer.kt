package io.github.nahida4479.ripplo.bridge

import androidx.core.net.toUri
import android.app.Activity
import android.animation.ObjectAnimator
import android.animation.PropertyValuesHolder
import android.animation.StateListAnimator
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.net.Uri
import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.media.AudioManager
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.webkit.*
import android.widget.*
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel

// Reconstruct trusted embed URLs from identifiers. Message text and HTML
// never cross the platform channel or enter the document.
internal object VideoProvider {
    fun embed(provider: String, id: String): String? = when {
        provider == "youtube" && Regex("[a-zA-Z0-9_-]{11}").matches(id) ->
            "https://www.youtube-nocookie.com/embed/$id?playsinline=1&rel=0&autoplay=0&controls=0&enablejsapi=1&hl=ro&cc_lang_pref=ro&iv_load_policy=3"
        provider == "tiktok" && Regex("[0-9]{10,24}").matches(id) ->
            "https://www.tiktok.com/player/v1/$id?autoplay=0&controls=0&loop=1&force_muted=0&rel=0&music_info=0&description=0&closed_caption=0" +
                "&progress_bar=0&play_button=0&volume_control=0&fullscreen_button=0&timestamp=0"
        provider == "facebook" && Regex("[0-9]{5,24}").matches(id) ->
            "https://www.facebook.com/plugins/video.php?href=https%3A%2F%2Fwww.facebook.com%2Fwatch%2F%3Fv%3D$id&show_text=false&autoplay=true"
        provider == "instagram" && Regex("[A-Za-z0-9_-]{5,32}").matches(id) ->
            "https://www.instagram.com/reel/$id/embed/"
        else -> null
    }

    fun publicPage(provider: String, id: String): String? {
        embed(provider, id) ?: return null
        return when (provider) {
            "youtube" -> "https://www.youtube.com/watch?v=$id"
            "tiktok" -> "https://www.tiktok.com/@_/video/$id"
            "facebook" -> "https://www.facebook.com/watch/?v=$id"
            "instagram" -> "https://www.instagram.com/reel/$id/"
            else -> null
        }
    }

    fun sameSite(provider: String, host: String) = when (provider) {
        "youtube" -> host in setOf("www.youtube-nocookie.com", "www.youtube.com", "m.youtube.com", "youtube.com")
        "tiktok" -> host in setOf("www.tiktok.com", "m.tiktok.com", "tiktok.com", "vm.tiktok.com", "vt.tiktok.com")
        "facebook" -> host in setOf("www.facebook.com", "m.facebook.com", "facebook.com")
        "instagram" -> host in setOf("www.instagram.com", "instagram.com")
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
    fun playbackActions(back: String, page: String, open: () -> Unit) {
        bar.removeAllViews()
        bar.setPadding(context.dp(12), context.dp(8), context.dp(12), context.dp(8))
        bar.setBackgroundColor(Color.rgb(13, 16, 23))
        fun button(label: String, primary: Boolean, tap: () -> Unit) {
            val tones = if (primary) intArrayOf(0xff183c55.toInt(), 0xff172c49.toInt())
                else intArrayOf(0xff282d38.toInt(), 0xff1d2029.toInt())
            val base = GradientDrawable(GradientDrawable.Orientation.TL_BR, tones).apply {
                cornerRadius = context.dp(19).toFloat()
                setStroke(context.dp(1), if (primary) 0x665fcfff else 0x32ffffff)
            }
            val control = Button(context, null, android.R.attr.borderlessButtonStyle).apply {
                isAllCaps = false
                text = label
                textSize = 15f
                setTypeface(android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL))
                setTextColor(if (primary) 0xff9edfff.toInt() else Color.WHITE)
                setPadding(context.dp(6), context.dp(8), context.dp(6), context.dp(8))
                minimumHeight = context.dp(48)
                gravity = Gravity.CENTER
                background = RippleDrawable(ColorStateList.valueOf(0x3376cfff), base, null)
                fun scale(value: Float) = ObjectAnimator.ofPropertyValuesHolder(this,
                    PropertyValuesHolder.ofFloat("scaleX", value),
                    PropertyValuesHolder.ofFloat("scaleY", value)).setDuration(125)
                stateListAnimator = StateListAnimator().apply {
                    addState(intArrayOf(android.R.attr.state_pressed), scale(.96f))
                    addState(intArrayOf(), scale(1f))
                }
                setOnClickListener { tap() }
            }
            bar.addView(control, LinearLayout.LayoutParams(0, -2, if (primary) 1.2f else 1f))
        }
        button(back, false) { dismiss() }
        bar.addView(Space(context), context.dp(10), 1)
        button(page, true, open)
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
        window?.let { WindowCompat.setDecorFitsSystemWindows(it, false) }
        setContentView(LinearLayout(activity).apply {
            ViewCompat.setOnApplyWindowInsetsListener(this) { root, insets ->
                val safe = insets.getInsets(WindowInsetsCompat.Type.systemBars() or
                    WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
                root.setPadding(safe.left, safe.top, safe.right, safe.bottom)
                WindowInsetsCompat.CONSUMED
            }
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
    // A native dialog sits above the Flutter lock overlay. Stop the WebView
    // when the host is hidden, including when a screen lock stops the Activity.
    private val lifecycleObserver = LifecycleEventObserver { _, event ->
        if (event == Lifecycle.Event.ON_STOP) dialog?.dismiss()
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "messenger/player").also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "play") return@setMethodCallHandler result.notImplemented()
                val a = activity
                val lifecycle = (a as? LifecycleOwner)?.lifecycle
                if (a == null || a.isFinishing || a.isDestroyed || dialog != null ||
                    lifecycle?.currentState != Lifecycle.State.RESUMED) {
                    return@setMethodCallHandler result.success(false)
                }
                val provider = call.argument<String>("provider").orEmpty()
                val id = call.argument<String>("id").orEmpty()
                val url = VideoProvider.embed(provider, id)
                    ?: return@setMethodCallHandler result.success(false)
                try {
                    show(a, provider, id, url, call.argument<String>("close") ?: "Close",
                        call.argument<String>("page") ?: "Website", call.argument<Boolean>("ro") == true)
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
    private fun show(a: Activity, provider: String, id: String, url: String, close: String, page: String, ro: Boolean) {
        val youtube = provider == "youtube"
        val site = requireNotNull(VideoProvider.publicPage(provider, id))
        val title = when (provider) {
            "youtube" -> "YouTube"
            "tiktok" -> "TikTok"
            "facebook" -> "Facebook"
            "instagram" -> "Instagram"
            else -> error("Unsupported video provider")
        }
        val modal = MovieDialog(a, title, close)
        // Scope the hardware keys to media while this player is open. Android
        // handles the current output device, including a muted media stream.
        modal.setVolumeControlStream(AudioManager.STREAM_MUSIC)
        val web = WebView(a)
        val progress = ProgressBar(a)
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
                    !VideoProvider.sameSite(provider, u.host.orEmpty()) || request.isForMainFrame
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
        modal.playbackActions(close, page) {
            val intent = Intent(Intent.ACTION_VIEW, site.toUri()).addCategory(Intent.CATEGORY_BROWSABLE)
            try {
                a.startActivity(intent)
                modal.dismiss()
            } catch (e: RuntimeException) {
                if (e !is ActivityNotFoundException && e !is SecurityException) throw e
                Toast.makeText(a, if (ro) "Pagina nu poate fi deschisă" else "Cannot open video page",
                    Toast.LENGTH_SHORT).show()
            }
        }
        modal.setOnDismissListener {
            if (dialog === modal) dialog = null
            modal.body.removeAllViews()
            web.destroy()
        }
        modal.show()
        dialog = modal
        val origin = "https://" + a.packageName
        val html = when (provider) {
            "instagram", "facebook" -> PlayerPage.providerFrame(url, title)
            else -> PlayerPage.render(youtube, url, origin, ro)
        }
        web.loadDataWithBaseURL("$origin/", html, "text/html", "UTF-8", null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        (activity as? LifecycleOwner)?.lifecycle?.addObserver(lifecycleObserver)
    }
    override fun onDetachedFromActivity() {
        (activity as? LifecycleOwner)?.lifecycle?.removeObserver(lifecycleObserver)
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
