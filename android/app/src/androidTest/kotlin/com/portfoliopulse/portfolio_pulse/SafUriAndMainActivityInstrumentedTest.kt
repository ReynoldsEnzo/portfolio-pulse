package com.portfoliopulse.portfolio_pulse

import android.app.Notification
import android.content.Context
import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Instrumented smoke tests for [SafUriValidator] and [MainActivity] helpers using
 * real [android.net.Uri] parsing (where `Uri.authority` percent-decodes authorities
 * such as `0%40` -> `0@`), real `SharedPreferences`, and real `Notification` builders.
 */
@RunWith(AndroidJUnit4::class)
class SafUriAndMainActivityInstrumentedTest {

    private lateinit var context: Context
    private lateinit var pkg: String

    @Before
    fun setUp() {
        context = InstrumentationRegistry.getInstrumentation().targetContext
        pkg = context.packageName
    }

    @Test
    fun parseAndValidateSafUri_acceptsExternalContentUrisWithRealAndroidUriParsing() {
        val validCases = listOf(
            "content://com.android.externalstorage.documents/document/primary%3AFinance%2Fmy%20portfolio.portfolio" to
                "com.android.externalstorage.documents",
            "content://com.android.providers.downloads.documents/document/msf%3A1000042" to
                "com.android.providers.downloads.documents",
            "content://org.nextcloud.documents/document/a%40b.com%2Fportfolio.portfolio" to
                "org.nextcloud.documents"
        )

        for ((rawUri, expectedAuthority) in validCases) {
            val parsed = MainActivity.parseAndValidateSafUri(rawUri, pkg)
            assertEquals("content", parsed.scheme)
            assertEquals(expectedAuthority, parsed.authority)
            assertEquals(expectedAuthority, parsed.encodedAuthority)
        }
    }

    @Test
    fun parseAndValidateSafUri_rejectsZeroPercent40SmugglingFileAndSelfProviders() {
        // Real android.net.Uri.parse decodes `0%40` in `uri.authority` to `0@`.
        val encodedSmuggle = "content://0%40$pkg.fileprovider/apk_updates/update.apk"
        val realParsed = Uri.parse(encodedSmuggle)
        assertEquals("0@$pkg.fileprovider", realParsed.authority)
        assertEquals("0%40$pkg.fileprovider", realParsed.encodedAuthority)

        val maliciousUris = listOf(
            encodedSmuggle,
            "content://0%40$pkg/files/vault.portfolio",
            "content://10%40$pkg.fileprovider/apk_updates/update.apk",
            "content://0%2540$pkg.fileprovider/apk_updates/update.apk",
            "content://0@$pkg.fileprovider/apk_updates/update.apk",
            "content://0@com.android.externalstorage.documents/document/primary%3Atest.portfolio",
            "content://0%40com.android.externalstorage.documents/document/primary%3Atest.portfolio",
            "content://$pkg.fileprovider/apk_updates/update.apk",
            "content://$pkg/internal",
            "content://com.android.externalstorage.documents:443/document/1",
            "content:///no-authority/document/1",
            "file:///data/data/$pkg/files/vault.portfolio",
            "file:///etc/hosts",
            "android.resource://$pkg/raw/test",
            "https://example.com/portfolio.portfolio",
            "CONTENT://com.android.externalstorage.documents/document/1",
            " content://com.android.externalstorage.documents/document/1 "
        )

        for (uriStr in maliciousUris) {
            assertFalse(
                "SafUriValidator must reject: $uriStr",
                SafUriValidator.isValidSafUriString(uriStr, pkg)
            )
            try {
                MainActivity.parseAndValidateSafUri(uriStr, pkg)
                fail("Expected SecurityException for malicious SAF URI: $uriStr")
            } catch (_: SecurityException) {
                // Expected fail-closed rejection.
            }
            try {
                MainActivity.validateParsedSafUri(Uri.parse(uriStr), pkg)
                fail("Expected SecurityException from validateParsedSafUri for: $uriStr")
            } catch (_: SecurityException) {
                // Expected fail-closed rejection on real android.net.Uri.
            }
        }

        // Also verify Uri.fromFile and Uri.Builder crafted authorities are rejected directly.
        val fileUri = Uri.fromFile(File(context.filesDir, "vault.portfolio"))
        try {
            MainActivity.validateParsedSafUri(fileUri, pkg)
            fail("Expected SecurityException for file:// Uri.fromFile")
        } catch (_: SecurityException) {
            // Expected.
        }

        val builtSmuggleUri = Uri.Builder()
            .scheme("content")
            .encodedAuthority("0%40$pkg.fileprovider")
            .path("/apk_updates/update.apk")
            .build()
        try {
            MainActivity.validateParsedSafUri(builtSmuggleUri, pkg)
            fail("Expected SecurityException for Uri.Builder smuggled authority")
        } catch (_: SecurityException) {
            // Expected.
        }
    }

    @Test
    fun mainActivityHelpers_coldStartFlagSecureAndPrivateNotificationRedaction() {
        val flutterPrefs = context.getSharedPreferences(
            ColdStartFlagSecurePolicy.FLUTTER_PREFS_NAME,
            Context.MODE_PRIVATE
        )
        val hadPrev = flutterPrefs.contains(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION)
        val prevVal = flutterPrefs.getBoolean(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION, true)
        try {
            // Absent preference -> fail-closed true.
            assertTrue(flutterPrefs.edit().remove(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION).commit())
            val absent = if (flutterPrefs.contains(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION)) {
                flutterPrefs.getBoolean(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION, true)
            } else {
                null
            }
            assertTrue(ColdStartFlagSecurePolicy.shouldEnable(absent))

            // Explicitly disabled preference -> honors false.
            assertTrue(
                flutterPrefs.edit()
                    .putBoolean(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION, false)
                    .commit()
            )
            assertFalse(
                ColdStartFlagSecurePolicy.shouldEnable(
                    flutterPrefs.getBoolean(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION, true)
                )
            )
        } finally {
            val editor = flutterPrefs.edit()
            if (hadPrev) {
                editor.putBoolean(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION, prevVal)
            } else {
                editor.remove(ColdStartFlagSecurePolicy.KEY_SCREENSHOT_PROTECTION)
            }
            editor.commit()
        }

        // Verify real Android Notification hides financial figures on the lock screen via publicVersion.
        val notification = PortfolioPulseNotifications.buildPrivateNotification(
            context = context,
            id = 4242,
            title = "AAPL target reached",
            body = "AAPL hit 250.00 EUR (+15%)",
            lang = "en"
        )
        assertEquals(Notification.VISIBILITY_PRIVATE, notification.visibility)
        assertNotNull("Lock-screen publicVersion must be attached", notification.publicVersion)
        val publicText = notification.publicVersion.extras
            ?.getCharSequence(Notification.EXTRA_TEXT)
            ?.toString()
        assertEquals("New portfolio alert", publicText)
        assertFalse(publicText!!.contains("AAPL"))
        assertFalse(publicText.contains("250.00"))
    }
}
