package com.portfoliopulse.portfolio_pulse

import android.app.NotificationChannel
import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.view.WindowManager
import androidx.core.app.NotificationCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val CHANNEL = "com.portfoliopulse/native"
        private const val NOTIF_CHANNEL_ID = "portfolio_pulse_alerts"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setFlagSecure" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                    }
                    result.success(true)
                }
                "updateHomeWidget" -> {
                    val name = call.argument<String>("name") ?: "Portfolio Pulse"
                    val wealth = call.argument<String>("wealth") ?: "—"
                    val perf = call.argument<String>("perf") ?: ""
                    val updated = call.argument<String>("updated") ?: ""

                    val prefs = getSharedPreferences(PortfolioPulseWidgetProvider.PREFS_NAME, Context.MODE_PRIVATE)
                    prefs.edit()
                        .putString("widget_name", name)
                        .putString("widget_wealth", wealth)
                        .putString("widget_perf", perf)
                        .putString("widget_updated", updated)
                        .apply()

                    val intent = Intent(this, PortfolioPulseWidgetProvider::class.java).apply {
                        action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
                        val ids = AppWidgetManager.getInstance(application)
                            .getAppWidgetIds(ComponentName(application, PortfolioPulseWidgetProvider::class.java))
                        putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
                    }
                    sendBroadcast(intent)
                    result.success(true)
                }
                "showLocalNotification" -> {
                    val title = call.argument<String>("title") ?: "Portfolio Pulse"
                    val body = call.argument<String>("body") ?: ""
                    val id = call.argument<Int>("id") ?: 1001
                    showNotification(id, title, body)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun showNotification(id: Int, title: String, body: String) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                NOTIF_CHANNEL_ID,
                "Alertes Portfolio Pulse",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Alertes de cours, rappels DCA et dividendes"
            }
            manager.createNotificationChannel(channel)
        }
        val notification = NotificationCompat.Builder(this, NOTIF_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .build()
        manager.notify(id, notification)
    }
}
