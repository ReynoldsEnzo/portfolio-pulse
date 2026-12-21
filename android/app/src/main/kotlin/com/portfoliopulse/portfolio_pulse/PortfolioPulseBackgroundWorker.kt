package com.portfoliopulse.portfolio_pulse

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Calendar
import java.util.Locale
import java.util.concurrent.TimeUnit

/**
 * Battery-friendly periodic WorkManager worker (every 6 hours, Wi-Fi/connected & battery not low)
 * that checks user-configured price alerts (Yahoo Finance / CoinGecko over HTTPS) and due DCA
 * reminders even when Portfolio Pulse is closed. 100% local & private — zero backend servers.
 */
class PortfolioPulseBackgroundWorker(
    context: Context,
    params: WorkerParameters
) : Worker(context, params) {

    companion object {
        const val PREFS_NAME = "portfolio_pulse_bg_alerts_prefs"
        const val KEY_ALERTS_JSON = "bg_price_alerts_json"
        const val KEY_DCA_JSON = "bg_dca_reminders_json"
        private const val WORK_NAME = "portfolio_pulse_bg_alerts_v1"
        private const val NOTIF_CHANNEL_ID = "portfolio_pulse_alerts"
        private const val COOLDOWN_MS = 12L * 60L * 60L * 1000L

        fun scheduleOrCancel(context: Context, alertsJson: String, dcaJson: String) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putString(KEY_ALERTS_JSON, alertsJson)
                .putString(KEY_DCA_JSON, dcaJson)
                .apply()

            val hasWork = try {
                JSONArray(alertsJson).length() > 0 || JSONArray(dcaJson).length() > 0
            } catch (_: Exception) {
                false
            }

            val wm = WorkManager.getInstance(context.applicationContext)
            if (!hasWork) {
                wm.cancelUniqueWork(WORK_NAME)
                return
            }

            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .setRequiresBatteryNotLow(true)
                .build()

            val req = PeriodicWorkRequestBuilder<PortfolioPulseBackgroundWorker>(
                6, TimeUnit.HOURS
            )
                .setConstraints(constraints)
                .build()

            wm.enqueueUniquePeriodicWork(
                WORK_NAME,
                ExistingPeriodicWorkPolicy.UPDATE,
                req
            )
        }
    }

    override fun doWork(): Result {
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val alertsRaw = prefs.getString(KEY_ALERTS_JSON, "[]") ?: "[]"
        val dcaRaw = prefs.getString(KEY_DCA_JSON, "[]") ?: "[]"
        val nowMs = System.currentTimeMillis()

        // 1. Check due DCA reminders
        try {
            val dcaList = JSONArray(dcaRaw)
            val cal = Calendar.getInstance()
            val todayKey = String.format(
                Locale.US,
                "%04d-%02d-%02d",
                cal.get(Calendar.YEAR),
                cal.get(Calendar.MONTH) + 1,
                cal.get(Calendar.DAY_OF_MONTH)
            )
            for (i in 0 until dcaList.length()) {
                val item = dcaList.optJSONObject(i) ?: continue
                val name = item.optString("name", "")
                val nextDate = item.optString("nextDate", "")
                val amountLabel = item.optString("amountLabel", "")
                if (name.isEmpty() || nextDate.isEmpty()) continue
                if (nextDate <= todayKey) {
                    val cooldownKey = "notified_dca_${name}_$nextDate"
                    if (!prefs.getBoolean(cooldownKey, false)) {
                        postNotification(
                            id = 3000 + i,
                            title = "Rappel DCA : $name",
                            body = "Échéance prévue ($nextDate) • $amountLabel"
                        )
                        prefs.edit().putBoolean(cooldownKey, true).apply()
                    }
                }
            }
        } catch (_: Exception) {
            // Keep going with price alerts
        }

        // 2. Check price alerts over HTTPS
        try {
            val alerts = JSONArray(alertsRaw)
            for (i in 0 until alerts.length()) {
                val a = alerts.optJSONObject(i) ?: continue
                val id = a.optString("id", i.toString())
                val name = a.optString("name", "Titre")
                val ticker = a.optString("ticker", "")
                val feed = a.optString("feed", "YAHOO").uppercase(Locale.US)
                val currency = a.optString("currency", "EUR")
                val targetPrice = a.optDouble("targetPrice", 0.0)
                val triggerAbove = a.optBoolean("triggerAbove", true)
                if (ticker.isEmpty() || targetPrice <= 0.0) continue

                val lastNotified = prefs.getLong("notified_alert_$id", 0L)
                if (nowMs - lastNotified < COOLDOWN_MS) continue

                val price = if (feed == "COINGECKO") {
                    fetchCoinGeckoPrice(ticker, currency)
                } else {
                    fetchYahooPrice(ticker)
                } ?: continue

                val hit = if (triggerAbove) price >= targetPrice else price <= targetPrice
                if (hit) {
                    val op = if (triggerAbove) "≥" else "≤"
                    postNotification(
                        id = 2500 + (i % 500),
                        title = "Alerte cours : $name",
                        body = String.format(
                            Locale.getDefault(),
                            "Cours %.2f %s (%s %.2f %s)",
                            price,
                            currency,
                            op,
                            targetPrice,
                            currency
                        )
                    )
                    prefs.edit().putLong("notified_alert_$id", nowMs).apply()
                }
            }
        } catch (_: Exception) {
            return Result.retry()
        }

        return Result.success()
    }

    private fun fetchYahooPrice(ticker: String): Double? {
        val enc = URLEncoder.encode(ticker, "UTF-8")
        val url = URL("https://query1.finance.yahoo.com/v8/finance/chart/$enc?range=5d&interval=1d")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 8000
            readTimeout = 8000
            requestMethod = "GET"
            setRequestProperty("User-Agent", "PortfolioPulse/1.8")
        }
        return try {
            if (conn.responseCode != 200) return null
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            val json = JSONObject(body)
            val meta = json.getJSONObject("chart")
                .getJSONArray("result")
                .getJSONObject(0)
                .getJSONObject("meta")
            val price = meta.optDouble("regularMarketPrice", Double.NaN)
            if (price.isNaN() || price <= 0.0) null else price
        } catch (_: Exception) {
            null
        } finally {
            conn.disconnect()
        }
    }

    private fun fetchCoinGeckoPrice(coinId: String, currency: String): Double? {
        val encId = URLEncoder.encode(coinId.lowercase(Locale.US), "UTF-8")
        val vs = currency.lowercase(Locale.US)
        val url = URL("https://api.coingecko.com/api/v3/simple/price?ids=$encId&vs_currencies=$vs")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 8000
            readTimeout = 8000
            requestMethod = "GET"
            setRequestProperty("User-Agent", "PortfolioPulse/1.8")
        }
        return try {
            if (conn.responseCode != 200) return null
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            val json = JSONObject(body)
            val coinObj = json.optJSONObject(coinId.lowercase(Locale.US)) ?: return null
            val price = coinObj.optDouble(vs, Double.NaN)
            if (price.isNaN() || price <= 0.0) null else price
        } catch (_: Exception) {
            null
        } finally {
            conn.disconnect()
        }
    }

    private fun postNotification(id: Int, title: String, body: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                applicationContext,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) return
        }
        val manager = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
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
        val notification = NotificationCompat.Builder(applicationContext, NOTIF_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .build()
        manager.notify(id, notification)
    }
}
