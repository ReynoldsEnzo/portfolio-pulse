package com.portfoliopulse.portfolio_pulse

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import android.view.View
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
        val daily = prefs.getString("widget_daily", "") ?: ""
        val updated = prefs.getString("widget_updated", "") ?: ""
        val sparkRaw = prefs.getString("widget_sparkline", "") ?: ""

        val points = sparkRaw
            .split(",")
            .mapNotNull { it.trim().toFloatOrNull() }

        val isPerfNeg = if (prefs.contains("widget_perf_negative")) {
            prefs.getBoolean("widget_perf_negative", false)
        } else {
            perf.contains("-") || (points.size >= 2 && points.last() < points.first())
        }
        val isDailyNeg = if (prefs.contains("widget_daily_negative")) {
            prefs.getBoolean("widget_daily_negative", false)
        } else {
            daily.contains("-")
        }
        val gainColor = Color.parseColor("#10B981")
        val lossColor = Color.parseColor("#F43F5E")
        val sparkBitmap = if (points.size >= 2) {
            renderSparkline(points, if (isPerfNeg) lossColor else gainColor)
        } else {
            null
        }

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.portfolio_widget)
            views.setTextViewText(R.id.widget_title, name)
            views.setTextViewText(R.id.widget_wealth, wealth)
            views.setTextViewText(R.id.widget_perf, perf)
            views.setTextColor(R.id.widget_perf, if (isPerfNeg) lossColor else gainColor)
            views.setTextViewText(R.id.widget_daily, daily)
            views.setTextColor(R.id.widget_daily, if (isDailyNeg) lossColor else gainColor)
            views.setTextViewText(R.id.widget_updated, updated)

            if (sparkBitmap != null) {
                views.setViewVisibility(R.id.widget_sparkline, View.VISIBLE)
                views.setImageViewBitmap(R.id.widget_sparkline, sparkBitmap)
            } else {
                views.setViewVisibility(R.id.widget_sparkline, View.GONE)
            }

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

    private fun renderSparkline(points: List<Float>, strokeColor: Int): Bitmap {
        val width = 240
        val height = 84
        val pad = 8f
        val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)

        val minV = points.minOrNull() ?: 0f
        val maxV = points.maxOrNull() ?: 1f
        val span = (maxV - minV).let { if (it < 0.0001f) 1f else it }

        val linePath = Path()
        val fillPath = Path()
        val stepX = (width - pad * 2) / (points.size - 1).coerceAtLeast(1)

        points.forEachIndexed { i, v ->
            val x = pad + i * stepX
            val norm = (v - minV) / span
            val y = height - pad - norm * (height - pad * 2)
            if (i == 0) {
                linePath.moveTo(x, y)
                fillPath.moveTo(x, height - pad)
                fillPath.lineTo(x, y)
            } else {
                linePath.lineTo(x, y)
                fillPath.lineTo(x, y)
            }
        }
        fillPath.lineTo(pad + (points.size - 1) * stepX, height - pad)
        fillPath.close()

        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            shader = LinearGradient(
                0f,
                pad,
                0f,
                height - pad,
                Color.argb(95, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor)),
                Color.argb(0, Color.red(strokeColor), Color.green(strokeColor), Color.blue(strokeColor)),
                Shader.TileMode.CLAMP
            )
        }
        canvas.drawPath(fillPath, fillPaint)

        val linePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            color = strokeColor
            strokeWidth = 4.5f
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        canvas.drawPath(linePath, linePaint)
        return bmp
    }
}
