package com.portfoliopulse.portfolio_pulse

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import java.util.Locale

/**
 * Shared privacy-preserving notification builder for both foreground/local alerts
 * ([MainActivity]) and WorkManager background alerts ([PortfolioPulseBackgroundWorker]).
 *
 * Always marks notifications [NotificationCompat.VISIBILITY_PRIVATE] and attaches a
 * redacted [NotificationCompat.Builder.setPublicVersion] so exact DCA amounts,
 * plan names, tickers, and target prices are never broadcast on the lock screen.
 */
object PortfolioPulseNotifications {
    const val CHANNEL_ID = "portfolio_pulse_alerts"

    internal fun channelName(lang: String): String {
        return when (lang.lowercase(Locale.US)) {
            "fr" -> "Alertes Portfolio Pulse"
            "de" -> "Portfolio Pulse Benachrichtigungen"
            else -> "Portfolio Pulse Alerts"
        }
    }

    internal fun channelDescription(lang: String): String {
        return when (lang.lowercase(Locale.US)) {
            "fr" -> "Alertes de cours, rappels DCA et dividendes"
            "de" -> "Kursalarme, Sparplan-Erinnerungen und Dividenden"
            else -> "Price alerts, DCA reminders and dividends"
        }
    }

    internal fun redactedLockScreenText(lang: String): String {
        return when (lang.lowercase(Locale.US)) {
            "fr" -> "Nouvelle alerte de portefeuille"
            "de" -> "Neue Portfolio-Benachrichtigung"
            else -> "New portfolio alert"
        }
    }

    fun ensurePrivateChannel(
        manager: NotificationManager,
        lang: String = Locale.getDefault().language
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                channelName(lang),
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = channelDescription(lang)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            }
            manager.createNotificationChannel(channel)
        }
    }

    fun buildPrivateNotification(
        context: Context,
        id: Int,
        title: String,
        body: String,
        lang: String = Locale.getDefault().language
    ): Notification {
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            id,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val publicVersion = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Portfolio Pulse")
            .setContentText(redactedLockScreenText(lang))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .build()

        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(contentIntent)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setAutoCancel(true)
            .build()
    }
}
