package com.portfoliopulse.portfolio_pulse

import android.Manifest
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.content.pm.PackageManager
import android.security.keystore.KeyExpiredException
import android.security.keystore.KeyNotYetValidException
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.UserNotAuthenticatedException
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.IOException
import java.security.InvalidKeyException
import java.security.KeyStoreException
import java.security.UnrecoverableKeyException
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

class Pr4NativeSecurityHardeningTest {

    private fun generateTestAes256Key(): SecretKey =
        KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    // -------------------------------------------------------------------------
    // 1. NativeEncryptedStore: AES-GCM AAD binding, v1 fallback, Keystore recovery
    // -------------------------------------------------------------------------

    @Test
    fun nativeEncryptedStore_bindsAadAndRejectsCrossKeySubstitution() {
        val key = generateTestAes256Key()
        val payload = """{"wealth":"123 456,00 €"}"""

        val encWidget = NativeEncryptedStore.encryptWithKey(payload, key, aadContext = "widget_payload_enc_v1")
        assertTrue("New ciphertexts must use enc:v2: AAD format", encWidget.startsWith("enc:v2:"))

        // Matching AAD decrypts cleanly
        assertEquals(
            payload,
            NativeEncryptedStore.decryptWithKey(encWidget, key, aadContext = "widget_payload_enc_v1")
        )

        // Swapping ciphertext into a different AAD context MUST fail closed (no no-AAD fallback!)
        assertNull(
            NativeEncryptedStore.decryptWithKey(encWidget, key, aadContext = "bg_payload_enc_v1")
        )
        assertNull(
            NativeEncryptedStore.decryptWithKey(encWidget, key, aadContext = "default")
        )
    }

    @Test
    fun nativeEncryptedStore_readsLegacyV1CiphertextWithoutAadForBackwardCompatibility() {
        val key = generateTestAes256Key()
        val payload = """{"name":"Legacy Portfolio","wealth":"50 000 €"}"""

        val legacyEnc = NativeEncryptedStore.encryptLegacyV1WithKey(payload, key)
        assertTrue(legacyEnc.startsWith("enc:v1:"))

        // Must decrypt cleanly even when caller supplies a v2 AAD context
        val decrypted = NativeEncryptedStore.decryptWithKey(
            legacyEnc,
            key,
            aadContext = "widget_payload_enc_v1"
        )
        assertEquals(payload, decrypted)
    }

    @Test
    fun nativeEncryptedStore_recoversFromPermanentKeyInvalidationWithoutCrashLoop() {
        var resetCount = 0
        var currentKey = generateTestAes256Key()
        var failNextLoadWithInvalidated = true

        val provider = object : NativeEncryptedStore.KeyProvider {
            override fun loadExistingKey(): SecretKey? {
                if (failNextLoadWithInvalidated) {
                    failNextLoadWithInvalidated = false
                    throw UnrecoverableKeyException("Simulated corrupted keystore entry")
                }
                return currentKey
            }

            override fun loadOrCreateKey(): SecretKey {
                if (failNextLoadWithInvalidated) {
                    failNextLoadWithInvalidated = false
                    throw UnrecoverableKeyException("Simulated corrupted keystore entry")
                }
                return currentKey
            }

            override fun deleteAndRecreateKey(): SecretKey {
                resetCount++
                currentKey = generateTestAes256Key()
                return currentKey
            }
        }

        // 1. Decrypt on corrupted key deletes & recreates key, surfaces KeyInvalidated signal
        val oldEnc = NativeEncryptedStore.encryptWithKey("secret", generateTestAes256Key(), "k1")
        val decResult = NativeEncryptedStore.decryptDetailedWithProvider(
            encoded = oldEnc,
            aadContext = "k1",
            keyProvider = provider
        )
        assertTrue("Expected KeyInvalidated, got $decResult", decResult is NativeEncryptedStore.DecryptResult.KeyInvalidated)
        assertEquals(1, resetCount)

        // 2. Subsequent encrypt recovers cleanly using recreated key
        failNextLoadWithInvalidated = true
        val newEnc = NativeEncryptedStore.encryptWithProvider(
            plaintext = "recovered-secret",
            aadContext = "k1",
            keyProvider = provider
        )
        assertEquals(2, resetCount)
        assertTrue(newEnc.startsWith("enc:v2:"))

        // 3. Subsequent decrypt succeeds with new key
        val recovered = NativeEncryptedStore.decryptDetailedWithProvider(
            encoded = newEnc,
            aadContext = "k1",
            keyProvider = provider
        )
        assertTrue(recovered is NativeEncryptedStore.DecryptResult.Success)
        assertEquals("recovered-secret", (recovered as NativeEncryptedStore.DecryptResult.Success).plaintext)
    }

    @Test
    fun nativeEncryptedStore_preservesKeyAndSignalsTransientErrorOnKeystoreLock() {
        var resetCount = 0
        val provider = object : NativeEncryptedStore.KeyProvider {
            override fun loadExistingKey(): SecretKey? {
                throw KeyStoreException("Keystore locked during direct boot")
            }

            override fun loadOrCreateKey(): SecretKey {
                throw KeyStoreException("Keystore locked during direct boot")
            }

            override fun deleteAndRecreateKey(): SecretKey {
                resetCount++
                return generateTestAes256Key()
            }
        }

        val enc = NativeEncryptedStore.encryptWithKey("secret", generateTestAes256Key(), "k1")
        val result = NativeEncryptedStore.decryptDetailedWithProvider(enc, "k1", provider)
        assertTrue("Expected TransientError, got $result", result is NativeEncryptedStore.DecryptResult.TransientError)
        assertEquals("Transient keystore error must NEVER delete/recreate key", 0, resetCount)
    }

    @Test
    fun nativeEncryptedStore_classifiesKeyPermanentlyInvalidatedAsPermanentNotTransient() {
        assertTrue(
            NativeEncryptedStore.isPermanentKeyInvalidation(
                KeyPermanentlyInvalidatedException("Biometrics changed")
            )
        )
        assertTrue(
            NativeEncryptedStore.isPermanentKeyInvalidation(
                UnrecoverableKeyException("Corrupted key blob")
            )
        )
        assertFalse(
            NativeEncryptedStore.isPermanentKeyInvalidation(
                KeyStoreException("Keymaster temporarily busy")
            )
        )
        // Bare InvalidKeyException wrapping transient Keystore/Keymaster failures
        // or UserNotAuthenticatedException MUST NOT trigger destructive key deletion!
        assertFalse(
            NativeEncryptedStore.isPermanentKeyInvalidation(
                InvalidKeyException("Keystore operation failed", KeyStoreException("transient"))
            )
        )
        assertFalse(
            NativeEncryptedStore.isPermanentKeyInvalidation(
                InvalidKeyException("Wrapped user locked", UserNotAuthenticatedException())
            )
        )
        assertFalse(
            NativeEncryptedStore.isPermanentKeyInvalidation(
                KeyNotYetValidException()
            )
        )
        assertFalse(
            NativeEncryptedStore.isPermanentKeyInvalidation(
                KeyExpiredException()
            )
        )
    }

    // -------------------------------------------------------------------------
    // 2. PortfolioPulseWidgetProvider: Preserve KEY_PAYLOAD_ENC, flags, DoS guard
    // -------------------------------------------------------------------------

    @Test
    fun widgetPayloadPolicy_preservesEncryptedPayloadOnTransientDecryptFailureAndScrubsLegacyOnly() {
        val actionOnTransient = PortfolioPulseWidgetProvider.resolveReadAction(
            hasEncryptedPayload = true,
            decryptResult = NativeEncryptedStore.DecryptResult.TransientError,
            existingKeys = setOf(PortfolioPulseWidgetProvider.KEY_PAYLOAD_ENC, "legacy_wealth", "legacy_name")
        )
        assertFalse("Must NOT wipe KEY_PAYLOAD_ENC on transient error", actionOnTransient.shouldRemoveEncryptedPayload)
        assertEquals(setOf("legacy_wealth", "legacy_name"), actionOnTransient.legacyKeysToScrub)
        assertTrue("Should show locked/unavailable placeholder", actionOnTransient.showLockedPlaceholder)

        val actionOnMissing = PortfolioPulseWidgetProvider.resolveReadAction(
            hasEncryptedPayload = false,
            decryptResult = NativeEncryptedStore.DecryptResult.NotFound,
            existingKeys = setOf("legacy_wealth")
        )
        assertEquals(setOf("legacy_wealth"), actionOnMissing.legacyKeysToScrub)
        assertFalse(actionOnMissing.showLockedPlaceholder)
    }

    @Test
    fun widgetLaunchFlags_includeClearTopAndSingleTop() {
        val flags = PortfolioPulseWidgetProvider.WIDGET_LAUNCH_INTENT_FLAGS
        assertTrue((flags and Intent.FLAG_ACTIVITY_CLEAR_TOP) != 0)
        assertTrue((flags and Intent.FLAG_ACTIVITY_SINGLE_TOP) != 0)
    }

    @Test
    fun widgetBroadcastGuard_blocksCustomActionsSpoofedIdsAndRapidDoSLoops() {
        val guard = WidgetBroadcastGuard(minUpdateIntervalMs = 2_000L)

        // Reject arbitrary/unprotected custom actions
        assertFalse(guard.isAllowedAction("com.evil.FORCE_REFRESH"))
        assertFalse(guard.isAllowedAction(null))
        assertTrue(guard.isAllowedAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE))

        // Filter spoofed widget IDs against registered widget IDs
        val filtered = guard.filterValidWidgetIds(
            requestedIds = intArrayOf(999, 1001, 42, 42),
            registeredIds = intArrayOf(42, 43)
        )
        assertEquals(listOf(42), filtered.toList())
        assertTrue(
            guard.filterValidWidgetIds(
                requestedIds = intArrayOf(999),
                registeredIds = intArrayOf(42)
            ).isEmpty()
        )
        assertTrue(
            guard.filterValidWidgetIds(
                requestedIds = intArrayOf(42),
                registeredIds = intArrayOf()
            ).isEmpty()
        )

        // Per-widget throttle blocks rapid DoS loops for widget 42 while allowing
        // newly added widget 43 to initialize immediately!
        val registered = intArrayOf(42, 43)
        assertEquals(
            listOf(42),
            guard.filterUnthrottledWidgetIds(intArrayOf(42), registered, nowMs = 10_000L).toList()
        )
        assertTrue(
            "Rapid repeat for widget 42 within 2s must be throttled",
            guard.filterUnthrottledWidgetIds(intArrayOf(42), registered, nowMs = 10_500L).isEmpty()
        )
        assertEquals(
            "Newly added widget 43 must NOT be dropped by widget 42's cooldown",
            listOf(43),
            guard.filterUnthrottledWidgetIds(intArrayOf(42, 43), registered, nowMs = 10_600L).toList()
        )
        assertTrue(
            "Widget 42 still throttled at 11_999ms",
            guard.filterUnthrottledWidgetIds(intArrayOf(42), registered, nowMs = 11_999L).isEmpty()
        )
        assertEquals(
            "Widget 42 allowed once its 2s cooldown elapses",
            listOf(42),
            guard.filterUnthrottledWidgetIds(intArrayOf(42), registered, nowMs = 12_000L).toList()
        )
    }

    // -------------------------------------------------------------------------
    // 3. MainActivity: SAF closeWithError, pendingResult cleanup, permission router
    // -------------------------------------------------------------------------

    @Test
    fun safDescriptorCloser_callsCloseWithErrorOnWriteFailureAndCleanCloseOnSuccess() {
        var cleanCloses = 0
        val errorMessages = mutableListOf<String>()

        // Failure case -> MUST invoke closeWithError, NEVER clean close!
        try {
            SafDescriptorCloser.useWithErrorPropagation(
                onWrite = { throw IOException("Disk full mid-write") },
                onClose = { cleanCloses++ },
                onCloseWithError = { msg -> errorMessages.add(msg) }
            )
            fail("Expected IOException to propagate")
        } catch (e: IOException) {
            assertEquals("Disk full mid-write", e.message)
        }
        assertEquals(0, cleanCloses)
        assertEquals(listOf("Disk full mid-write"), errorMessages)

        // Success case -> MUST invoke clean close, NEVER closeWithError!
        errorMessages.clear()
        SafDescriptorCloser.useWithErrorPropagation(
            onWrite = { /* success */ },
            onClose = { cleanCloses++ },
            onCloseWithError = { msg -> errorMessages.add(msg) }
        )
        assertEquals(1, cleanCloses)
        assertTrue(errorMessages.isEmpty())
    }

    @Test
    fun pendingSafResultTracker_clearsPendingCallbackOnLaunchFailurePreventingDoubleReply() {
        val replies = mutableListOf<String>()
        val tracker = PendingCallbackSlot<String>()

        // First call fails to launch Activity (e.g. ActivityNotFoundException)
        tracker.assign(
            callback = { replies.add("first:$it") },
            onSuperseded = { it("superseded") }
        )
        val failedCb = tracker.take()
        assertNotNull(failedCb)
        failedCb!!("error:SAF_UNAVAILABLE")

        // Second call MUST NOT trigger a second reply on the first callback
        tracker.assign(
            callback = { replies.add("second:$it") },
            onSuperseded = { it("superseded") }
        )
        val secondCb = tracker.take()
        secondCb!!("ok")

        assertEquals(listOf("first:error:SAF_UNAVAILABLE", "second:ok"), replies)
    }

    @Test
    fun notificationPermissionRouter_ignoresUnrelatedCodesAndResolvesByPermissionIndex() {
        val results = mutableListOf<Boolean>()
        val router = NotificationPermissionRouter(explicitRequestCode = 2001)

        router.setPending { results.add(it) }

        // Unrelated request code MUST be ignored and keep pending callback intact
        assertFalse(
            router.onRequestPermissionsResult(
                requestCode = 9999,
                permissions = arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                grantResults = intArrayOf(PackageManager.PERMISSION_DENIED)
            )
        )
        assertTrue(router.hasPending())
        assertTrue(results.isEmpty())

        // Background/local fire-and-forget request code MUST NOT consume explicit callback
        assertFalse(
            router.onRequestPermissionsResult(
                requestCode = 2003,
                permissions = arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                grantResults = intArrayOf(PackageManager.PERMISSION_DENIED)
            )
        )
        assertTrue(router.hasPending())

        // Matching request code with POST_NOTIFICATIONS at index 1 resolves true and clears slot
        assertTrue(
            router.onRequestPermissionsResult(
                requestCode = 2001,
                permissions = arrayOf("android.permission.OTHER", Manifest.permission.POST_NOTIFICATIONS),
                grantResults = intArrayOf(PackageManager.PERMISSION_DENIED, PackageManager.PERMISSION_GRANTED)
            )
        )
        assertFalse(router.hasPending())
        assertEquals(listOf(true), results)

        // Empty grantResults (system cancelled dialog) resolves false
        router.setPending { results.add(it) }
        assertTrue(
            router.onRequestPermissionsResult(
                requestCode = 2001,
                permissions = emptyArray(),
                grantResults = intArrayOf()
            )
        )
        assertFalse(router.hasPending())
        assertEquals(listOf(true, false), results)
    }

    // -------------------------------------------------------------------------
    // 4. PortfolioPulseBackgroundWorker: non-finite prices, fallback ID, Yahoo dedup
    // -------------------------------------------------------------------------

    @Test
    fun backgroundWorker_rejectsNonFinitePricesAndTargets() {
        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(Double.POSITIVE_INFINITY, 100.0, true))
        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(Double.NEGATIVE_INFINITY, 100.0, false))
        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(100.0, Double.POSITIVE_INFINITY, false))
        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(100.0, Double.NaN, true))

        assertNull(PortfolioPulseBackgroundWorker.scaleCoinGeckoPrice(Double.POSITIVE_INFINITY, "EUR"))
        assertNull(PortfolioPulseBackgroundWorker.scaleCoinGeckoPrice(Double.MAX_VALUE, "GBp"))

        val infYahoo = """{"chart":{"result":[{"meta":{"currency":"GBp","regularMarketPrice":1e308}}]}}"""
        // 1e308 * 0.01 is finite, but GBP -> GBp (1e308 * 100.0) overflows to Infinity and MUST be rejected
        val overflowYahoo = """{"chart":{"result":[{"meta":{"currency":"GBP","regularMarketPrice":1e308}}]}}"""
        assertNull(PortfolioPulseBackgroundWorker.parseYahooPriceJson(overflowYahoo, "GBp"))
        assertNotNull(PortfolioPulseBackgroundWorker.parseYahooPriceJson(infYahoo, "GBP"))
    }

    @Test
    fun backgroundWorker_preservesOriginalAlertIndexAsFallbackIdWhenEarlierAlertsSkipped() {
        val alerts = JSONArray(
            """
            [
              {"ticker":"AAPL","targetPrice":200.0,"triggerAbove":true},
              {"ticker":"MSFT","targetPrice":400.0,"triggerAbove":true},
              {"id":"","ticker":"CW8.PA","targetPrice":500.0,"triggerAbove":false}
            ]
            """.trimIndent()
        )
        // Simulate alert #0 already on cooldown (id == "0")
        val pending = PortfolioPulseBackgroundWorker.collectPendingAlerts(
            alerts = alerts,
            nowMs = 1_000_000L,
            cooldownMs = 12L * 60 * 60 * 1000L,
            lastNotifiedLookup = { id -> if (id == "0") 999_000L else 0L }
        )

        assertEquals(2, pending.size)
        // Alert #1 must keep fallback ID "1" (NOT shifted to "0"!)
        assertEquals("1", pending[0].resolvedId)
        assertEquals("MSFT", pending[0].json.getString("ticker"))
        // Alert #2 with empty string id must keep fallback ID "2" (NOT shifted to "1"!)
        assertEquals("2", pending[1].resolvedId)
        assertEquals("CW8.PA", pending[1].json.getString("ticker"))
    }

    @Test
    fun backgroundWorker_deduplicatesIdenticalYahooTickerFetchesWithinSingleRun() {
        var fetchCount = 0
        val fetcher = PortfolioPulseBackgroundWorker.YahooRunQuoteCache { ticker ->
            fetchCount++
            assertEquals("CW8.PA", ticker)
            PortfolioPulseBackgroundWorker.YahooQuoteFetchResult.Success(
                rawPrice = 525.0,
                yahooCurrency = "EUR"
            )
        }

        val p1 = fetcher.getPrice("CW8.PA", "EUR")
        val p2 = fetcher.getPrice("cw8.pa", "EUR")
        val p3 = fetcher.getPrice(" CW8.PA ", "EUc") // 525.0 EUR -> 52500.0 EUc, still 1 HTTP fetch!

        assertEquals(1, fetchCount)
        assertEquals(525.0, p1.price!!, 1e-9)
        assertEquals(525.0, p2.price!!, 1e-9)
        assertEquals(52_500.0, p3.price!!, 1e-9)
        assertFalse(p1.transientError)
    }
}
