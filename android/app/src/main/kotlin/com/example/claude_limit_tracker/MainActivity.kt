package com.example.claude_limit_tracker

import android.content.Intent
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var cookieChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "claude_limit_tracker/cookies"
        )
        cookieChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getClaudeCookies" -> {
                    try {
                        val cm = CookieManager.getInstance()
                        cm.flush()
                        val cookies = cm.getCookie("https://claude.ai") ?: ""
                        result.success(cookies)
                    } catch (e: Exception) {
                        result.success("")
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra("auto_refresh", false)) {
            cookieChannel?.invokeMethod("triggerRefresh", null)
        }
    }
}
