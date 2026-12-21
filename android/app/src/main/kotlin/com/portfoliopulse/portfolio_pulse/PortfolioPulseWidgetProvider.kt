package com.portfoliopulse.portfolio_pulse

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

class PortfolioPulseWidgetProvider : AppWidgetProvider() {
    companion object {
        const val PREFS_NAME = "portfolio_pulse_widget_prefs"
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val name = prefs.getString("widget_name", "Portfolio Pulse") ?: "Portfolio Pulse"
        val wealth = prefs.getString("widget_wealth", "—") ?: "—"
        val perf = prefs.getString("widget_perf", "") ?: ""
        val updated = prefs.getString("widget_updated", "") ?: ""

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.portfolio_widget)
            views.setTextViewText(R.id.widget_title, name)
            views.setTextViewText(R.id.widget_wealth, wealth)
            views.setTextViewText(R.id.widget_perf, perf)
            views.setTextViewText(R.id.widget_updated, updated)

            val launchIntent = Intent(context, MainActivity::class.java)
            val pendingIntent = PendingIntent.getActivity(
                context,
                0,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
