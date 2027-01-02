package com.portfoliopulse.portfolio_pulse

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.provider.Settings
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.view.WindowManager
import androidx.core.app.ActivityCompat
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
import java.io.Writer
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.math.sqrt

/**
 * Character-bounded [Writer] used during PDF text extraction so malicious or
 * decompression-bomb PDFs cannot exhaust JVM heap.
 */
internal class BoundedStringWriter(private val maxChars: Int) : Writer() {
    private val sb = StringBuilder()

    override fun write(cbuf: CharArray, off: Int, len: Int) {
        if (len <= 0) return
        if (sb.length + len > maxChars) {
            throw IOException("PDF text exceeds safety cap ($maxChars characters).")
        }
        sb.append(cbuf, off, len)
    }

    override fun flush() {}
    override fun close() {}

    override fun toString(): String = sb.toString()
}

internal object PdfExtractionLimits {
    const val MAX_PDF_BYTES = 25 * 1024 * 1024 // 25 MB raw input cap
    const val MAX_PDF_PAGES = 100              // 100-page safety cap
    const val MAX_PDF_TEXT_CHARS = 1_000_000   // 1M char extracted text cap

    fun validateInputSize(bytes: ByteArray) {
        if (bytes.size > MAX_PDF_BYTES) {
            throw IOException("PDF exceeds maximum size limit (${MAX_PDF_BYTES / (1024 * 1024)} MB).")
        }
    }

    fun validatePageCount(pageCount: Int) {
        if (pageCount > MAX_PDF_PAGES) {
            throw IOException("PDF exceeds maximum page limit ($MAX_PDF_PAGES pages).")
        }
    }
}

internal object ColdStartFlagSecurePolicy {
    const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
    const val KEY_SCREENSHOT_PROTECTION = "flutter.app_screenshot_protection"

    /**
     * Resolves whether `FLAG_SECURE` must be applied during cold start from
     * persisted Flutter `SharedPreferences` (fail-closed default: `true`).
     */
    fun shouldEnable(persistedPreference: Boolean?): Boolean =
        persistedPreference ?: true
}

internal object SafTruncationPolicy {
    /**
     * Returns `true` ONLY when a `truncate(0)` failure is confirmed to come from a
     * non-seekable streaming pipe/socket descriptor (never a regular file where skipping
     * truncation would leave trailing stale bytes and corrupt ZIP/AES-CBC payloads).
     */
    fun canSkipTruncateOnNonSeekableStream(
        isConfirmedPipeOrSocket: Boolean,
        statSize: Long,
        isEspipeErrno: Boolean
    ): Boolean {
        if (isConfirmedPipeOrSocket) return true
        return statSize < 0L && isEspipeErrno
    }
}

/**
 * Ensures [ParcelFileDescriptor.closeWithError] is invoked on any write/flush/sync failure
 * (and clean [ParcelFileDescriptor.close] ONLY on full success) so remote DocumentProviders
 * do not commit truncated or corrupted files.
 */
internal object SafDescriptorCloser {
    inline fun useWithErrorPropagation(
        onWrite: () -> Unit,
        onClose: () -> Unit,
        onCloseWithError: (String) -> Unit
    ) {
        var failed = false
        try {
            onWrite()
        } catch (t: Throwable) {
            failed = true
            try {
                onCloseWithError(t.message ?: "SAF write failed")
            } catch (_: Throwable) {
                try {
                    onClose()
                } catch (_: Throwable) {}
            }
            throw t
        } finally {
            if (!failed) {
                onClose()
            }
        }
    }
}

/**
 * Single-slot pending callback tracker that guarantees every pending callback
 * is cleared before invocation and can never be replied to twice.
 */
internal class PendingCallbackSlot<T> {
    private var pending: ((T) -> Unit)? = null

    fun hasPending(): Boolean = pending != null

    fun assign(callback: (T) -> Unit, onSuperseded: ((T) -> Unit) -> Unit) {
        val prev = pending
        pending = null
        if (prev != null) {
            onSuperseded(prev)
        }
        pending = callback
    }

    fun take(): ((T) -> Unit)? {
        val cb = pending
        pending = null
        return cb
    }
}

/**
 * Routes `onRequestPermissionsResult` callbacks strictly for [explicitRequestCode],
 * ignoring unrelated request codes and resolving `POST_NOTIFICATIONS` by array index.
 */
internal class NotificationPermissionRouter(private val explicitRequestCode: Int) {
    private val slot = PendingCallbackSlot<Boolean>()

    fun hasPending(): Boolean = slot.hasPending()

    fun setPending(callback: (Boolean) -> Unit) {
        slot.assign(callback) { prev -> prev(false) }
    }

    fun cancelPending(): ((Boolean) -> Unit)? = slot.take()

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ): Boolean {
        if (requestCode != explicitRequestCode) {
            return false
        }
        val cb = slot.take() ?: return true
        val permIndex = permissions.indexOf(Manifest.permission.POST_NOTIFICATIONS)
        val granted = permIndex >= 0 &&
            permIndex < grantResults.size &&
            grantResults[permIndex] == PackageManager.PERMISSION_GRANTED
        cb(granted)
        return true
    }
}

class MainActivity : FlutterFragmentActivity(), SensorEventListener {
    companion object {
        private const val CHANNEL = "com.portfoliopulse/native"
        private const val REQ_POST_NOTIFICATIONS_EXPLICIT = 2001
        private const val REQ_OPEN_SAF_DOCUMENT = 2002
        private const val REQ_POST_NOTIFICATIONS_BACKGROUND = 2003
        private const val REQ_POST_NOTIFICATIONS_LOCAL = 2004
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
    @Volatile
    private var flagSecureExplicitlySet = false
    private val pendingSafResultSlot = PendingCallbackSlot<Any?>()
    private var pendingSafChannelResult: MethodChannel.Result? = null
    private val notificationPermissionRouter =
        NotificationPermissionRouter(REQ_POST_NOTIFICATIONS_EXPLICIT)
    private val safExecutor = Executors.newSingleThreadExecutor()
    private val pdfExecutor = Executors.newSingleThreadExecutor()
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Fail-closed immediately before first frame with zero main-thread disk I/O;
        // then reconcile persisted SharedPreferences off the UI thread.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val appCtx = applicationContext
        submitSafe(ioExecutor, onRejected = {}) {
            val flutterPrefs = appCtx.getSharedPreferences(
                ColdStartFlagSecurePolicy.FLUTTER_PREFS_NAME,
                Context.MODE_PRIVATE
            )
            val persisted = if (flutterPrefs.contains(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION)) {
                flutterPrefs.getBoolean(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION, true)
            } else {
                null
            }
            if (!ColdStartFlagSecurePolicy.shouldEnable(persisted)) {
                runOnUiThread {
                    if (!isDestroyed && !flagSecureExplicitlySet) {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                }
            }
        }
    }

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
                    flagSecureExplicitlySet = true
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
                    val appCtx = applicationContext

                    submitSafe(
                        ioExecutor,
                        onRejected = { result.error("ACTIVITY_DESTROYED", "Activity is shutting down.", null) }
                    ) {
                        try {
                            PortfolioPulseWidgetProvider.saveWidgetState(
                                context = appCtx,
                                name = name,
                                wealth = wealth,
                                perf = perf,
                                daily = daily,
                                updated = updated,
                                sparkline = sparkline,
                                discreet = discreet,
                                perfNegative = perfNegative,
                                dailyNegative = dailyNegative
                            )
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("WIDGET_ERROR", e.message ?: "Widget update failed", null)
                            }
                        }
                    }
                }
                "clearHomeWidget" -> {
                    val appCtx = applicationContext
                    submitSafe(
                        ioExecutor,
                        onRejected = { result.error("ACTIVITY_DESTROYED", "Activity is shutting down.", null) }
                    ) {
                        try {
                            PortfolioPulseWidgetProvider.clearWidgetState(appCtx)
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("WIDGET_ERROR", e.message ?: "Widget clear failed", null)
                            }
                        }
                    }
                }
                "showLocalNotification" -> {
                    val title = call.argument<String>("title") ?: "Portfolio Pulse"
                    val body = call.argument<String>("body") ?: ""
                    val id = call.argument<Int>("id") ?: 1001
                    val lang = call.argument<String>("lang") ?: ""
                    val posted = showNotification(id, title, body, lang)
                    result.success(posted)
                }
                "hasNotificationPermission" -> {
                    result.success(hasNotificationPermission())
                }
                "requestNotificationPermission" -> {
                    if (hasNotificationPermission()) {
                        result.success(true)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        notificationPermissionRouter.setPending { granted ->
                            result.success(granted)
                        }
                        try {
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                REQ_POST_NOTIFICATIONS_EXPLICIT
                            )
                        } catch (e: Exception) {
                            notificationPermissionRouter.cancelPending()
                            result.error(
                                "PERMISSION_ERROR",
                                e.message ?: "Notification permission request failed",
                                null
                            )
                        }
                    } else {
                        result.success(true)
                    }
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
                    } else if (pdfBytes.size > PdfExtractionLimits.MAX_PDF_BYTES) {
                        result.error(
                            "PDF_TOO_LARGE",
                            "PDF exceeds maximum size limit (${PdfExtractionLimits.MAX_PDF_BYTES / (1024 * 1024)} MB).",
                            null
                        )
                    } else {
                        submitSafe(
                            pdfExecutor,
                            onRejected = { result.error("ACTIVITY_DESTROYED", "Activity is shutting down.", null) }
                        ) {
                            try {
                                PdfExtractionLimits.validateInputSize(pdfBytes)
                                if (!pdfBoxInitialized) {
                                    PDFBoxResourceLoader.init(applicationContext)
                                    pdfBoxInitialized = true
                                }
                                val text = PDDocument.load(ByteArrayInputStream(pdfBytes)).use { doc ->
                                    PdfExtractionLimits.validatePageCount(doc.numberOfPages)
                                    val writer = BoundedStringWriter(PdfExtractionLimits.MAX_PDF_TEXT_CHARS)
                                    val stripper = PDFTextStripper().apply {
                                        startPage = 1
                                        endPage = doc.numberOfPages
                                    }
                                    stripper.writeText(doc, writer)
                                    writer.toString()
                                }
                                runOnUiThread { result.success(text) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("PDF_ERROR", e.message, null) }
                            }
                        }
                    }
                }
                "verifyApkMatchesInstalledSignature" -> {
                    val path = call.argument<String>("path")
                    val expectedCertSha256 = call.argument<String>("expectedCertSha256")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARG", "Missing APK path", null)
                    } else {
                        val appCtx = applicationContext
                        submitSafe(
                            ioExecutor,
                            onRejected = {
                                result.error("ACTIVITY_DESTROYED", "Activity is shutting down.", null)
                            }
                        ) {
                            try {
                                val matches = ApkSignatureVerifier.verifyApkMatchesInstalled(
                                    context = appCtx,
                                    apkPath = path,
                                    expectedCertSha256 = expectedCertSha256
                                )
                                runOnUiThread { result.success(matches) }
                            } catch (e: SecurityException) {
                                runOnUiThread {
                                    result.error(
                                        "INVALID_APK_PATH",
                                        e.message ?: "Unauthorized APK path",
                                        null
                                    )
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "SIGNATURE_VERIFY_ERROR",
                                        e.message ?: "APK signature verification failed",
                                        null
                                    )
                                }
                            }
                        }
                    }
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    val expectedCertSha256 = call.argument<String>("expectedCertSha256")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARG", "Missing APK path", null)
                    } else {
                        val appCtx = applicationContext
                        submitSafe(
                            ioExecutor,
                            onRejected = {
                                result.error("ACTIVITY_DESTROYED", "Activity is shutting down.", null)
                            }
                        ) {
                            try {
                                val verified = ApkSignatureVerifier.verifyApkMatchesInstalled(
                                    context = appCtx,
                                    apkPath = path,
                                    expectedCertSha256 = expectedCertSha256
                                )
                                if (!verified) {
                                    // Defense-in-depth: refuse installation & immediately delete
                                    // unverified APK even if installApk is called directly.
                                    try {
                                        val badFile = File(path)
                                        if (ApkSignatureVerifier.isAllowedApkPath(badFile, appCtx.cacheDir)) {
                                            badFile.delete()
                                        }
                                    } catch (_: Exception) {}
                                    runOnUiThread {
                                        result.error(
                                            "SIGNATURE_MISMATCH",
                                            "Security alert: APK signing certificate or versionCode verification failed.",
                                            null
                                        )
                                    }
                                    return@submitSafe
                                }
                                runOnUiThread {
                                    try {
                                        installApkFile(path)
                                        result.success(true)
                                    } catch (e: Exception) {
                                        result.error("INSTALL_ERROR", e.message, null)
                                    }
                                }
                            } catch (e: SecurityException) {
                                runOnUiThread {
                                    result.error("INVALID_APK_PATH", e.message ?: "Unauthorized APK path", null)
                                }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("INSTALL_ERROR", e.message ?: "APK verification failed", null)
                                }
                            }
                        }
                    }
                }
                "openSafDocument" -> {
                    pendingSafChannelResult = result
                    pendingSafResultSlot.assign(
                        callback = { value ->
                            if (value is Pair<*, *>) {
                                result.error(value.first.toString(), value.second?.toString(), null)
                            } else {
                                result.success(value)
                            }
                        },
                        onSuperseded = { prev -> prev(null) }
                    )
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    try {
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_OPEN_SAF_DOCUMENT)
                    } catch (e: ActivityNotFoundException) {
                        val cb = pendingSafResultSlot.take()
                        pendingSafChannelResult = null
                        cb?.invoke("SAF_UNAVAILABLE" to (e.message ?: "No document picker available"))
                    } catch (e: Exception) {
                        val cb = pendingSafResultSlot.take()
                        pendingSafChannelResult = null
                        cb?.invoke("SAF_ERROR" to (e.message ?: "Failed to launch document picker"))
                    }
                }
                "readSafUri" -> {
                    val uriStr = call.argument<String>("uri")
                    if (uriStr == null) {
                        result.success(null)
                    } else {
                        val validatedUri = try {
                            parseAndValidateSafUri(uriStr)
                        } catch (e: SecurityException) {
                            result.error("INVALID_SAF_URI", e.message ?: "Invalid SAF URI", null)
                            return@setMethodCallHandler
                        }
                        submitSafe(
                            safExecutor,
                            onRejected = { result.error("ACTIVITY_DESTROYED", "Activity is shutting down.", null) }
                        ) {
                            try {
                                val bytes = contentResolver.openInputStream(validatedUri)?.use {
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
                        val validatedUri = try {
                            parseAndValidateSafUri(uriStr)
                        } catch (e: SecurityException) {
                            result.error("INVALID_SAF_URI", e.message ?: "Invalid SAF URI", null)
                            return@setMethodCallHandler
                        }
                        submitSafe(
                            safExecutor,
                            onRejected = { result.error("ACTIVITY_DESTROYED", "Activity is shutting down.", null) }
                        ) {
                            try {
                                writeSafDocumentBytes(validatedUri, bytes)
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
                    val requestPermission = call.argument<Boolean>("requestPermission") ?: false
                    val hasScheduledWork =
                        (alertsJson.trim() != "[]" && alertsJson.trim().isNotEmpty()) ||
                            (dcaJson.trim() != "[]" && dcaJson.trim().isNotEmpty())
                    if (requestPermission && hasScheduledWork &&
                        !hasNotificationPermission() &&
                        !notificationPermissionRouter.hasPending() &&
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
                    ) {
                        try {
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                REQ_POST_NOTIFICATIONS_BACKGROUND
                            )
                        } catch (_: Exception) {
                            // Best-effort fire-and-forget permission prompt.
                        }
                    }
                    val appCtx = applicationContext
                    submitSafe(
                        ioExecutor,
                        onRejected = { result.error("ACTIVITY_DESTROYED", "Activity is shutting down.", null) }
                    ) {
                        try {
                            PortfolioPulseBackgroundWorker.scheduleOrCancel(
                                appCtx,
                                alertsJson,
                                dcaJson,
                                lang
                            )
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("WORKMANAGER_ERROR", e.message, null) }
                        }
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
            val cb = pendingSafResultSlot.take()
            pendingSafChannelResult = null
            if (cb == null) return
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (uri == null) {
                cb(null)
                return
            }
            if (uri.scheme != ContentResolver.SCHEME_CONTENT ||
                !SafUriValidator.isValidSafUriString(uri.toString(), packageName) ||
                !SafUriValidator.isValidParsedSafUri(uri.scheme, uri.authority, packageName) ||
                !SafUriValidator.isValidParsedSafUri(uri.scheme, uri.encodedAuthority, packageName)
            ) {
                cb("INVALID_SAF_URI" to "Only external content:// SAF URIs are permitted.")
                return
            }
            val rawFlags = data?.flags ?: 0
            val grantedFlags = rawFlags and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            val persistFlags = if (grantedFlags != 0) {
                grantedFlags
            } else {
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            }
            try {
                contentResolver.takePersistableUriPermission(uri, persistFlags)
            } catch (_: Exception) {
                // Some providers advertise write flags (or none) on the Intent yet only
                // allow persisting READ permission; retry strictly with READ before giving up.
                if ((persistFlags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION) != 0) {
                    try {
                        contentResolver.takePersistableUriPermission(
                            uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION
                        )
                    } catch (_: Exception) {
                        // Provider does not support persistable URI permissions at all.
                    }
                }
            }
            submitSafe(
                safExecutor,
                onRejected = { cb(null) }
            ) {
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
                            cb(mapOf("uri" to uri.toString(), "name" to displayName, "bytes" to bytes))
                        } else {
                            cb(null)
                        }
                    }
                } catch (e: Exception) {
                    runOnUiThread { cb("SAF_ERROR" to e.message) }
                }
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        notificationPermissionRouter.onRequestPermissionsResult(
            requestCode = requestCode,
            permissions = permissions,
            grantResults = grantResults
        )
    }

    override fun onDestroy() {
        sensorManager?.unregisterListener(this)
        pendingSafChannelResult = null
        pendingSafResultSlot.take()?.invoke(null)
        notificationPermissionRouter.cancelPending()?.invoke(false)
        // Graceful shutdown on dedicated executors so active SAF writes finish cleanly
        // and PDF extraction cannot starve SAF or Keystore/WorkManager I/O.
        safExecutor.shutdown()
        pdfExecutor.shutdown()
        ioExecutor.shutdown()
        super.onDestroy()
    }

    private fun submitSafe(
        executor: ExecutorService,
        onRejected: () -> Unit,
        task: () -> Unit
    ) {
        try {
            executor.execute(task)
        } catch (_: RejectedExecutionException) {
            onRejected()
        }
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

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun showNotification(id: Int, title: String, body: String, lang: String = ""): Boolean {
        if (!hasNotificationPermission()) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                !notificationPermissionRouter.hasPending()
            ) {
                try {
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        REQ_POST_NOTIFICATIONS_LOCAL
                    )
                } catch (_: Exception) {
                    // Ignore best-effort permission request error.
                }
            }
            return false
        }

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val effectiveLang = lang.ifEmpty { java.util.Locale.getDefault().language }
        PortfolioPulseNotifications.ensurePrivateChannel(manager, effectiveLang)
        val notification = PortfolioPulseNotifications.buildPrivateNotification(
            context = this,
            id = id,
            title = title,
            body = body,
            lang = effectiveLang
        )
        manager.notify(id, notification)
        return true
    }

    private fun parseAndValidateSafUri(uriStr: String): Uri {
        if (!SafUriValidator.isValidSafUriString(uriStr, packageName)) {
            throw SecurityException("Invalid SAF URI: only external content:// URIs are permitted.")
        }
        val uri = Uri.parse(uriStr)
        if (uri.scheme != ContentResolver.SCHEME_CONTENT ||
            !SafUriValidator.isValidParsedSafUri(uri.scheme, uri.authority, packageName) ||
            !SafUriValidator.isValidParsedSafUri(uri.scheme, uri.encodedAuthority, packageName)
        ) {
            throw SecurityException("Invalid SAF URI: only external content:// URIs are permitted.")
        }
        return uri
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

    private fun isEspipeCause(error: Throwable): Boolean {
        var cur: Throwable? = error
        while (cur != null) {
            if (cur is ErrnoException && cur.errno == OsConstants.ESPIPE) {
                return true
            }
            cur = cur.cause
        }
        return false
    }

    private fun writeSafDocumentBytes(uri: Uri, bytes: ByteArray) {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT ||
            !SafUriValidator.isValidSafUriString(uri.toString(), packageName) ||
            !SafUriValidator.isValidParsedSafUri(uri.scheme, uri.authority, packageName) ||
            !SafUriValidator.isValidParsedSafUri(uri.scheme, uri.encodedAuthority, packageName)
        ) {
            throw SecurityException("Invalid SAF URI: only external content:// URIs are permitted.")
        }

        // Open ParcelFileDescriptor directly in both "wt" and fallback "w" paths so
        // any write/flush/sync failure invokes pfd.closeWithError(...) and prevents
        // remote DocumentProviders from committing a truncated/corrupted file.
        var openedWithTruncateMode = true
        val pfd: ParcelFileDescriptor = try {
            contentResolver.openFileDescriptor(uri, "wt")
        } catch (e: SecurityException) {
            throw e
        } catch (_: Exception) {
            null
        } ?: run {
            openedWithTruncateMode = false
            contentResolver.openFileDescriptor(uri, "w")
        } ?: throw IOException("Unable to open SAF document for writing.")

        val fos = FileOutputStream(pfd.fileDescriptor)
        try {
            SafDescriptorCloser.useWithErrorPropagation(
                onWrite = {
                    val statSize = pfd.statSize
                    val isConfirmedPipeOrSocket = try {
                        val mode = Os.fstat(pfd.fileDescriptor).st_mode
                        OsConstants.S_ISFIFO(mode) || OsConstants.S_ISSOCK(mode)
                    } catch (_: Exception) {
                        false
                    }

                    var truncatedSeekableFile = false
                    val needsTruncate = (!openedWithTruncateMode || statSize > 0L) && !isConfirmedPipeOrSocket
                    if (needsTruncate) {
                        try {
                            fos.channel.truncate(0)
                            truncatedSeekableFile = true
                        } catch (e: IOException) {
                            if (!SafTruncationPolicy.canSkipTruncateOnNonSeekableStream(
                                    isConfirmedPipeOrSocket = false,
                                    statSize = statSize,
                                    isEspipeErrno = isEspipeCause(e)
                                )
                            ) {
                                throw IOException(
                                    "SAF provider rejected file truncation; write aborted to prevent trailing-byte corruption.",
                                    e
                                )
                            }
                        }
                    } else if (openedWithTruncateMode && !isConfirmedPipeOrSocket && statSize == 0L) {
                        truncatedSeekableFile = true
                    }

                    fos.write(bytes)
                    fos.flush()
                    if (truncatedSeekableFile) {
                        val actualSize = fos.channel.size()
                        if (actualSize != bytes.size.toLong()) {
                            throw IOException(
                                "SAF file size mismatch after write ($actualSize != ${bytes.size})."
                            )
                        }
                        fos.fd.sync()
                    } else {
                        try {
                            fos.fd.sync()
                        } catch (_: IOException) {
                            // Ignore sync() failure on pipe/socket-backed streaming descriptors.
                        }
                    }
                },
                onClose = { pfd.close() },
                onCloseWithError = { msg -> pfd.closeWithError(msg) }
            )
        } finally {
            try {
                fos.close()
            } catch (_: IOException) {
                // Underlying descriptor already closed via pfd.close() or pfd.closeWithError().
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

        val file = File(filePath).canonicalFile
        if (!ApkSignatureVerifier.isAllowedApkPath(file, cacheDir)) {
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
