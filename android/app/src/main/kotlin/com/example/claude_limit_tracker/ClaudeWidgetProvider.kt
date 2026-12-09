package com.example.claude_limit_tracker

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.SweepGradient
import android.graphics.Typeface
import android.webkit.CookieManager
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.roundToInt

object ClaudeWidgetRenderer {
    const val ACTION_WIDGET_REFRESH = "com.example.claude_limit_tracker.ACTION_WIDGET_REFRESH"

    private const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36"

    fun renderRingBitmap(percent: Int, sizePx: Int = 220): Bitmap {
        val clamped = percent.coerceIn(0, 100)
        val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)

        val stroke = sizePx * 0.105f
        val pad = stroke / 2f + 4f
        val rect = RectF(pad, pad, sizePx - pad, sizePx - pad)
        val cx = sizePx / 2f
        val cy = sizePx / 2f

        val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#2D3A54")
            style = Paint.Style.STROKE
            strokeWidth = stroke
        }
        canvas.drawOval(rect, trackPaint)

        if (clamped > 0) {
            val shader = SweepGradient(
                cx,
                cy,
                intArrayOf(
                    Color.parseColor("#FF8F6B"),
                    Color.parseColor("#FF684D"),
                    Color.parseColor("#FF8F6B")
                ),
                floatArrayOf(0f, 0.55f, 1f)
            )
            val matrix = Matrix()
            matrix.postRotate(-90f, cx, cy)
            shader.setLocalMatrix(matrix)

            val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                this.shader = shader
                style = Paint.Style.STROKE
                strokeWidth = stroke
                strokeCap = Paint.Cap.ROUND
            }
            val sweepAngle = 360f * (clamped / 100f)
            canvas.drawArc(rect, -90f, sweepAngle, false, arcPaint)
        }

        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#F3EFEA")
            textSize = sizePx * 0.27f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            textAlign = Paint.Align.CENTER
        }
        val fm = textPaint.fontMetrics
        val textY = cy - (fm.ascent + fm.descent) / 2f
        canvas.drawText("$clamped%", cx, textY, textPaint)

        return bitmap
    }

    fun updateWidgetViews(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
        layoutResId: Int,
        providerClass: Class<*>
    ) {
        val fiveHourPct = widgetData.getInt("five_hour_pct", 0)
        val fiveHourReset = widgetData.getString("five_hour_reset", "--") ?: "--"
        val sevenDayPct = widgetData.getInt("seven_day_pct", 0)
        val sevenDayReset = widgetData.getString("seven_day_reset", "--") ?: "--"

        val weeklyBitmap = renderRingBitmap(sevenDayPct)
        val fiveHourBitmap = renderRingBitmap(fiveHourPct)

        val openAppIntent = HomeWidgetLaunchIntent.getActivity(
            context,
            MainActivity::class.java
        )

        val refreshIntent = Intent(context, providerClass).apply {
            action = ACTION_WIDGET_REFRESH
        }
        val refreshPendingIntent = PendingIntent.getBroadcast(
            context,
            layoutResId,
            refreshIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, layoutResId).apply {
                setImageViewBitmap(R.id.iv_ring_weekly, weeklyBitmap)
                setTextViewText(R.id.tv_weekly_reset, "Resets in $sevenDayReset")

                setImageViewBitmap(R.id.iv_ring_5h, fiveHourBitmap)
                setTextViewText(R.id.tv_5h_reset, "Resets in $fiveHourReset")

                setOnClickPendingIntent(R.id.widget_root, openAppIntent)
                setOnClickPendingIntent(R.id.btn_refresh, refreshPendingIntent)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }

    fun refreshAllWidgetsFromNetwork(
        context: Context,
        pendingResult: BroadcastReceiver.PendingResult
    ) {
        showUpdatingState(context)
        Thread {
            try {
                val prefs = HomeWidgetPlugin.getData(context)
                val orgId = prefs.getString("org_id", null)
                var cookies = prefs.getString("claude_cookies", null)

                try {
                    val liveCookies = CookieManager.getInstance().getCookie("https://claude.ai")
                    if (!liveCookies.isNullOrBlank()) {
                        cookies = liveCookies
                    }
                } catch (_: Exception) {
                }

                if (orgId.isNullOrBlank() || cookies.isNullOrBlank()) {
                    launchAppForSync(context)
                    return@Thread
                }

                val url = URL("https://claude.ai/api/organizations/$orgId/usage")
                val conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 10000
                    readTimeout = 10000
                    setRequestProperty("Cookie", cookies)
                    setRequestProperty("Accept", "application/json")
                    setRequestProperty("User-Agent", USER_AGENT)
                    setRequestProperty("Referer", "https://claude.ai/")
                }

                val code = conn.responseCode
                if (code !in 200..299) {
                    conn.disconnect()
                    launchAppForSync(context)
                    return@Thread
                }

                val body = conn.inputStream.bufferedReader().use { it.readText() }
                conn.disconnect()

                val json = JSONObject(body)
                val fiveObj = json.optJSONObject("five_hour")
                val sevenObj = json.optJSONObject("seven_day")

                val fivePct = fiveObj?.optDouble("utilization", 0.0)?.coerceIn(0.0, 100.0)?.roundToInt() ?: 0
                val sevenPct = sevenObj?.optDouble("utilization", 0.0)?.coerceIn(0.0, 100.0)?.roundToInt() ?: 0
                val fiveReset = formatCountdown(fiveObj?.optString("resets_at", null))
                val sevenReset = formatCountdown(sevenObj?.optString("resets_at", null))
                val timeStr = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())

                prefs.edit()
                    .putInt("five_hour_pct", fivePct)
                    .putString("five_hour_reset", fiveReset)
                    .putInt("seven_day_pct", sevenPct)
                    .putString("seven_day_reset", sevenReset)
                    .putString("last_updated", timeStr)
                    .putString("claude_cookies", cookies)
                    .apply()

                val mgr = AppWidgetManager.getInstance(context)
                val ids3x2 = mgr.getAppWidgetIds(ComponentName(context, ClaudeWidgetProvider::class.java))
                if (ids3x2.isNotEmpty()) {
                    updateWidgetViews(
                        context,
                        mgr,
                        ids3x2,
                        prefs,
                        R.layout.claude_widget_layout,
                        ClaudeWidgetProvider::class.java
                    )
                }
                val ids2x2 = mgr.getAppWidgetIds(ComponentName(context, ClaudeWidget2x2Provider::class.java))
                if (ids2x2.isNotEmpty()) {
                    updateWidgetViews(
                        context,
                        mgr,
                        ids2x2,
                        prefs,
                        R.layout.claude_widget_2x2_layout,
                        ClaudeWidget2x2Provider::class.java
                    )
                }
            } catch (_: Exception) {
                launchAppForSync(context)
            } finally {
                pendingResult.finish()
            }
        }.start()
    }

    private fun showUpdatingState(context: Context) {
        try {
            val mgr = AppWidgetManager.getInstance(context)
            val ids3x2 = mgr.getAppWidgetIds(ComponentName(context, ClaudeWidgetProvider::class.java))
            ids3x2.forEach { id ->
                val v = RemoteViews(context.packageName, R.layout.claude_widget_layout)
                v.setTextViewText(R.id.tv_weekly_reset, "Updating...")
                v.setTextViewText(R.id.tv_5h_reset, "Updating...")
                mgr.partiallyUpdateAppWidget(id, v)
            }
            val ids2x2 = mgr.getAppWidgetIds(ComponentName(context, ClaudeWidget2x2Provider::class.java))
            ids2x2.forEach { id ->
                val v = RemoteViews(context.packageName, R.layout.claude_widget_2x2_layout)
                v.setTextViewText(R.id.tv_weekly_reset, "Updating...")
                v.setTextViewText(R.id.tv_5h_reset, "Updating...")
                mgr.partiallyUpdateAppWidget(id, v)
            }
        } catch (_: Exception) {
        }
    }

    private fun launchAppForSync(context: Context) {
        try {
            val intent = Intent(context, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                putExtra("auto_refresh", true)
            }
            context.startActivity(intent)
        } catch (_: Exception) {
        }
    }

    private fun formatCountdown(iso: String?): String {
        if (iso.isNullOrBlank() || iso == "null") return "--"
        return try {
            val cleaned = iso.substringBefore(".").substringBefore("+").substringBefore("Z")
            val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US).apply {
                timeZone = TimeZone.getTimeZone("UTC")
            }
            val target = sdf.parse(cleaned) ?: return "--"
            val diffMs = target.time - System.currentTimeMillis()
            if (diffMs <= 0L) return "now"
            val totalMinutes = diffMs / 60000L
            val days = totalMinutes / (60 * 24)
            val hours = (totalMinutes / 60) % 24
            val minutes = totalMinutes % 60
            when {
                days > 0 -> "${days}d ${hours}h"
                hours > 0 -> "${hours}h ${minutes}m"
                else -> "${minutes}m"
            }
        } catch (_: Exception) {
            "--"
        }
    }
}

class ClaudeWidgetProvider : HomeWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ClaudeWidgetRenderer.ACTION_WIDGET_REFRESH) {
            val pending = goAsync()
            ClaudeWidgetRenderer.refreshAllWidgetsFromNetwork(context, pending)
            return
        }
        super.onReceive(context, intent)
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        ClaudeWidgetRenderer.updateWidgetViews(
            context,
            appWidgetManager,
            appWidgetIds,
            widgetData,
            R.layout.claude_widget_layout,
            ClaudeWidgetProvider::class.java
        )
    }
}
