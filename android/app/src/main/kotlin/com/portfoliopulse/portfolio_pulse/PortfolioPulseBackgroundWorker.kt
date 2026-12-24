package com.portfoliopulse.portfolio_pulse

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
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
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Calendar
import java.util.Locale
import java.util.concurrent.TimeUnit

/**
 * Battery-friendly periodic WorkManager worker (every 6 hours, connected & battery not low)
 * that checks user-configured price alerts (Yahoo Finance + batched CoinGecko over HTTPS)
 * and dynamically recurring DCA reminders even when Portfolio Pulse is closed.
 * 100% local & private — zero backend servers.
 */
class PortfolioPulseBackgroundWorker(
    context: Context,
    params: WorkerParameters
) : Worker(context, params) {

    companion object {
        const val PREFS_NAME = "portfolio_pulse_bg_alerts_prefs"
        const val KEY_ALERTS_JSON = "bg_price_alerts_json"
        const val KEY_DCA_JSON = "bg_dca_reminders_json"
        const val KEY_LANG = "bg_alerts_lang"
        private const val WORK_NAME = "portfolio_pulse_bg_alerts_v1"
        private const val NOTIF_CHANNEL_ID = "portfolio_pulse_alerts"
        private const val COOLDOWN_MS = 12L * 60L * 60L * 1000L

        /**
         * Minor-unit currency codes mapped to (majorIsoCode, minorUnitsPerMajor).
         * Mirrors Dart's LiveQuoteService._minorUnitCurrencies so GBp/GBX/ZAc/ILA
         * quotes are normalized to major units before comparing against alert targets.
         */
        private val MINOR_UNIT_CURRENCIES: Map<String, Pair<String, Double>> = mapOf(
            "GBp" to ("GBP" to 100.0),
            "GBX" to ("GBP" to 100.0),
            "GBx" to ("GBP" to 100.0),
            "ZAc" to ("ZAR" to 100.0),
            "ZAC" to ("ZAR" to 100.0),
            "ILA" to ("ILS" to 100.0),
            "ILa" to ("ILS" to 100.0),
            "ILX" to ("ILS" to 100.0),
            "USc" to ("USD" to 100.0),
            "USX" to ("USD" to 100.0),
            "EUc" to ("EUR" to 100.0),
            "EUX" to ("EUR" to 100.0),
        )

        /**
         * Computes the multiplicative scale factor to convert a Yahoo Finance price in
         * [yahooCurrency] into [securityCurrency], or returns null when the underlying
         * major currencies differ (e.g. Yahoo returned USD for an EUR security).
         */
        internal fun resolveYahooCurrencyScale(
            yahooCurrency: String?,
            securityCurrency: String
        ): Double? {
            val yRaw = yahooCurrency?.trim()
            val sRaw = securityCurrency.trim()
            if (yRaw.isNullOrEmpty() || sRaw.isEmpty()) return 1.0

            val yMinor = MINOR_UNIT_CURRENCIES[yRaw]
            val sMinor = MINOR_UNIT_CURRENCIES[sRaw]
            val yMajor = yMinor?.first ?: yRaw.uppercase(Locale.US)
            val yDiv = yMinor?.second ?: 1.0
            val sMajor = sMinor?.first ?: sRaw.uppercase(Locale.US)
            val sDiv = sMinor?.second ?: 1.0

            if (yMajor != sMajor) return null
            return sDiv / yDiv
        }

        /**
         * Steps forward from [startDateIso] in multiples of [intervalMonths] and returns today's
         * ISO date string if a scheduled occurrence falls on [today], else null.
         */
        internal fun computeDueDcaDateOnOrBeforeToday(
            startDateIso: String,
            intervalMonths: Int,
            today: Calendar
        ): String? {
            if (startDateIso.length < 10) return null
            val stepMonths = intervalMonths.coerceAtLeast(1)
            val parts = startDateIso.substring(0, 10).split("-")
            if (parts.size != 3) return null
            val sy = parts[0].toIntOrNull() ?: return null
            val sm = (parts[1].toIntOrNull() ?: return null) - 1
            if (sm !in 0..11) return null
            val rawDay = parts[2].toIntOrNull() ?: return null
            if (rawDay !in 1..31) return null
            val sd = rawDay.coerceIn(1, 28)

            val candidate = Calendar.getInstance(today.timeZone).apply {
                set(sy, sm, sd, 0, 0, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val normalizedToday = (today.clone() as Calendar).apply {
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            if (candidate.after(normalizedToday)) return null

            val ty = normalizedToday.get(Calendar.YEAR)
            val tm = normalizedToday.get(Calendar.MONTH)
            val monthsDiff = (ty - sy) * 12 + (tm - sm)
            val steps = (monthsDiff / stepMonths) * stepMonths
            candidate.add(Calendar.MONTH, steps)
            while (candidate.before(normalizedToday)) {
                candidate.add(Calendar.MONTH, stepMonths)
            }
            return if (formatIsoDate(candidate) == formatIsoDate(normalizedToday)) {
                formatIsoDate(normalizedToday)
            } else {
                null
            }
        }

        internal fun formatIsoDate(cal: Calendar): String = String.format(
            Locale.US,
            "%04d-%02d-%02d",
            cal.get(Calendar.YEAR),
            cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH)
        )

        internal fun shouldTriggerAlert(
            price: Double?,
            targetPrice: Double,
            triggerAbove: Boolean
        ): Boolean {
            if (price == null || price.isNaN() || price <= 0.0 || targetPrice <= 0.0) return false
            return if (triggerAbove) price >= targetPrice else price <= targetPrice
        }

        internal fun parseYahooPriceJson(body: String, securityCurrency: String): Double? {
            return try {
                val json = JSONObject(body)
                val results = json.optJSONObject("chart")?.optJSONArray("result") ?: return null
                if (results.length() == 0) return null
                val meta = results.optJSONObject(0)?.optJSONObject("meta") ?: return null
                val yahooCurrency = meta.optString("currency", "").ifEmpty { null }
                val scale = resolveYahooCurrencyScale(yahooCurrency, securityCurrency) ?: return null
                val price = meta.optDouble("regularMarketPrice", Double.NaN)
                if (price.isNaN() || price <= 0.0) null else price * scale
            } catch (_: Exception) {
                null
            }
        }

        internal fun parseCoinGeckoBatchJson(
            body: String,
            coinIds: List<String>,
            vsCurrency: String
        ): Map<String, Double> {
            if (coinIds.isEmpty()) return emptyMap()
            return try {
                val json = JSONObject(body)
                val out = mutableMapOf<String, Double>()
                for (coinId in coinIds) {
                    val coinObj = json.optJSONObject(coinId) ?: continue
                    val p = coinObj.optDouble(vsCurrency, Double.NaN)
                    if (!p.isNaN() && p > 0.0) out[coinId] = p
                }
                out
            } catch (_: Exception) {
                emptyMap()
            }
        }

        fun scheduleOrCancel(
            context: Context,
            alertsJson: String,
            dcaJson: String,
            lang: String = ""
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putString(KEY_ALERTS_JSON, alertsJson)
                .putString(KEY_DCA_JSON, dcaJson)
                .putString(KEY_LANG, lang)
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
        val configuredLang = prefs.getString(KEY_LANG, "") ?: ""
        val lang = (if (configuredLang.isNotEmpty()) configuredLang else Locale.getDefault().language)
            .lowercase(Locale.US)
        val nowMs = System.currentTimeMillis()
        var hadTransientNetworkError = false

        // 1. Dynamically compute & check recurring DCA reminders (works month after month!)
        try {
            val dcaList = JSONArray(dcaRaw)
            val today = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val todayKey = formatIsoDate(today)

            for (i in 0 until dcaList.length()) {
                val item = dcaList.optJSONObject(i) ?: continue
                val name = item.optString("name", "")
                val startDateStr = item.optString("startDate", "")
                val intervalMonths = item.optInt("intervalMonths", 1).coerceAtLeast(1)
                val fallbackNext = item.optString("nextDate", "")
                val amountLabel = item.optString("amountLabel", "")
                if (name.isEmpty()) continue

                val dueDateKey = if (startDateStr.length >= 10) {
                    computeDueDcaDateOnOrBeforeToday(startDateStr, intervalMonths, today)
                } else if (fallbackNext.isNotEmpty() && fallbackNext <= todayKey) {
                    fallbackNext
                } else {
                    null
                }

                if (dueDateKey != null && dueDateKey == todayKey) {
                    val cooldownKey = "notified_dca_${name}_$dueDateKey"
                    if (!prefs.getBoolean(cooldownKey, false)) {
                        val (title, body) = when (lang) {
                            "en" -> "DCA Reminder: $name" to "Scheduled today ($dueDateKey) • $amountLabel"
                            "de" -> "Sparplan-Erinnerung: $name" to "Heute fällig ($dueDateKey) • $amountLabel"
                            else -> "Rappel DCA : $name" to "Échéance prévue ($dueDateKey) • $amountLabel"
                        }
                        postNotification(id = 3000 + (i % 500), title = title, body = body)
                        prefs.edit().putBoolean(cooldownKey, true).apply()
                    }
                }
            }
        } catch (_: Exception) {
            // Continue checking price alerts
        }

        // 2. Check price alerts over HTTPS (batched CoinGecko + Yahoo Finance)
        try {
            val alerts = JSONArray(alertsRaw)
            val pendingAlerts = mutableListOf<JSONObject>()
            val cgIdsByCurrency = mutableMapOf<String, MutableSet<String>>()

            for (i in 0 until alerts.length()) {
                val a = alerts.optJSONObject(i) ?: continue
                val id = a.optString("id", i.toString())
                val ticker = a.optString("ticker", "")
                val targetPrice = a.optDouble("targetPrice", 0.0)
                if (ticker.isEmpty() || targetPrice <= 0.0) continue

                val lastNotified = prefs.getLong("notified_alert_$id", 0L)
                if (nowMs - lastNotified < COOLDOWN_MS) continue

                pendingAlerts.add(a)
                val feed = a.optString("feed", "YAHOO").uppercase(Locale.US)
                if (feed == "COINGECKO") {
                    val vs = a.optString("currency", "EUR").lowercase(Locale.US)
                    cgIdsByCurrency.getOrPut(vs) { mutableSetOf() }.add(ticker.lowercase(Locale.US))
                }
            }

            // Batch CoinGecko quotes: 1 HTTP request per currency (avoids HTTP 429 rate-limits)
            val cgPrices = mutableMapOf<String, Double>()
            for ((vsCurrency, ids) in cgIdsByCurrency) {
                try {
                    val fetched = fetchCoinGeckoBatch(ids.toList(), vsCurrency)
                    for ((coinId, p) in fetched) {
                        cgPrices["$coinId:$vsCurrency"] = p
                    }
                } catch (_: IOException) {
                    hadTransientNetworkError = true
                }
            }

            // Evaluate every pending alert
            pendingAlerts.forEachIndexed { idx, a ->
                val id = a.optString("id", idx.toString())
                val name = a.optString("name", "Titre")
                val ticker = a.optString("ticker", "")
                val feed = a.optString("feed", "YAHOO").uppercase(Locale.US)
                val currency = a.optString("currency", "EUR")
                val targetPrice = a.optDouble("targetPrice", 0.0)
                val triggerAbove = a.optBoolean("triggerAbove", true)

                val price: Double? = if (feed == "COINGECKO") {
                    cgPrices["${ticker.lowercase(Locale.US)}:${currency.lowercase(Locale.US)}"]
                } else {
                    try {
                        fetchYahooPrice(ticker, currency)
                    } catch (_: IOException) {
                        hadTransientNetworkError = true
                        null
                    }
                }

                if (shouldTriggerAlert(price, targetPrice, triggerAbove)) {
                    val actualPrice = price!!
                    val op = if (triggerAbove) "≥" else "≤"
                    val (title, body) = when (lang) {
                        "en" -> "Price Alert: $name" to String.format(
                            Locale.US,
                            "Price %.2f %s (%s %.2f %s)",
                            actualPrice, currency, op, targetPrice, currency
                        )
                        "de" -> "Kursalarm: $name" to String.format(
                            Locale.GERMANY,
                            "Kurs %.2f %s (%s %.2f %s)",
                            actualPrice, currency, op, targetPrice, currency
                        )
                        else -> "Alerte cours : $name" to String.format(
                            Locale.FRANCE,
                            "Cours %.2f %s (%s %.2f %s)",
                            actualPrice, currency, op, targetPrice, currency
                        )
                    }
                    postNotification(id = 2500 + (idx % 500), title = title, body = body)
                    prefs.edit().putLong("notified_alert_$id", nowMs).apply()
                }
            }
        } catch (_: IOException) {
            hadTransientNetworkError = true
        } catch (_: Exception) {
            // Non-network malformed data: don't infinite-retry
        }

        return if (hadTransientNetworkError) Result.retry() else Result.success()
    }

    @Throws(IOException::class)
    private fun fetchYahooPrice(ticker: String, securityCurrency: String): Double? {
        // Encode path segment properly (%20 instead of +)
        val enc = URLEncoder.encode(ticker, "UTF-8").replace("+", "%20")
        val url = URL("https://query1.finance.yahoo.com/v8/finance/chart/$enc?range=5d&interval=1d")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 8000
            readTimeout = 8000
            requestMethod = "GET"
            setRequestProperty("User-Agent", "PortfolioPulse/1.9")
        }
        return try {
            val code = conn.responseCode
            if (code == 429 || code >= 500) {
                throw IOException("Transient Yahoo HTTP $code")
            }
            if (code != 200) return null
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            parseYahooPriceJson(body, securityCurrency)
        } finally {
            conn.disconnect()
        }
    }

    @Throws(IOException::class)
    private fun fetchCoinGeckoBatch(coinIds: List<String>, vsCurrency: String): Map<String, Double> {
        if (coinIds.isEmpty()) return emptyMap()
        val idsParam = coinIds.joinToString(",") { URLEncoder.encode(it, "UTF-8") }
        val vsParam = URLEncoder.encode(vsCurrency, "UTF-8")
        val url = URL("https://api.coingecko.com/api/v3/simple/price?ids=$idsParam&vs_currencies=$vsParam")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 8000
            readTimeout = 8000
            requestMethod = "GET"
            setRequestProperty("User-Agent", "PortfolioPulse/1.9")
        }
        return try {
            val code = conn.responseCode
            if (code == 429 || code >= 500) {
                throw IOException("Transient CoinGecko HTTP $code")
            }
            if (code != 200) return emptyMap()
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            parseCoinGeckoBatchJson(body, coinIds, vsCurrency)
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
        val launchIntent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            applicationContext,
            id,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(applicationContext, NOTIF_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(contentIntent)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .build()
        manager.notify(id, notification)
    }
}
