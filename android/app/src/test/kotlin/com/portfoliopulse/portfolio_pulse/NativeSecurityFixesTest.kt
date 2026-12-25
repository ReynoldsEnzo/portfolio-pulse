package com.portfoliopulse.portfolio_pulse

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import javax.crypto.KeyGenerator

class NativeSecurityFixesTest {

    private fun generateTestAes256Key() =
        KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    @Test
    fun nativeEncryptedStore_roundTripsAndHidesPlaintextFinancialData() {
        val key = generateTestAes256Key()
        val sensitivePayload = """{"wealth":"245 890,50 €","plan":"PEA MSCI World","amount":"500,00 €","ticker":"CW8.PA"}"""

        val enc1 = NativeEncryptedStore.encryptWithKey(sensitivePayload, key)
        val enc2 = NativeEncryptedStore.encryptWithKey(sensitivePayload, key)

        assertTrue(enc1.startsWith("enc:v1:"))
        // Randomized IV produces distinct ciphertexts for identical plaintext.
        assertNotEquals(enc1, enc2)
        // Zero plaintext financial leakage in persisted string.
        assertFalse(enc1.contains("245 890"))
        assertFalse(enc1.contains("PEA MSCI World"))
        assertFalse(enc1.contains("500,00"))
        assertFalse(enc1.contains("CW8.PA"))

        assertEquals(sensitivePayload, NativeEncryptedStore.decryptWithKey(enc1, key))
        assertEquals(sensitivePayload, NativeEncryptedStore.decryptWithKey(enc2, key))
    }

    @Test
    fun nativeEncryptedStore_failsClosedOnTamperingOrWrongKey() {
        val key1 = generateTestAes256Key()
        val key2 = generateTestAes256Key()
        val enc = NativeEncryptedStore.encryptWithKey("secret-net-worth", key1)

        // Wrong key must return null.
        assertNull(NativeEncryptedStore.decryptWithKey(enc, key2))

        // Tampered ciphertext character must fail GCM authentication and return null.
        val lastChar = enc.last()
        val flipped = if (lastChar == '0') '1' else '0'
        val tampered = enc.dropLast(1) + flipped
        assertNull(NativeEncryptedStore.decryptWithKey(tampered, key1))

        // Unencrypted plaintext or malformed inputs must be rejected.
        assertNull(NativeEncryptedStore.decryptWithKey("245 890,50 €", key1))
        assertNull(NativeEncryptedStore.decryptWithKey("enc:v1:short:deadbeef", key1))
    }

    @Test
    fun backgroundWorker_cooldownKeysHashSensitivePlanNamesAndAlertIds() {
        val dcaKey = PortfolioPulseBackgroundWorker.dcaCooldownKey("PEA Secret Plan 500 EUR", "2026-12-24")
        val alertKey = PortfolioPulseBackgroundWorker.alertCooldownKey("alert-btc-100k")

        assertTrue(dcaKey.startsWith("cd_dca_"))
        assertFalse(dcaKey.contains("PEA"))
        assertFalse(dcaKey.contains("500"))
        assertTrue(alertKey.startsWith("cd_alert_"))
        assertFalse(alertKey.contains("btc"))
    }

    @Test
    fun safUriValidator_allowsOnlyExternalContentUrisAndRejectsFileAndSelfProvider() {
        val pkg = "com.portfoliopulse.portfolio_pulse"

        assertTrue(
            SafUriValidator.isValidSafUriString(
                "content://com.android.externalstorage.documents/document/primary%3Atest.portfolio",
                pkg
            )
        )
        assertTrue(
            SafUriValidator.isValidSafUriString(
                "content://org.nextcloud.documents/document/1234",
                pkg
            )
        )

        // File URI and other schemes MUST be rejected.
        assertFalse(SafUriValidator.isValidSafUriString("file:///data/data/$pkg/files/vault.portfolio", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("file:///etc/hosts", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("FILE:///data/local/tmp/a", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("android.resource://$pkg/raw/test", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("http://example.com/a.portfolio", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("https://example.com/a.portfolio", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("content:///no-authority/path", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("content://$pkg.fileprovider/apk_updates/a.apk", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("content://$pkg/internal", pkg))
        assertFalse(SafUriValidator.isValidSafUriString(" content://org.syncthing/a.portfolio ", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("content://org.syncthing/a\nb", pkg))
        assertFalse(SafUriValidator.isValidSafUriString("", pkg))
        assertFalse(SafUriValidator.isValidSafUriString(null, pkg))

        assertFalse(SafUriValidator.isValidParsedSafUri("file", "", pkg))
        assertFalse(SafUriValidator.isValidParsedSafUri("content", "$pkg.fileprovider", pkg))
        assertTrue(SafUriValidator.isValidParsedSafUri("content", "com.android.externalstorage.documents", pkg))
    }

    @Test
    fun notifications_redactedLockScreenTextExposesNoFinancialDetails() {
        assertEquals("New portfolio alert", PortfolioPulseNotifications.redactedLockScreenText("en"))
        assertEquals("Neue Portfolio-Benachrichtigung", PortfolioPulseNotifications.redactedLockScreenText("de"))
        assertEquals("Nouvelle alerte de portefeuille", PortfolioPulseNotifications.redactedLockScreenText("fr"))
        // Non-fr/de languages and empty fallback must default to English, not French
        assertEquals("New portfolio alert", PortfolioPulseNotifications.redactedLockScreenText(""))
        assertEquals("New portfolio alert", PortfolioPulseNotifications.redactedLockScreenText("es"))
        assertEquals("Portfolio Pulse Alerts", PortfolioPulseNotifications.channelName("en"))
        assertEquals("Portfolio Pulse Alerts", PortfolioPulseNotifications.channelName(""))
        assertEquals("Portfolio Pulse Alerts", PortfolioPulseNotifications.channelName("ja"))
        assertEquals("Alertes Portfolio Pulse", PortfolioPulseNotifications.channelName("fr"))
        assertEquals("Portfolio Pulse Benachrichtigungen", PortfolioPulseNotifications.channelName("de"))
        assertEquals("Price alerts, DCA reminders and dividends", PortfolioPulseNotifications.channelDescription("en"))
        assertEquals("Price alerts, DCA reminders and dividends", PortfolioPulseNotifications.channelDescription(""))
    }

    @Test
    fun mainActivity_coldStartFlagSecureDefaultsFailClosedAndHonorsExplicitPreference() {
        assertTrue(ColdStartFlagSecurePolicy.shouldEnable(null))
        assertTrue(ColdStartFlagSecurePolicy.shouldEnable(true))
        assertFalse(ColdStartFlagSecurePolicy.shouldEnable(false))
    }

    @Test
    fun safTruncationPolicy_failsClosedOnRegularFilesAndOnlyAllowsConfirmedStreams() {
        // Regular seekable file (statSize >= 0) where truncate fails -> MUST NOT skip truncate!
        assertFalse(
            SafTruncationPolicy.canSkipTruncateOnNonSeekableStream(
                isConfirmedPipeOrSocket = false,
                statSize = 4096L,
                isEspipeErrno = false
            )
        )
        assertFalse(
            SafTruncationPolicy.canSkipTruncateOnNonSeekableStream(
                isConfirmedPipeOrSocket = false,
                statSize = 4096L,
                isEspipeErrno = true
            )
        )
        // Unknown statSize with non-ESPIPE error (e.g. EACCES / EIO) -> MUST NOT skip truncate!
        assertFalse(
            SafTruncationPolicy.canSkipTruncateOnNonSeekableStream(
                isConfirmedPipeOrSocket = false,
                statSize = -1L,
                isEspipeErrno = false
            )
        )
        // Confirmed pipe/socket OR statSize < 0 with ESPIPE -> safe sequential stream write.
        assertTrue(
            SafTruncationPolicy.canSkipTruncateOnNonSeekableStream(
                isConfirmedPipeOrSocket = true,
                statSize = -1L,
                isEspipeErrno = false
            )
        )
        assertTrue(
            SafTruncationPolicy.canSkipTruncateOnNonSeekableStream(
                isConfirmedPipeOrSocket = false,
                statSize = -1L,
                isEspipeErrno = true
            )
        )
    }
}
