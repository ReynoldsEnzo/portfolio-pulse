package com.portfoliopulse.portfolio_pulse

import android.content.Context
import android.content.SharedPreferences
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.security.KeyStore

/**
 * Instrumented smoke tests for [NativeEncryptedStore] running against the real
 * Android Keystore (`AndroidKeyStore`) and real `SharedPreferences`.
 */
@RunWith(AndroidJUnit4::class)
class NativeEncryptedStoreInstrumentedTest {

    companion object {
        private const val TEST_PREFS_NAME = "portfolio_pulse_instrumented_enc_test_prefs"
    }

    private lateinit var context: Context
    private lateinit var prefs: SharedPreferences

    @Before
    fun setUp() {
        context = InstrumentationRegistry.getInstrumentation().targetContext
        prefs = context.getSharedPreferences(TEST_PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().clear().commit()
    }

    @After
    fun tearDown() {
        prefs.edit().clear().commit()
    }

    private fun deleteKeystoreEntry() {
        val ks = KeyStore.getInstance(NativeEncryptedStore.KEYSTORE_PROVIDER)
        ks.load(null)
        if (ks.containsAlias(NativeEncryptedStore.KEY_ALIAS)) {
            ks.deleteEntry(NativeEncryptedStore.KEY_ALIAS)
        }
    }

    @Test
    fun androidKeystore_encryptV2RoundTripAndAadTamperRejection() {
        val payload = """{"wealth":"312 450,80 €","ticker":"CW8.PA","plan":"PEA Core"}"""

        val enc1 = NativeEncryptedStore.encrypt(payload, aadContext = "widget_payload_enc_v1")
        val enc2 = NativeEncryptedStore.encrypt(payload, aadContext = "widget_payload_enc_v1")

        assertTrue("Ciphertext must use enc:v2: format", enc1.startsWith("enc:v2:"))
        assertTrue("Ciphertext must use enc:v2: format", enc2.startsWith("enc:v2:"))
        assertNotEquals("Hardware Keystore GCM must use randomized IVs", enc1, enc2)
        assertFalse(enc1.contains("312 450"))
        assertFalse(enc1.contains("CW8.PA"))
        assertFalse(enc1.contains("PEA Core"))

        // Matching AAD decrypts cleanly via AndroidKeyStore.
        val res1 = NativeEncryptedStore.decryptDetailed(enc1, aadContext = "widget_payload_enc_v1")
        assertEquals(NativeEncryptedStore.DecryptResult.Success(payload), res1)
        assertEquals(payload, NativeEncryptedStore.decrypt(enc2, aadContext = "widget_payload_enc_v1"))

        // Cross-key AAD substitution MUST fail closed with CorruptedCiphertext (AEADBadTagException).
        val wrongAad = NativeEncryptedStore.decryptDetailed(enc1, aadContext = "bg_payload_enc_v1")
        assertEquals(NativeEncryptedStore.DecryptResult.CorruptedCiphertext, wrongAad)
        assertNull(NativeEncryptedStore.decrypt(enc1, aadContext = "default"))

        // Single-nibble ciphertext tamper MUST fail GCM authentication.
        val flippedLast = if (enc1.last() == 'a') 'b' else 'a'
        val tampered = enc1.dropLast(1) + flippedLast
        assertEquals(
            NativeEncryptedStore.DecryptResult.CorruptedCiphertext,
            NativeEncryptedStore.decryptDetailed(tampered, aadContext = "widget_payload_enc_v1")
        )
    }

    @Test
    fun androidKeystore_readsLegacyV1CiphertextAndUpgradesToV2OnRewrite() {
        val keyName = "legacy_migration_slot"
        val payload = """{"name":"Retirement","wealth":"85 000,00 €"}"""

        // Encrypt using the real AndroidKeyStore key in legacy v1 (no-AAD) format.
        val realKey = NativeEncryptedStore.getOrCreateKey()
        val legacyV1 = NativeEncryptedStore.encryptLegacyV1WithKey(payload, realKey)
        assertTrue(legacyV1.startsWith("enc:v1:"))

        assertTrue(prefs.edit().putString(keyName, legacyV1).commit())

        // Backward-compatible read succeeds even though caller binds aadContext = keyName.
        val legacyResult = NativeEncryptedStore.getEncryptedStringDetailed(prefs, keyName)
        assertEquals(NativeEncryptedStore.DecryptResult.Success(payload), legacyResult)

        // Next write transparently upgrades the stored entry to enc:v2: with AAD binding.
        NativeEncryptedStore.putEncryptedString(
            prefs = prefs,
            key = keyName,
            plaintext = payload,
            clearAllOtherKeys = false,
            synchronous = true
        )

        val upgradedRaw = prefs.getString(keyName, null)
        assertNotNull(upgradedRaw)
        assertTrue("Upgraded ciphertext must use enc:v2: format", upgradedRaw!!.startsWith("enc:v2:"))
        assertFalse(upgradedRaw.contains("Retirement"))
        assertFalse(upgradedRaw.contains("85 000"))

        assertEquals(
            NativeEncryptedStore.DecryptResult.Success(payload),
            NativeEncryptedStore.getEncryptedStringDetailed(prefs, keyName)
        )
        // Upgraded ciphertext is now strictly bound to keyName AAD.
        assertEquals(
            NativeEncryptedStore.DecryptResult.CorruptedCiphertext,
            NativeEncryptedStore.decryptDetailed(upgradedRaw, aadContext = "different_slot")
        )
    }

    @Test
    fun androidKeystore_recoversCleanlyAfterKeyInvalidationOrDeletion() {
        val slotKey = "recovery_slot"
        val initialPayload = """{"wealth":"100 000 €"}"""
        val recoveredPayload = """{"wealth":"105 000 €"}"""

        NativeEncryptedStore.putEncryptedString(
            prefs = prefs,
            key = slotKey,
            plaintext = initialPayload,
            synchronous = true
        )
        val oldCiphertext = prefs.getString(slotKey, null)
        assertNotNull(oldCiphertext)

        // Simulate Keystore entry wipe / invalidation on the real AndroidKeyStore.
        deleteKeystoreEntry()

        // 1. Decrypting when the key no longer exists surfaces KeyInvalidated (never crashes).
        val afterDelete = NativeEncryptedStore.getEncryptedStringDetailed(prefs, slotKey)
        assertEquals(NativeEncryptedStore.DecryptResult.KeyInvalidated, afterDelete)

        // 2. Subsequent write recreates a fresh AndroidKeyStore AES-256-GCM key seamlessly.
        NativeEncryptedStore.putEncryptedString(
            prefs = prefs,
            key = slotKey,
            plaintext = recoveredPayload,
            synchronous = true
        )

        // 3. Old ciphertext fails GCM auth against the freshly generated key (no false decode).
        assertEquals(
            NativeEncryptedStore.DecryptResult.CorruptedCiphertext,
            NativeEncryptedStore.decryptDetailed(oldCiphertext, aadContext = slotKey)
        )

        // 4. Newly persisted ciphertext decrypts cleanly with the recreated key.
        assertEquals(
            NativeEncryptedStore.DecryptResult.Success(recoveredPayload),
            NativeEncryptedStore.getEncryptedStringDetailed(prefs, slotKey)
        )
    }
}
