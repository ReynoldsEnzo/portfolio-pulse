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
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject

/**
 * Guards exported [PortfolioPulseWidgetProvider] broadcast handling against
 * spoofed custom actions, forged widget IDs, and rapid broadcast DoS loops.
 */
internal class WidgetBroadcastGuard(
    private val minUpdateIntervalMs: Long = 2_000L
) {
    companion object {
        private val ALLOWED_ACTIONS = setOf(
            AppWidgetManager.ACTION_APPWIDGET_UPDATE,
            AppWidgetManager.ACTION_APPWIDGET_DELETED,
            AppWidgetManager.ACTION_APPWIDGET_ENABLED,
            AppWidgetManager.ACTION_APPWIDGET_DISABLED,
            AppWidgetManager.ACTION_APPWIDGET_OPTIONS_CHANGED,
            AppWidgetManager.ACTION_APPWIDGET_RESTORED
        )
    }

    private val lastExternalUpdateByWidgetId = HashMap<Int, Long>()

    fun isAllowedAction(action: String?): Boolean = action != null && action in ALLOWED_ACTIONS

    fun filterValidWidgetIds(requestedIds: IntArray?, registeredIds: IntArray): IntArray {
        if (registeredIds.isEmpty()) return IntArray(0)
        if (requestedIds == null || requestedIds.isEmpty()) return IntArray(0)
        val registeredSet = registeredIds.toSet()
        val seen = LinkedHashSet<Int>()
        for (id in requestedIds) {
            if (id in registeredSet) {
                seen.add(id)
            }
        }
        return seen.toIntArray()
    }

    /**
     * Filters [validIds] to only those widget IDs whose per-widget cooldown window
     * has elapsed, pruning stale IDs not in [registeredIds]. Newly added widget IDs
     * are always allowed immediately so initial binding/configuration is never dropped.
     */
    @Synchronized
    fun filterUnthrottledWidgetIds(
        validIds: IntArray,
        registeredIds: IntArray,
        nowMs: Long
    ): IntArray {
        val registeredSet = registeredIds.toSet()
        lastExternalUpdateByWidgetId.keys.retainAll(registeredSet)
        if (validIds.isEmpty()) return IntArray(0)

        val allowed = ArrayList<Int>(validIds.size)
        for (id in validIds) {
            val lastMs = lastExternalUpdateByWidgetId[id]
            if (lastMs != null && nowMs >= lastMs && (nowMs - lastMs) < minUpdateIntervalMs) {
                continue
            }
            lastExternalUpdateByWidgetId[id] = nowMs
            allowed.add(id)
        }
        return allowed.toIntArray()
    }
}

internal data class WidgetReadAction(
    val payload: JSONObject?,
    val showLockedPlaceholder: Boolean,
    val shouldRemoveEncryptedPayload: Boolean,
    val legacyKeysToScrub: Set<String>
)

class PortfolioPulseWidgetProvider : AppWidgetProvider() {
    companion object {
        const val PREFS_NAME = "portfolio_pulse_widget_prefs"
        const val KEY_PAYLOAD_ENC = "widget_payload_enc_v1"

        internal const val WIDGET_LAUNCH_INTENT_FLAGS =
            Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP

        private const val DEFAULT_NAME = "Portfolio Pulse"
        private const val DEFAULT_WEALTH = "—"
        private const val LOCKED_WEALTH = "•••"
        private const val LOCKED_BADGE = "🔒"

        private val broadcastGuard = WidgetBroadcastGuard(minUpdateIntervalMs = 2_000L)

        internal fun resolveReadAction(
            hasEncryptedPayload: Boolean,
            decryptResult: NativeEncryptedStore.DecryptResult,
            existingKeys: Set<String>
        ): WidgetReadAction {
            val legacyKeys = existingKeys.filter { it != KEY_PAYLOAD_ENC }.toSet()
            return when (decryptResult) {
                is NativeEncryptedStore.DecryptResult.Success -> {
                    val parsed = try {
                        JSONObject(decryptResult.plaintext)
                    } catch (_: Exception) {
                        null
                    }
                    WidgetReadAction(
                        payload = parsed,
                        showLockedPlaceholder = false,
                        shouldRemoveEncryptedPayload = false,
                        legacyKeysToScrub = legacyKeys
                    )
                }
                is NativeEncryptedStore.DecryptResult.NotFound -> WidgetReadAction(
                    payload = null,
                    showLockedPlaceholder = false,
                    shouldRemoveEncryptedPayload = false,
                    legacyKeysToScrub = legacyKeys
                )
                // Preserve KEY_PAYLOAD_ENC on transient Keystore errors (direct-boot /
                // locked device / temporary crypto failure) and show locked placeholder.
                is NativeEncryptedStore.DecryptResult.TransientError,
                is NativeEncryptedStore.DecryptResult.KeyInvalidated,
                is NativeEncryptedStore.DecryptResult.CorruptedCiphertext -> WidgetReadAction(
                    payload = null,
                    showLockedPlaceholder = hasEncryptedPayload,
                    shouldRemoveEncryptedPayload = false,
                    legacyKeysToScrub = legacyKeys
                )
            }
        }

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
                // Encrypt entire widget payload via Android Keystore AES-256-GCM (with AAD)
                // and clear all legacy plaintext keys in the same transaction.
                NativeEncryptedStore.putEncryptedString(
                    prefs = prefs,
                    key = KEY_PAYLOAD_ENC,
                    plaintext = payload.toString(),
                    clearAllOtherKeys = true,
                    synchronous = true
                )
            } catch (e: Exception) {
                // Fail-closed: never fall back to writing plaintext net worth/sparklines,
                // and scrub any stray legacy plaintext keys without wiping KEY_PAYLOAD_ENC.
                val legacyKeys = prefs.all.keys.filter { it != KEY_PAYLOAD_ENC }
                if (legacyKeys.isNotEmpty()) {
                    val editor = prefs.edit()
                    for (k in legacyKeys) editor.remove(k)
                    editor.commit()
                }
                throw e
            }
            broadcastWidgetUpdate(context)
        }

        fun clearWidgetState(context: Context) {
            NativeEncryptedStore.clearPrefs(context, PREFS_NAME, synchronous = true)
            broadcastWidgetUpdate(context)
        }

        /**
         * Refreshes all active home-screen widgets directly in-process via [AppWidgetManager]
         * instead of bouncing through the exported broadcast receiver (immune to external
         * broadcast throttling and spoofing).
         */
        fun broadcastWidgetUpdate(context: Context) {
            val appCtx = context.applicationContext
            val manager = AppWidgetManager.getInstance(appCtx)
            val ids = manager.getAppWidgetIds(
                ComponentName(appCtx, PortfolioPulseWidgetProvider::class.java)
            )
            if (ids.isEmpty()) return
            updateWidgets(appCtx, manager, ids)
        }

        internal fun updateWidgets(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetIds: IntArray
        ) {
            if (appWidgetIds.isEmpty()) return
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val hasEncryptedPayload = prefs.contains(KEY_PAYLOAD_ENC)
            val decryptResult = NativeEncryptedStore.getEncryptedStringDetailed(prefs, KEY_PAYLOAD_ENC)
            val action = resolveReadAction(
                hasEncryptedPayload = hasEncryptedPayload,
                decryptResult = decryptResult,
                existingKeys = prefs.all.keys
            )

            // Scrub only legacy plaintext keys; never wipe KEY_PAYLOAD_ENC on transient Keystore errors.
            if (action.legacyKeysToScrub.isNotEmpty() || action.shouldRemoveEncryptedPayload) {
                val editor = prefs.edit()
                for (legacyKey in action.legacyKeysToScrub) {
                    editor.remove(legacyKey)
                }
                if (action.shouldRemoveEncryptedPayload) {
                    editor.remove(KEY_PAYLOAD_ENC)
                }
                editor.apply()
            }

            val payload = action.payload
            val name = payload?.optString("name", DEFAULT_NAME)?.ifEmpty { DEFAULT_NAME } ?: DEFAULT_NAME
            val wealth = if (action.showLockedPlaceholder) {
                LOCKED_WEALTH
            } else {
                payload?.optString("wealth", DEFAULT_WEALTH)?.ifEmpty { DEFAULT_WEALTH } ?: DEFAULT_WEALTH
            }
            val perf = if (action.showLockedPlaceholder) "" else (payload?.optString("perf", "") ?: "")
            val daily = if (action.showLockedPlaceholder) "" else (payload?.optString("daily", "") ?: "")
            val updated = if (action.showLockedPlaceholder) {
                LOCKED_BADGE
            } else {
                payload?.optString("updated", "") ?: ""
            }
            val sparkRaw = if (action.showLockedPlaceholder) "" else (payload?.optString("sparkline", "") ?: "")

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
            val gainColor = Color.parseColor("#3FB683")
            val lossColor = Color.parseColor("#E06C65")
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

                val launchIntent = Intent(context, MainActivity::class.java).apply {
                    flags = WIDGET_LAUNCH_INTENT_FLAGS
                }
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

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        if (!broadcastGuard.isAllowedAction(action)) {
            return
        }
        if (action == AppWidgetManager.ACTION_APPWIDGET_UPDATE) {
            val appCtx = context.applicationContext
            val manager = AppWidgetManager.getInstance(appCtx)
            val registeredIds = manager.getAppWidgetIds(
                ComponentName(appCtx, PortfolioPulseWidgetProvider::class.java)
            )
            val requestedIds = intent.getIntArrayExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS)
            val validIds = broadcastGuard.filterValidWidgetIds(requestedIds, registeredIds)
            val unthrottledIds = broadcastGuard.filterUnthrottledWidgetIds(
                validIds = validIds,
                registeredIds = registeredIds,
                nowMs = SystemClock.elapsedRealtime()
            )
            if (unthrottledIds.isEmpty()) {
                return
            }
            updateWidgets(appCtx, manager, unthrottledIds)
            return
        }
        super.onReceive(context, intent)
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        updateWidgets(context.applicationContext, appWidgetManager, appWidgetIds)
    }
}
