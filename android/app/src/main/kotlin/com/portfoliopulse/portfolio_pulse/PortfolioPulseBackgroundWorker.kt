package com.portfoliopulse.portfolio_pulse

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.TimeUnit

/**
 * Thrown when a remote HTTP quote response exceeds [PortfolioPulseBackgroundWorker.MAX_HTTP_RESPONSE_BYTES].
 * Intentionally NOT an [IOException] so WorkManager does not infinite-retry oversized/adversarial payloads.
 */
internal class ResponseTooLargeException(message: String) : Exception(message)

/**
 * Periodic WorkManager worker split across two independent schedules:
 * - Local DCA reminders ([WORK_NAME_DCA]): zero network & zero battery-not-low constraints,
 *   with multi-day offline catch-up and true calendar month-end clamping (days 29–31).
 * - Network price alerts ([WORK_NAME_ALERTS]): connected & battery-not-low constraints,
 *   bounded HTTP responses (Yahoo Finance + batched CoinGecko over HTTPS).
 * 100% local & private — zero backend servers.
 */
class PortfolioPulseBackgroundWorker(
    context: Context,
    params: WorkerParameters
) : Worker(context, params) {

    internal data class PendingAlert(
        val resolvedId: String,
        val json: JSONObject
    )

    internal sealed class YahooQuoteFetchResult {
        data class Success(val rawPrice: Double, val yahooCurrency: String?) : YahooQuoteFetchResult()
        object NoQuote : YahooQuoteFetchResult()
        object TransientError : YahooQuoteFetchResult()
    }

    internal data class ResolvedQuote(
        val price: Double?,
        val transientError: Boolean
    )

    /**
     * Per-run Yahoo Finance quote cache that deduplicates identical ticker fetches
     * (case/whitespace-insensitive) within a single WorkManager execution while
     * scaling each alert's currency unit independently and rejecting non-finite quotes.
     */
    internal class YahooRunQuoteCache(
        private val fetcher: (String) -> YahooQuoteFetchResult
    ) {
        private val cache = HashMap<String, YahooQuoteFetchResult>()

        fun getPrice(ticker: String, securityCurrency: String): ResolvedQuote {
            val normalizedTicker = ticker.trim().uppercase(Locale.US)
            if (normalizedTicker.isEmpty()) {
                return ResolvedQuote(price = null, transientError = false)
            }
            val result = cache.getOrPut(normalizedTicker) {
                fetcher(normalizedTicker)
            }
            return when (result) {
                is YahooQuoteFetchResult.TransientError ->
                    ResolvedQuote(price = null, transientError = true)
                is YahooQuoteFetchResult.NoQuote ->
                    ResolvedQuote(price = null, transientError = false)
                is YahooQuoteFetchResult.Success -> {
                    if (!result.rawPrice.isFinite() || result.rawPrice <= 0.0) {
                        return ResolvedQuote(price = null, transientError = false)
                    }
                    val scale = resolveYahooCurrencyScale(result.yahooCurrency, securityCurrency)
                        ?: return ResolvedQuote(price = null, transientError = false)
                    val scaled = result.rawPrice * scale
                    if (!scaled.isFinite() || scaled <= 0.0) {
                        ResolvedQuote(price = null, transientError = false)
                    } else {
                        ResolvedQuote(price = scaled, transientError = false)
                    }
                }
            }
        }
    }

    companion object {
        const val PREFS_NAME = "portfolio_pulse_bg_alerts_prefs"
        const val KEY_PAYLOAD_ENC = "bg_payload_enc_v1"
        private const val LEGACY_KEY_ALERTS_JSON = "bg_price_alerts_json"
        private const val LEGACY_KEY_DCA_JSON = "bg_dca_reminders_json"
        private const val LEGACY_KEY_LANG = "bg_alerts_lang"
        private const val COOLDOWN_DCA_PREFIX = "cd_dca_"
        private const val COOLDOWN_ALERT_PREFIX = "cd_alert_"
        private const val WATCH_SINCE_DCA_PREFIX = "ws_dca_"

        internal const val WORK_NAME_ALERTS = "portfolio_pulse_bg_alerts_v1"
        internal const val WORK_NAME_DCA = "portfolio_pulse_bg_dca_v1"
        internal const val KEY_WORK_MODE = "work_mode"
        internal const val MODE_ALERTS = "price_alerts"
        internal const val MODE_DCA = "dca"
        internal const val MODE_ALL = "all"

        internal const val MAX_HTTP_RESPONSE_BYTES = 2 * 1024 * 1024 // 2 MB OOM DoS cap
        internal const val DEFAULT_DCA_CATCHUP_DAYS = 14
        private const val COOLDOWN_MS = 12L * 60L * 60L * 1000L

        internal fun dcaCooldownKey(planKey: String, dueDateKey: String): String =
            "$COOLDOWN_DCA_PREFIX${NativeEncryptedStore.sha256Hex("$planKey|$dueDateKey")}"

        internal fun dcaWatchSinceKey(planKey: String): String =
            "$WATCH_SINCE_DCA_PREFIX${NativeEncryptedStore.sha256Hex(planKey)}"

        internal fun alertCooldownKey(id: String): String =
            "$COOLDOWN_ALERT_PREFIX${NativeEncryptedStore.sha256Hex(id)}"

        /**
         * Returns the subset of [existingKeys] that are obsolete and should be pruned from
         * [SharedPreferences]: legacy plaintext keys, cooldown/watch-since keys for removed
         * alerts/plans, and expired DCA cooldown keys outside the catch-up window.
         */
        internal fun stalePreferenceKeysToPrune(
            existingKeys: Set<String>,
            activeAlertIds: Set<String>,
            activePlanKeys: Set<String>,
            today: Calendar,
            catchupWindowDays: Int = DEFAULT_DCA_CATCHUP_DAYS
        ): Set<String> {
            val validAlertKeys = activeAlertIds.map { alertCooldownKey(it) }.toSet()
            val validWatchKeys = activePlanKeys.map { dcaWatchSinceKey(it) }.toSet()
            val validDcaCooldownKeys = mutableSetOf<String>()
            if (activePlanKeys.isNotEmpty()) {
                val windowDays = catchupWindowDays.coerceAtLeast(0)
                for (offset in 0..windowDays) {
                    val cal = (today.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, -offset) }
                    val dayKey = formatIsoDate(cal)
                    for (planKey in activePlanKeys) {
                        validDcaCooldownKeys.add(dcaCooldownKey(planKey, dayKey))
                    }
                }
            }

            val toRemove = mutableSetOf<String>()
            for (key in existingKeys) {
                if (key == LEGACY_KEY_ALERTS_JSON ||
                    key == LEGACY_KEY_DCA_JSON ||
                    key == LEGACY_KEY_LANG ||
                    key.startsWith("notified_dca_") ||
                    key.startsWith("notified_alert_")
                ) {
                    toRemove.add(key)
                } else if (key.startsWith(COOLDOWN_ALERT_PREFIX) && key !in validAlertKeys) {
                    toRemove.add(key)
                } else if (key.startsWith(WATCH_SINCE_DCA_PREFIX) && key !in validWatchKeys) {
                    toRemove.add(key)
                } else if (key.startsWith(COOLDOWN_DCA_PREFIX) && key !in validDcaCooldownKeys) {
                    toRemove.add(key)
                }
            }
            return toRemove
        }

        /**
         * Derives a deterministic, collision-resistant positive notification ID from
         * [namespace] and [uniqueKey] using SHA-256 (30-bit space > 1 billion distinct IDs)
         * so concurrent or unread notifications never overwrite one another.
         */
        internal fun stableNotificationId(namespace: String, uniqueKey: String): Int {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest("$namespace|$uniqueKey".toByteArray(Charsets.UTF_8))
            val raw = ByteBuffer.wrap(digest, 0, 4).int and 0x3FFFFFFF
            return 10_000 + raw
        }

        internal fun buildDcaWorkConstraints(): Constraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.NOT_REQUIRED)
            .setRequiresBatteryNotLow(false)
            .build()

        internal fun buildPriceAlertWorkConstraints(): Constraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            .setRequiresBatteryNotLow(true)
            .build()

        /**
         * Reads UTF-8 text from [input] up to a hard byte cap of [maxBytes],
         * throwing [ResponseTooLargeException] before exhausting JVM heap.
         */
        @Throws(IOException::class, ResponseTooLargeException::class)
        internal fun readBoundedText(
            input: InputStream,
            maxBytes: Int = MAX_HTTP_RESPONSE_BYTES
        ): String {
            val out = ByteArrayOutputStream()
            val buf = ByteArray(8 * 1024)
            var total = 0
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                total += n
                if (total > maxBytes) {
                    throw ResponseTooLargeException(
                        "HTTP response exceeded safety cap ($maxBytes bytes)"
                    )
                }
                out.write(buf, 0, n)
            }
            return out.toString(Charsets.UTF_8.name())
        }

        /**
         * Minor-unit currency codes mapped to (majorIsoCode, minorUnitsPerMajor).
         * Mirrors Dart's PortfolioClient.minorUnitCurrencies so GBp/GBX/ZAc/ILA/USc/EUc
         * quotes are normalized accurately before comparing against alert targets.
         */
        private val MINOR_UNIT_CURRENCIES: Map<String, Pair<String, Double>> = mapOf(
            "GBp" to ("GBP" to 100.0),
            "GBX" to ("GBP" to 100.0),
            "GBx" to ("GBP" to 100.0),
            "ZAc" to ("ZAR" to 100.0),
            "ZAC" to ("ZAR" to 100.0),
            "ZAx" to ("ZAR" to 100.0),
            "ZAX" to ("ZAR" to 100.0),
            "ILA" to ("ILS" to 100.0),
            "ILa" to ("ILS" to 100.0),
            "ILX" to ("ILS" to 100.0),
            "ILx" to ("ILS" to 100.0),
            "USc" to ("USD" to 100.0),
            "USX" to ("USD" to 100.0),
            "USx" to ("USD" to 100.0),
            "EUc" to ("EUR" to 100.0),
            "EUX" to ("EUR" to 100.0),
            "EUx" to ("EUR" to 100.0),
        )

        /**
         * Resolves a currency code (potentially a minor-unit code such as GBp, GBX,
         * ZAc, ILA, USc, or EUc) into `(majorIsoUppercase, minorUnitsPerMajor)`.
         * Case-sensitive keys are checked BEFORE uppercasing so `GBp` (pence) is never
         * conflated with `GBP` (pounds).
         */
        internal fun resolveCurrencyUnit(currencyCode: String): Pair<String, Double> {
            val trimmed = currencyCode.trim()
            if (trimmed.isEmpty()) return "" to 1.0
            MINOR_UNIT_CURRENCIES[trimmed]?.let { return it }
            val upper = trimmed.uppercase(Locale.US)
            MINOR_UNIT_CURRENCIES[upper]?.let { return it }
            return upper to 1.0
        }

        /**
         * Returns the CoinGecko `vs_currencies` parameter (lowercase major ISO code)
         * for [securityCurrency] (e.g. `GBp` -> `gbp`, `USc` -> `usd`, `EUc` -> `eur`).
         */
        internal fun resolveCoinGeckoRequestCurrency(securityCurrency: String): String {
            val (major, _) = resolveCurrencyUnit(securityCurrency)
            return major.lowercase(Locale.US)
        }

        /**
         * Scales a CoinGecko spot price (always returned in major currency units) into
         * [securityCurrency] units (e.g. multiplying by 100 for `GBp`/`USc`/`EUc`).
         */
        /**
         * Collects eligible non-cooldown price alerts while preserving each alert's
         * original array index [i] as its fallback ID whenever `"id"` is absent or empty.
         */
        internal fun collectPendingAlerts(
            alerts: JSONArray,
            nowMs: Long,
            cooldownMs: Long,
            lastNotifiedLookup: (String) -> Long
        ): List<PendingAlert> {
            val out = mutableListOf<PendingAlert>()
            for (i in 0 until alerts.length()) {
                val a = alerts.optJSONObject(i) ?: continue
                val id = a.optString("id", "").ifEmpty { i.toString() }
                val ticker = a.optString("ticker", "").trim()
                val targetPrice = a.optDouble("targetPrice", Double.NaN)
                if (ticker.isEmpty() || !targetPrice.isFinite() || targetPrice <= 0.0) continue

                val lastNotified = lastNotifiedLookup(id)
                if (lastNotified > 0L && nowMs - lastNotified < cooldownMs) continue

                out.add(PendingAlert(resolvedId = id, json = a))
            }
            return out
        }

        internal fun scaleCoinGeckoPrice(majorPrice: Double?, securityCurrency: String): Double? {
            if (majorPrice == null || !majorPrice.isFinite() || majorPrice <= 0.0) return null
            val (_, divisor) = resolveCurrencyUnit(securityCurrency)
            val scaled = majorPrice * divisor
            return if (!scaled.isFinite() || scaled <= 0.0) null else scaled
        }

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

            val (yMajor, yDiv) = resolveCurrencyUnit(yRaw)
            val (sMajor, sDiv) = resolveCurrencyUnit(sRaw)
            if (yMajor != sMajor) return null
            return sDiv / yDiv
        }

        internal fun daysInMonth(year: Int, month0Based: Int): Int {
            val cal = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
                clear()
                set(Calendar.YEAR, year)
                set(Calendar.MONTH, month0Based)
                set(Calendar.DAY_OF_MONTH, 1)
            }
            return cal.getActualMaximum(Calendar.DAY_OF_MONTH)
        }

        private fun floorDivApi23(a: Int, b: Int): Int {
            var q = a / b
            if ((a xor b) < 0 && q * b != a) {
                q -= 1
            }
            return q
        }

        private fun floorModApi23(a: Int, b: Int): Int = a - floorDivApi23(a, b) * b

        private fun buildAnchoredDate(
            baseYear: Int,
            baseMonth0Based: Int,
            monthsToAdd: Int,
            anchorDay: Int,
            tz: TimeZone
        ): Calendar {
            val totalMonths = baseYear * 12 + baseMonth0Based + monthsToAdd
            val targetYear = floorDivApi23(totalMonths, 12)
            val targetMonth = floorModApi23(totalMonths, 12)
            val clampedDay = anchorDay.coerceIn(1, daysInMonth(targetYear, targetMonth))
            return Calendar.getInstance(tz).apply {
                set(targetYear, targetMonth, clampedDay, 0, 0, 0)
                set(Calendar.MILLISECOND, 0)
            }
        }

        private fun calendarDaysBetween(earlier: Calendar, later: Calendar): Long {
            val utcEarlier = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
                clear()
                set(earlier.get(Calendar.YEAR), earlier.get(Calendar.MONTH), earlier.get(Calendar.DAY_OF_MONTH))
            }
            val utcLater = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
                clear()
                set(later.get(Calendar.YEAR), later.get(Calendar.MONTH), later.get(Calendar.DAY_OF_MONTH))
            }
            return TimeUnit.MILLISECONDS.toDays(utcLater.timeInMillis - utcEarlier.timeInMillis)
        }

        /**
         * Steps forward from [startDateIso] in multiples of [intervalMonths], clamping days
         * 29–31 to each target month's true last day (e.g. Feb 28/29, Apr 30, Mar 31) rather
         * than coercing to the 28th.
         *
         * Returns the latest scheduled occurrence on or before [today] provided it falls
         * within [maxLookbackDays] of [today] (catching up missed reminders when the device
         * was offline or asleep on the due day), or `null` otherwise.
         */
        internal fun computeDueDcaDateOnOrBeforeToday(
            startDateIso: String,
            intervalMonths: Int,
            today: Calendar,
            maxLookbackDays: Int = DEFAULT_DCA_CATCHUP_DAYS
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

            val normalizedToday = (today.clone() as Calendar).apply {
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }

            val firstOccurrence = buildAnchoredDate(sy, sm, 0, rawDay, today.timeZone)
            if (firstOccurrence.after(normalizedToday)) return null

            val ty = normalizedToday.get(Calendar.YEAR)
            val tm = normalizedToday.get(Calendar.MONTH)
            val monthsDiff = (ty - sy) * 12 + (tm - sm)
            var stepIndex = monthsDiff / stepMonths
            var candidate = buildAnchoredDate(sy, sm, stepIndex * stepMonths, rawDay, today.timeZone)

            while (candidate.after(normalizedToday)) {
                stepIndex -= 1
                if (stepIndex < 0) return null
                candidate = buildAnchoredDate(sy, sm, stepIndex * stepMonths, rawDay, today.timeZone)
            }

            while (true) {
                val next = buildAnchoredDate(sy, sm, (stepIndex + 1) * stepMonths, rawDay, today.timeZone)
                if (next.after(normalizedToday)) break
                stepIndex += 1
                candidate = next
            }

            val lagDays = calendarDaysBetween(candidate, normalizedToday)
            return if (lagDays in 0..maxLookbackDays.toLong()) {
                formatIsoDate(candidate)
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
            if (price == null || !price.isFinite() || price <= 0.0 ||
                !targetPrice.isFinite() || targetPrice <= 0.0
            ) {
                return false
            }
            return if (triggerAbove) price >= targetPrice else price <= targetPrice
        }

        internal fun parseYahooQuoteMeta(body: String): Pair<Double, String?>? {
            return try {
                val json = JSONObject(body)
                val results = json.optJSONObject("chart")?.optJSONArray("result") ?: return null
                if (results.length() == 0) return null
                val meta = results.optJSONObject(0)?.optJSONObject("meta") ?: return null
                val yahooCurrency = meta.optString("currency", "").ifEmpty { null }
                val price = meta.optDouble("regularMarketPrice", Double.NaN)
                if (!price.isFinite() || price <= 0.0) null else (price to yahooCurrency)
            } catch (_: Exception) {
                null
            }
        }

        internal fun parseYahooPriceJson(body: String, securityCurrency: String): Double? {
            val (price, yahooCurrency) = parseYahooQuoteMeta(body) ?: return null
            val scale = resolveYahooCurrencyScale(yahooCurrency, securityCurrency) ?: return null
            val scaled = price * scale
            return if (!scaled.isFinite() || scaled <= 0.0) null else scaled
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
                    if (p.isFinite() && p > 0.0) out[coinId] = p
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
            val wm = WorkManager.getInstance(context.applicationContext)

            val alertsArray = try {
                JSONArray(alertsJson)
            } catch (_: Exception) {
                JSONArray()
            }
            val dcaArray = try {
                JSONArray(dcaJson)
            } catch (_: Exception) {
                JSONArray()
            }
            val hasAlerts = alertsArray.length() > 0
            val hasDca = dcaArray.length() > 0

            if (!hasAlerts && !hasDca) {
                // Wipe all encrypted payloads, legacy plaintext keys, and cooldown state
                // whenever alerts/DCA are cleared, deleted, or switched to a locked/blank state.
                prefs.edit().clear().commit()
                wm.cancelUniqueWork(WORK_NAME_ALERTS)
                wm.cancelUniqueWork(WORK_NAME_DCA)
                return
            }

            val payload = JSONObject().apply {
                put("alertsJson", alertsJson)
                put("dcaJson", dcaJson)
                put("lang", lang)
            }
            val encrypted = try {
                NativeEncryptedStore.encrypt(payload.toString(), aadContext = KEY_PAYLOAD_ENC)
            } catch (e: Exception) {
                // Fail-closed: never fall back to persisting plaintext financial alerts/DCA.
                prefs.edit().clear().commit()
                wm.cancelUniqueWork(WORK_NAME_ALERTS)
                wm.cancelUniqueWork(WORK_NAME_DCA)
                throw e
            }

            val activeAlertIds = mutableSetOf<String>()
            for (i in 0 until alertsArray.length()) {
                val item = alertsArray.optJSONObject(i) ?: continue
                val id = item.optString("id", "").ifEmpty { i.toString() }
                if (id.isNotEmpty()) activeAlertIds.add(id)
            }
            val activePlanKeys = mutableSetOf<String>()
            for (i in 0 until dcaArray.length()) {
                val item = dcaArray.optJSONObject(i) ?: continue
                val planKey = item.optString("id", "").ifEmpty { item.optString("name", "") }
                if (planKey.isNotEmpty()) activePlanKeys.add(planKey)
            }

            val todayCal = Calendar.getInstance()
            val editor = prefs.edit()
            // Scrub legacy plaintext keys AND prune stale/expired cooldown & watch-since keys
            // so SharedPreferences remains bounded over time.
            val staleKeys = stalePreferenceKeysToPrune(
                existingKeys = prefs.all.keys,
                activeAlertIds = activeAlertIds,
                activePlanKeys = activePlanKeys,
                today = todayCal
            )
            for (staleKey in staleKeys) {
                editor.remove(staleKey)
            }
            // Record first-seen watch date per DCA plan so offline catch-up triggers for
            // missed due dates after registration without spamming historical past dates.
            val todayKey = formatIsoDate(todayCal)
            for (planKey in activePlanKeys) {
                val watchKey = dcaWatchSinceKey(planKey)
                if (!prefs.contains(watchKey)) {
                    editor.putString(watchKey, todayKey)
                }
            }
            editor.putString(KEY_PAYLOAD_ENC, encrypted).commit()

            // 1. Local DCA reminders: NO network and NO battery-not-low requirements!
            if (hasDca) {
                val dcaReq = PeriodicWorkRequestBuilder<PortfolioPulseBackgroundWorker>(
                    6, TimeUnit.HOURS
                )
                    .setConstraints(buildDcaWorkConstraints())
                    .setInputData(Data.Builder().putString(KEY_WORK_MODE, MODE_DCA).build())
                    .build()
                wm.enqueueUniquePeriodicWork(
                    WORK_NAME_DCA,
                    ExistingPeriodicWorkPolicy.UPDATE,
                    dcaReq
                )
            } else {
                wm.cancelUniqueWork(WORK_NAME_DCA)
            }

            // 2. Remote price alerts: require network & battery-not-low.
            if (hasAlerts) {
                val alertsReq = PeriodicWorkRequestBuilder<PortfolioPulseBackgroundWorker>(
                    6, TimeUnit.HOURS
                )
                    .setConstraints(buildPriceAlertWorkConstraints())
                    .setInputData(Data.Builder().putString(KEY_WORK_MODE, MODE_ALERTS).build())
                    .build()
                wm.enqueueUniquePeriodicWork(
                    WORK_NAME_ALERTS,
                    ExistingPeriodicWorkPolicy.UPDATE,
                    alertsReq
                )
            } else {
                wm.cancelUniqueWork(WORK_NAME_ALERTS)
            }
        }
    }

    override fun doWork(): Result {
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val decryptResult = NativeEncryptedStore.getEncryptedStringDetailed(prefs, KEY_PAYLOAD_ENC)
        val decrypted = when (decryptResult) {
            is NativeEncryptedStore.DecryptResult.Success -> decryptResult.plaintext
            is NativeEncryptedStore.DecryptResult.TransientError -> {
                // Preserve KEY_PAYLOAD_ENC across transient Keystore lock / direct-boot;
                // scrub only legacy plaintext keys if present.
                if (prefs.contains(LEGACY_KEY_ALERTS_JSON) || prefs.contains(LEGACY_KEY_DCA_JSON)) {
                    prefs.edit()
                        .remove(LEGACY_KEY_ALERTS_JSON)
                        .remove(LEGACY_KEY_DCA_JSON)
                        .remove(LEGACY_KEY_LANG)
                        .commit()
                }
                return Result.retry()
            }
            else -> {
                // Scrub any legacy plaintext entries if present without a valid encrypted payload.
                if (prefs.contains(LEGACY_KEY_ALERTS_JSON) || prefs.contains(LEGACY_KEY_DCA_JSON)) {
                    prefs.edit()
                        .remove(LEGACY_KEY_ALERTS_JSON)
                        .remove(LEGACY_KEY_DCA_JSON)
                        .remove(LEGACY_KEY_LANG)
                        .commit()
                }
                return Result.success()
            }
        }
        val payload = try {
            JSONObject(decrypted)
        } catch (_: Exception) {
            return Result.success()
        }
        val alertsRaw = payload.optString("alertsJson", "[]")
        val dcaRaw = payload.optString("dcaJson", "[]")
        val configuredLang = payload.optString("lang", "")
        val lang = (if (configuredLang.isNotEmpty()) configuredLang else Locale.getDefault().language)
            .lowercase(Locale.US)
        val mode = inputData.getString(KEY_WORK_MODE) ?: MODE_ALL
        val nowMs = System.currentTimeMillis()
        var hadTransientNetworkError = false

        // 1. Dynamically compute & check recurring DCA reminders (works offline & catches up missed days!)
        if (mode == MODE_DCA || mode == MODE_ALL) {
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
                    val planKey = item.optString("id", "").ifEmpty { name }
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

                    if (dueDateKey != null) {
                        val watchSince = prefs.getString(dcaWatchSinceKey(planKey), null)
                        val eligibleForCatchup =
                            dueDateKey == todayKey || watchSince == null || dueDateKey >= watchSince
                        if (!eligibleForCatchup) continue

                        val cooldownKey = dcaCooldownKey(planKey, dueDateKey)
                        if (!prefs.getBoolean(cooldownKey, false)) {
                            val isToday = dueDateKey == todayKey
                            val (title, body) = when (lang) {
                                "en" -> "DCA Reminder: $name" to (
                                    if (isToday) "Scheduled today ($dueDateKey) • $amountLabel"
                                    else "Due on $dueDateKey • $amountLabel"
                                )
                                "de" -> "Sparplan-Erinnerung: $name" to (
                                    if (isToday) "Heute fällig ($dueDateKey) • $amountLabel"
                                    else "Fällig am $dueDateKey • $amountLabel"
                                )
                                else -> "Rappel DCA : $name" to (
                                    if (isToday) "Échéance prévue ($dueDateKey) • $amountLabel"
                                    else "Échéance du $dueDateKey • $amountLabel"
                                )
                            }
                            val notifId = stableNotificationId("dca_reminder", "$planKey|$dueDateKey")
                            if (postNotification(id = notifId, title = title, body = body, lang = lang)) {
                                prefs.edit().putBoolean(cooldownKey, true).commit()
                            }
                        }
                    }
                }
            } catch (_: Exception) {
                // Continue checking price alerts if running in combined mode
            }
        }

        // 2. Check price alerts over HTTPS (batched CoinGecko + deduplicated Yahoo Finance)
        if (mode == MODE_ALERTS || mode == MODE_ALL) {
            try {
                val alerts = JSONArray(alertsRaw)
                val pendingAlerts = collectPendingAlerts(
                    alerts = alerts,
                    nowMs = nowMs,
                    cooldownMs = COOLDOWN_MS,
                    lastNotifiedLookup = { id -> prefs.getLong(alertCooldownKey(id), 0L) }
                )
                val cgIdsByCurrency = mutableMapOf<String, MutableSet<String>>()

                for (pending in pendingAlerts) {
                    val a = pending.json
                    val ticker = a.optString("ticker", "").trim()
                    val feed = a.optString("feed", "YAHOO").uppercase(Locale.US)
                    if (feed == "COINGECKO") {
                        val vs = resolveCoinGeckoRequestCurrency(a.optString("currency", "EUR"))
                        if (vs.isNotEmpty()) {
                            cgIdsByCurrency.getOrPut(vs) { mutableSetOf() }
                                .add(ticker.lowercase(Locale.US))
                        }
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
                    } catch (_: ResponseTooLargeException) {
                        // Oversized payload rejected fail-closed without infinite retry
                    }
                }

                // Deduplicate identical Yahoo ticker fetches within this single worker run
                val yahooCache = YahooRunQuoteCache { normalizedTicker ->
                    fetchYahooRawQuote(normalizedTicker)
                }

                // Evaluate every pending alert using its original resolvedId (never re-indexed)
                val triggerBucket = nowMs / COOLDOWN_MS
                for (pending in pendingAlerts) {
                    val id = pending.resolvedId
                    val a = pending.json
                    val name = a.optString("name", "Titre")
                    val ticker = a.optString("ticker", "").trim()
                    val feed = a.optString("feed", "YAHOO").uppercase(Locale.US)
                    val currency = a.optString("currency", "EUR")
                    val targetPrice = a.optDouble("targetPrice", Double.NaN)
                    val triggerAbove = a.optBoolean("triggerAbove", true)

                    val price: Double? = if (feed == "COINGECKO") {
                        val vs = resolveCoinGeckoRequestCurrency(currency)
                        scaleCoinGeckoPrice(
                            cgPrices["${ticker.lowercase(Locale.US)}:$vs"],
                            currency
                        )
                    } else {
                        val quote = yahooCache.getPrice(ticker, currency)
                        if (quote.transientError) {
                            hadTransientNetworkError = true
                        }
                        quote.price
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
                        val notifId = stableNotificationId("price_alert", "$id|$triggerBucket")
                        if (postNotification(id = notifId, title = title, body = body, lang = lang)) {
                            prefs.edit().putLong(alertCooldownKey(id), nowMs).commit()
                        }
                    }
                }
            } catch (_: IOException) {
                hadTransientNetworkError = true
            } catch (_: Exception) {
                // Non-network malformed data: don't infinite-retry
            }
        }

        return if (hadTransientNetworkError) Result.retry() else Result.success()
    }

    /**
     * API 23-safe equivalent of `URLConnection.getContentLengthLong()` (added in API 24).
     */
    private fun contentLengthApi23(conn: HttpURLConnection): Long =
        conn.getHeaderField("Content-Length")?.trim()?.toLongOrNull() ?: -1L

    private fun fetchYahooRawQuote(ticker: String): YahooQuoteFetchResult {
        // Encode path segment properly (%20 instead of +)
        val enc = URLEncoder.encode(ticker, "UTF-8").replace("+", "%20")
        val url = URL("https://query1.finance.yahoo.com/v8/finance/chart/$enc?range=5d&interval=1d")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 8000
            readTimeout = 8000
            requestMethod = "GET"
            setRequestProperty("User-Agent", "PortfolioPulse/1.13.0")
        }
        return try {
            val code = conn.responseCode
            if (code == 429 || code >= 500) {
                return YahooQuoteFetchResult.TransientError
            }
            if (code != 200) return YahooQuoteFetchResult.NoQuote
            if (contentLengthApi23(conn) > MAX_HTTP_RESPONSE_BYTES) {
                return YahooQuoteFetchResult.NoQuote
            }
            val body = conn.inputStream.use { readBoundedText(it, MAX_HTTP_RESPONSE_BYTES) }
            val parsed = parseYahooQuoteMeta(body) ?: return YahooQuoteFetchResult.NoQuote
            YahooQuoteFetchResult.Success(rawPrice = parsed.first, yahooCurrency = parsed.second)
        } catch (_: IOException) {
            YahooQuoteFetchResult.TransientError
        } catch (_: ResponseTooLargeException) {
            YahooQuoteFetchResult.NoQuote
        } finally {
            conn.disconnect()
        }
    }

    @Throws(IOException::class, ResponseTooLargeException::class)
    private fun fetchCoinGeckoBatch(coinIds: List<String>, vsCurrency: String): Map<String, Double> {
        if (coinIds.isEmpty()) return emptyMap()
        val idsParam = coinIds.joinToString(",") { URLEncoder.encode(it, "UTF-8") }
        val vsParam = URLEncoder.encode(vsCurrency, "UTF-8")
        val url = URL("https://api.coingecko.com/api/v3/simple/price?ids=$idsParam&vs_currencies=$vsParam")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 8000
            readTimeout = 8000
            requestMethod = "GET"
            setRequestProperty("User-Agent", "PortfolioPulse/1.13.0")
        }
        return try {
            val code = conn.responseCode
            if (code == 429 || code >= 500) {
                throw IOException("Transient CoinGecko HTTP $code")
            }
            if (code != 200) return emptyMap()
            if (contentLengthApi23(conn) > MAX_HTTP_RESPONSE_BYTES) {
                throw ResponseTooLargeException("CoinGecko response exceeded safety cap")
            }
            val body = conn.inputStream.use { readBoundedText(it, MAX_HTTP_RESPONSE_BYTES) }
            parseCoinGeckoBatchJson(body, coinIds, vsCurrency)
        } finally {
            conn.disconnect()
        }
    }

    private fun postNotification(id: Int, title: String, body: String, lang: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                applicationContext,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) return false
        }
        val manager = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        PortfolioPulseNotifications.ensurePrivateChannel(manager, lang)
        val notification = PortfolioPulseNotifications.buildPrivateNotification(
            context = applicationContext,
            id = id,
            title = title,
            body = body,
            lang = lang
        )
        manager.notify(id, notification)
        return true
    }
}
