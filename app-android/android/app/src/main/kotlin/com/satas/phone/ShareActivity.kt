package com.satas.phone

import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * "Share › Download with Satas": a see-through window that shows only the download choices
 * on top of the app you shared from (YouTube, Facebook, a browser…). Satas itself doesn't open.
 * The Dart side starts at shareMain() in main.dart.
 */
class ShareActivity : FlutterActivity() {
    private val bg = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private var shared: String? = null

    override fun getDartEntrypointFunctionName(): String = "shareMain"

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode =
        FlutterActivityLaunchConfigs.BackgroundMode.transparent

    override fun onCreate(savedInstanceState: Bundle?) {
        shared = textOf(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        textOf(intent)?.let { t ->
            shared = t
            flutterEngine?.dartExecutor?.binaryMessenger?.let { MethodChannel(it, "phone_stats").invokeMethod("shared", t) }
        }
    }

    private fun textOf(i: Intent?): String? {
        if (i?.action != Intent.ACTION_SEND) return null
        return i.getStringExtra(Intent.EXTRA_TEXT) ?: i.getStringExtra(Intent.EXTRA_SUBJECT)
    }

    private fun async(result: MethodChannel.Result, block: () -> Any?) {
        bg.execute {
            try {
                val v = block()
                main.post { result.success(v) }
            } catch (e: Throwable) {
                main.post { result.error("ERR", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun cookieFor(url: String, want: Boolean?): String? =
        if (want == true) try { android.webkit.CookieManager.getInstance().getCookie(url) } catch (_: Exception) { null } else null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "phone_stats").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "takeShared" -> { result.success(shared); shared = null }
                    "getPref" -> result.success(Prefs.get(this, call.argument<String>("key") ?: ""))
                    "setPref" -> {
                        Prefs.put(this, call.argument<String>("key") ?: "", call.argument<String>("value") ?: "")
                        result.success(null)
                    }
                    "dlInfo" -> {
                        val url = call.argument<String>("url") ?: ""
                        val cookie = cookieFor(url, call.argument<Boolean>("cookies"))
                        async(result) { Dl.info(this, url, call.argument<Boolean>("playlist") == true, cookie) }
                    }
                    "webCookie" -> result.success(cookieFor(call.argument<String>("url") ?: "", true) ?: "")
                    "dlStart" -> {
                        val url = call.argument<String>("url") ?: ""
                        @Suppress("UNCHECKED_CAST")
                        Dl.add(this, Dl.jobFrom(call.arguments as Map<String, Any?>, cookieFor(url, call.argument<Boolean>("cookies"))))
                        result.success(null)
                    }
                    "dlJobs" -> { Dl.restore(this); result.success(Dl.list()) }
                    "dlPause" -> { Dl.pause(call.argument<String>("id") ?: ""); result.success(null) }
                    "dlResume" -> { Dl.resume(this, call.argument<String>("id") ?: ""); result.success(null) }
                    "dlVersion" -> async(result) { Dl.version(this) }
                    "dlUpdate" -> async(result) { Dl.update(this) }
                    "nativeToast" -> {
                        Toast.makeText(applicationContext, call.argument<String>("text") ?: "", Toast.LENGTH_SHORT).show()
                        result.success(null)
                    }
                    "openSatasDownloads" -> {
                        startActivity(Intent(this, MainActivity::class.java).putExtra("open", "downloads")
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
                        result.success(null)
                        finish()
                    }
                    "closePopup" -> {
                        result.success(null)
                        finish()
                        @Suppress("DEPRECATION")
                        overridePendingTransition(0, android.R.anim.fade_out)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("ERR", e.message, null)
            }
        }
    }

    override fun onDestroy() {
        bg.shutdown()
        super.onDestroy()
    }
}
