package com.portfoliopulse.portfolio_pulse

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.security.KeyStore

/**
 * Instrumented smoke tests for [PortfolioPulseWidgetProvider] verifying real
 * Android Keystore-backed SharedPreferences persistence, synchronous commits,
 * legacy plaintext scrubbing, clear semantics, and encrypted-payload preservation.
 */
@RunWith(AndroidJUnit4::class)
class PortfolioPulseWidgetProviderInstrumentedTest {

    private lateinit var context: Context
    private lateinit var prefs: SharedPreferences

    @Before
    fun setUp() {
        context = InstrumentationRegistry.getInstrumentation().targetContext
        prefs = context.getSharedPreferences(
            PortfolioPulseWidgetProvider.PREFS_NAME,
            Context.MODE_PRIVATE
        )
        prefs.edit().clear().commit()
    }

    @After
    fun tearDown() {
        prefs.edit().clear().commit()
    }

    @Test
    fun saveWidgetState_commitsSynchronouslyEncryptedAndScrubsLegacyPlaintextKeys() {
        // Seed stray legacy plaintext keys to verify atomic scrub during saveWidgetState.
        assertTrue(
            prefs.edit()
                .putString("name", "Legacy Plaintext Portfolio")
                .putString("wealth", "999 999,00 €")
                .putString("sparkline", "10,20,30")
                .commit()
        )

        PortfolioPulseWidgetProvider.saveWidgetState(
            context = context,
            name = "Swiss Core Portfolio",
            wealth = "245 890,50 €",
            perf = "+12.40%",
            daily = "+1.15%",
            updated = "11:40",
            sparkline = "100.0,104.5,112.4",
            discreet = false,
            perfNegative = false,
            dailyNegative = false
        )

        // Synchronous commit guarantees immediate visibility with ONLY the encrypted key present.
        val allEntries = prefs.all
        assertEquals(
            "Only encrypted widget payload key may remain in SharedPreferences",
            setOf(PortfolioPulseWidgetProvider.KEY_PAYLOAD_ENC),
            allEntries.keys
        )

        val rawCiphertext = prefs.getString(PortfolioPulseWidgetProvider.KEY_PAYLOAD_ENC, null)
        assertNotNull(rawCiphertext)
        assertTrue("Widget payload must use enc:v2: AAD format", rawCiphertext!!.startsWith("enc:v2:"))
        assertFalse(rawCiphertext.contains("Swiss Core Portfolio"))
        assertFalse(rawCiphertext.contains("245 890"))
        assertFalse(rawCiphertext.contains("12.40%"))
        assertFalse(rawCiphertext.contains("104.5"))

        val decrypted = NativeEncryptedStore.getEncryptedStringDetailed(
            prefs,
            PortfolioPulseWidgetProvider.KEY_PAYLOAD_ENC
        )
        assertTrue("Expected DecryptResult.Success, got $decrypted", decrypted is NativeEncryptedStore.DecryptResult.Success)
        val json = JSONObject((decrypted as NativeEncryptedStore.DecryptResult.Success).plaintext)
        assertEquals("Swiss Core Portfolio", json.getString("name"))
        assertEquals("245 890,50 €", json.getString("wealth"))
        assertEquals("+12.40%", json.getString("perf"))
        assertEquals("+1.15%", json.getString("daily"))
        assertEquals("11:40", json.getString("updated"))
        assertEquals("100.0,104.5,112.4", json.getString("sparkline"))
        assertFalse(json.getBoolean("discreet"))
        assertFalse(json.getBoolean("perfNegative"))
        assertFalse(json.getBoolean("dailyNegative"))

        // clearWidgetState synchronously wipes all widget preferences.
        PortfolioPulseWidgetProvider.clearWidgetState(context)
        assertTrue("clearWidgetState must leave SharedPreferences empty", prefs.all.isEmpty())
        assertEquals(
            NativeEncryptedStore.DecryptResult.NotFound,
            NativeEncryptedStore.getEncryptedStringDetailed(
                prefs,
                PortfolioPulseWidgetProvider.KEY_PAYLOAD_ENC
            )
        )
    }

    @Test
    fun updateWidgets_preservesEncryptedPayloadOnDecryptFailureAndScrubsLegacyKeys() {
        PortfolioPulseWidgetProvider.saveWidgetState(
            context = context,
            name = "Protected Vault",
            wealth = "500 000,00 €",
            perf = "+8.20%",
            daily = "-0.30%",
            updated = "12:00",
            sparkline = "10,12,11",
            discreet = true,
            perfNegative = false,
            dailyNegative = true
        )
        val savedCiphertext = prefs.getString(PortfolioPulseWidgetProvider.KEY_PAYLOAD_ENC, null)
        assertNotNull(savedCiphertext)

        // Inject a stray legacy plaintext key alongside the encrypted payload.
        assertTrue(prefs.edit().putString("legacy_wealth", "500 000,00 €").commit())

        // 1. Verify read policy explicitly preserves KEY_PAYLOAD_ENC on TransientError.
        val transientAction = PortfolioPulseWidgetProvider.resolveReadAction(
            hasEncryptedPayload = true,
            decryptResult = NativeEncryptedStore.DecryptResult.TransientError,
            existingKeys = prefs.all.keys
        )
        assertFalse(transientAction.shouldRemoveEncryptedPayload)
        assertTrue(transientAction.showLockedPlaceholder)
        assertEquals(setOf("legacy_wealth"), transientAction.legacyKeysToScrub)

        // 2. Delete the AndroidKeyStore entry so updateWidgets encounters a real decrypt failure
        //    (KeyInvalidated) and verify KEY_PAYLOAD_ENC is preserved while legacy_wealth is scrubbed.
        val ks = KeyStore.getInstance(NativeEncryptedStore.KEYSTORE_PROVIDER)
        ks.load(null)
        if (ks.containsAlias(NativeEncryptedStore.KEY_ALIAS)) {
            ks.deleteEntry(NativeEncryptedStore.KEY_ALIAS)
        }

        val manager = AppWidgetManager.getInstance(context)
        PortfolioPulseWidgetProvider.updateWidgets(context, manager, intArrayOf(999_999))

        assertEquals(
            "Encrypted payload must NOT be deleted when decryption fails",
            savedCiphertext,
            prefs.getString(PortfolioPulseWidgetProvider.KEY_PAYLOAD_ENC, null)
        )
        assertFalse(
            "Stray legacy plaintext key must still be scrubbed during updateWidgets",
            prefs.contains("legacy_wealth")
        )

        // 3. Subsequent saveWidgetState recreates the Keystore entry cleanly without crashing.
        PortfolioPulseWidgetProvider.saveWidgetState(
            context = context,
            name = "Recovered Vault",
            wealth = "505 000,00 €",
            perf = "+9.00%",
            daily = "+0.20%",
            updated = "12:05",
            sparkline = "10,12,13",
            discreet = false,
            perfNegative = false,
            dailyNegative = false
        )
        val recovered = NativeEncryptedStore.getEncryptedStringDetailed(
            prefs,
            PortfolioPulseWidgetProvider.KEY_PAYLOAD_ENC
        )
        assertTrue("Expected recovery DecryptResult.Success, got $recovered", recovered is NativeEncryptedStore.DecryptResult.Success)
    }
}
