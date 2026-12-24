package com.portfoliopulse.portfolio_pulse

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.Executors
import kotlin.math.sqrt

class MainActivity : FlutterFragmentActivity(), SensorEventListener {
    companion object {
        private const val CHANNEL = "com.portfoliopulse/native"
        private const val NOTIF_CHANNEL_ID = "portfolio_pulse_alerts"
        private const val REQ_POST_NOTIFICATIONS = 2001
        private const val REQ_OPEN_SAF_DOCUMENT = 2002
        private const val SHAKE_THRESHOLD_G = 2.35
        private const val SHAKE_DEBOUNCE_MS = 1200L
        private const val MAX_SAF_FILE_BYTES = 100 * 1024 * 1024 // 100 MB OOM safety cap
    }

    private var methodChannel: MethodChannel? = null
    private var sensorManager: SensorManager? = null
    private var accelerometer: Sensor? = null
    private var shakeDetectorEnabled = false
    private var lastShakeTimestamp = 0L
    private var pdfBoxInitialized = false
    private var pendingSafResult: MethodChannel.Result? = null
    private val bgExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        accelerometer = sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel

        channel.setMethodCallHandler { call, result ->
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
                "setShakeDetectorEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    shakeDetectorEnabled = enabled
                    updateShakeRegistration()
                    result.success(true)
                }
                "updateHomeWidget" -> {
                    val name = call.argument<String>("name") ?: "Portfolio Pulse"
                    val wealth = call.argument<String>("wealth") ?: "—"
                    val perf = call.argument<String>("perf") ?: ""
                    val daily = call.argument<String>("daily") ?: ""
                    val updated = call.argument<String>("updated") ?: ""
                    val sparkline = call.argument<String>("sparkline") ?: ""
                    val discreet = call.argument<Boolean>("discreet") ?: false
                    val perfNegative = call.argument<Boolean>("perfNegative")
                    val dailyNegative = call.argument<Boolean>("dailyNegative")

                    val prefs = getSharedPreferences(PortfolioPulseWidgetProvider.PREFS_NAME, Context.MODE_PRIVATE)
                    val editor = prefs.edit()
                        .putString("widget_name", name)
                        .putString("widget_wealth", wealth)
                        .putString("widget_perf", perf)
                        .putString("widget_daily", daily)
                        .putString("widget_updated", updated)
                        .putString("widget_sparkline", sparkline)
                        .putBoolean("widget_discreet", discreet)
                    if (perfNegative != null) {
                        editor.putBoolean("widget_perf_negative", perfNegative)
                    }
                    if (dailyNegative != null) {
                        editor.putBoolean("widget_daily_negative", dailyNegative)
                    }
                    editor.apply()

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
                "getDeviceAbi" -> {
                    val primaryAbi = Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a"
                    result.success(primaryAbi)
                }
                "getAppVersion" -> {
                    try {
                        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }
                        result.success(pkgInfo.versionName)
                    } catch (e: Exception) {
                        result.success(null)
                    }
                }
                "extractPdfText" -> {
                    val pdfBytes = call.argument<ByteArray>("bytes")
                    if (pdfBytes == null || pdfBytes.isEmpty()) {
                        result.error("INVALID_ARG", "Missing PDF bytes", null)
                    } else {
                        bgExecutor.execute {
                            try {
                                if (!pdfBoxInitialized) {
                                    PDFBoxResourceLoader.init(applicationContext)
                                    pdfBoxInitialized = true
                                }
                                val text = PDDocument.load(ByteArrayInputStream(pdfBytes)).use { doc ->
                                    PDFTextStripper().getText(doc)
                                }
                                runOnUiThread { result.success(text) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("PDF_ERROR", e.message, null) }
                            }
                        }
                    }
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("INVALID_ARG", "Missing APK path", null)
                    } else {
                        try {
                            installApkFile(path)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    }
                }
                "openSafDocument" -> {
                    pendingSafResult?.success(null)
                    pendingSafResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    @Suppress("DEPRECATION")
                    startActivityForResult(intent, REQ_OPEN_SAF_DOCUMENT)
                }
                "readSafUri" -> {
                    val uriStr = call.argument<String>("uri")
                    if (uriStr == null) {
                        result.success(null)
                    } else {
                        bgExecutor.execute {
                            try {
                                val bytes = contentResolver.openInputStream(Uri.parse(uriStr))?.use {
                                    readBoundedBytes(it, MAX_SAF_FILE_BYTES)
                                }
                                runOnUiThread { result.success(bytes) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("SAF_READ_ERROR", e.message ?: "SAF read failed", null) }
                            }
                        }
                    }
                }
                "writeSafUri" -> {
                    val uriStr = call.argument<String>("uri")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (uriStr == null || bytes == null) {
                        result.error("INVALID_ARG", "Missing SAF URI or bytes", null)
                    } else {
                        bgExecutor.execute {
                            try {
                                writeSafDocumentBytes(Uri.parse(uriStr), bytes)
                                runOnUiThread { result.success(true) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("SAF_WRITE_ERROR", e.message ?: "SAF write failed", null) }
                            }
                        }
                    }
                }
                "scheduleBackgroundAlerts" -> {
                    val alertsJson = call.argument<String>("alertsJson") ?: "[]"
                    val dcaJson = call.argument<String>("dcaJson") ?: "[]"
                    val lang = call.argument<String>("lang") ?: ""
                    try {
                        PortfolioPulseBackgroundWorker.scheduleOrCancel(
                            applicationContext,
                            alertsJson,
                            dcaJson,
                            lang
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("WORKMANAGER_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        updateShakeRegistration()
    }

    override fun onPause() {
        sensorManager?.unregisterListener(this)
        super.onPause()
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_OPEN_SAF_DOCUMENT) {
            val cb = pendingSafResult
            pendingSafResult = null
            if (cb == null) return
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (uri == null) {
                cb.success(null)
                return
            }
            try {
                val flags = (data?.flags ?: 0) and
                    (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                contentResolver.takePersistableUriPermission(
                    uri,
                    if (flags != 0) flags else (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                )
            } catch (_: Exception) {
                // Some providers only grant read permission; fall back gracefully
            }
            bgExecutor.execute {
                try {
                    var displayName = "portfolio.portfolio"
                    contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                        if (c.moveToFirst()) {
                            val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            if (idx >= 0) displayName = c.getString(idx) ?: displayName
                        }
                    }
                    val bytes = contentResolver.openInputStream(uri)?.use {
                        readBoundedBytes(it, MAX_SAF_FILE_BYTES)
                    }
                    runOnUiThread {
                        if (bytes != null) {
                            cb.success(mapOf("uri" to uri.toString(), "name" to displayName, "bytes" to bytes))
                        } else {
                            cb.success(null)
                        }
                    }
                } catch (e: Exception) {
                    runOnUiThread { cb.error("SAF_ERROR", e.message, null) }
                }
            }
        }
    }

    override fun onDestroy() {
        sensorManager?.unregisterListener(this)
        // Use graceful shutdown() instead of shutdownNow() so any active SAF
        // write finishes cleanly rather than being interrupted mid-stream.
        bgExecutor.shutdown()
        super.onDestroy()
    }

    private fun updateShakeRegistration() {
        val sm = sensorManager ?: return
        val acc = accelerometer ?: return
        sm.unregisterListener(this)
        if (shakeDetectorEnabled) {
            sm.registerListener(this, acc, SensorManager.SENSOR_DELAY_UI)
        }
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (!shakeDetectorEnabled || event == null || event.sensor.type != Sensor.TYPE_ACCELEROMETER) return
        val gx = event.values[0] / SensorManager.GRAVITY_EARTH
        val gy = event.values[1] / SensorManager.GRAVITY_EARTH
        val gz = event.values[2] / SensorManager.GRAVITY_EARTH
        val gForce = sqrt((gx * gx + gy * gy + gz * gz).toDouble())
        if (gForce > SHAKE_THRESHOLD_G) {
            val now = System.currentTimeMillis()
            if (now - lastShakeTimestamp > SHAKE_DEBOUNCE_MS) {
                lastShakeTimestamp = now
                runOnUiThread {
                    methodChannel?.invokeMethod("onShake", null)
                }
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private fun showNotification(id: Int, title: String, body: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQ_POST_NOTIFICATIONS
                )
                return
            }
        }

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
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            id,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(this, NOTIF_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(contentIntent)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .build()
        manager.notify(id, notification)
    }

    private fun readBoundedBytes(input: InputStream, maxBytes: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(64 * 1024)
        var total = 0
        while (true) {
            val n = input.read(buf)
            if (n < 0) break
            total += n
            if (total > maxBytes) {
                throw IOException("Fichier SAF trop volumineux (> ${maxBytes / (1024 * 1024)} Mo).")
            }
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    private fun writeSafDocumentBytes(uri: Uri, bytes: ByteArray) {
        try {
            val out = contentResolver.openOutputStream(uri, "wt")
            if (out != null) {
                out.use {
                    it.write(bytes)
                    it.flush()
                }
                return
            }
        } catch (_: Exception) {
            // Some SAF providers (Nextcloud, OneDrive, Google Drive) reject mode "wt";
            // fall back to ParcelFileDescriptor("w") with explicit channel truncation.
        }
        val pfd = contentResolver.openFileDescriptor(uri, "w")
            ?: throw IOException("Impossible d'ouvrir le document SAF en écriture.")
        pfd.use { descriptor ->
            FileOutputStream(descriptor.fileDescriptor).use { fos ->
                // Some cloud DocumentsProviders (Drive, Nextcloud streaming) return
                // a non-seekable pipe/socket descriptor where truncate() throws ESPIPE.
                try {
                    fos.channel.truncate(0)
                } catch (_: IOException) {
                    // Non-seekable descriptor: proceed directly with sequential write.
                }
                fos.write(bytes)
                fos.flush()
                try {
                    fos.fd.sync()
                } catch (_: IOException) {
                    // Ignore sync() failure on pipe/socket-backed descriptors.
                }
            }
        }
    }

    private fun installApkFile(filePath: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(settingsIntent)
            throw IllegalStateException("Autorisez l'installation depuis cette source dans les paramètres Android, puis réessayez.")
        }

        val updatesDir = File(cacheDir, "apk_updates").canonicalFile
        val file = File(filePath).canonicalFile
        val updatesPrefix = updatesDir.path.trimEnd(File.separatorChar) + File.separator
        if (!file.path.startsWith(updatesPrefix) ||
            !file.isFile ||
            !file.name.lowercase().endsWith(".apk")
        ) {
            throw SecurityException("Chemin APK non autorisé.")
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
