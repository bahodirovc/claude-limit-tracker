package com.example.claude_limit_tracker

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import es.antonborri.home_widget.HomeWidgetProvider

class ClaudeWidget2x2Provider : HomeWidgetProvider() {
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
            R.layout.claude_widget_2x2_layout,
            ClaudeWidget2x2Provider::class.java
        )
    }
}
