package com.portfoliopulse.portfolio_pulse

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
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
import org.json.JSONObject

class PortfolioPulseWidgetProvider : AppWidgetProvider() {
    companion object {
        const val PREFS_NAME = "portfolio_pulse_widget_prefs"
        const val KEY_PAYLOAD_ENC = "widget_payload_enc_v1"

        private const val DEFAULT_NAME = "Portfolio Pulse"
        private const val DEFAULT_WEALTH = "—"

        fun saveWidgetState(
            context: Context,
            name: String,
            wealth: String,
            perf: String,
            daily: String,
            updated: String,
            sparkline: String,
            discreet: Boolean,
            perfNegative: Boolean?,
            dailyNegative: Boolean?
        ) {
            val payload = JSONObject().apply {
                put("name", name)
                put("wealth", wealth)
                put("perf", perf)
                put("daily", daily)
                put("updated", updated)
                put("sparkline", sparkline)
                put("discreet", discreet)
                if (perfNegative != null) put("perfNegative", perfNegative)
                if (dailyNegative != null) put("dailyNegative", dailyNegative)
            }
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            try {
                // Encrypt entire widget payload via Android Keystore AES-256-GCM and
                // clear all legacy plaintext keys in the same transaction.
                NativeEncryptedStore.putEncryptedString(
                    prefs = prefs,
                    key = KEY_PAYLOAD_ENC,
                    plaintext = payload.toString(),
                    clearAllOtherKeys = true
                )
            } catch (e: Exception) {
                // Fail-closed: never fall back to writing plaintext net worth/sparklines.
                prefs.edit().clear().apply()
                throw e
            }
            broadcastWidgetUpdate(context)
        }

        fun clearWidgetState(context: Context) {
            NativeEncryptedStore.clearPrefs(context, PREFS_NAME)
            broadcastWidgetUpdate(context)
        }

        fun broadcastWidgetUpdate(context: Context) {
            val appCtx = context.applicationContext
            val ids = AppWidgetManager.getInstance(appCtx)
                .getAppWidgetIds(ComponentName(appCtx, PortfolioPulseWidgetProvider::class.java))
            val intent = Intent(appCtx, PortfolioPulseWidgetProvider::class.java).apply {
                action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
            }
            appCtx.sendBroadcast(intent)
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val decryptedJson = NativeEncryptedStore.getEncryptedString(prefs, KEY_PAYLOAD_ENC)
        val payload = if (decryptedJson != null) {
            try {
                JSONObject(decryptedJson)
            } catch (_: Exception) {
                null
            }
        } else {
            // Scrub any legacy plaintext widget prefs left over from older versions.
            if (prefs.all.isNotEmpty()) {
                prefs.edit().clear().apply()
            }
            null
        }

        val name = payload?.optString("name", DEFAULT_NAME)?.ifEmpty { DEFAULT_NAME } ?: DEFAULT_NAME
        val wealth = payload?.optString("wealth", DEFAULT_WEALTH)?.ifEmpty { DEFAULT_WEALTH } ?: DEFAULT_WEALTH
        val perf = payload?.optString("perf", "") ?: ""
        val daily = payload?.optString("daily", "") ?: ""
        val updated = payload?.optString("updated", "") ?: ""
        val sparkRaw = payload?.optString("sparkline", "") ?: ""

        val points = sparkRaw
            .split(",")
            .mapNotNull { it.trim().toFloatOrNull() }

        val isPerfNeg = if (payload != null && payload.has("perfNegative")) {
            payload.optBoolean("perfNegative", false)
        } else {
            perf.contains("-") || (points.size >= 2 && points.last() < points.first())
        }
        val isDailyNeg = if (payload != null && payload.has("dailyNegative")) {
            payload.optBoolean("dailyNegative", false)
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
