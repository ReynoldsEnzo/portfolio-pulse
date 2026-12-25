package com.portfoliopulse.portfolio_pulse

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed Android Keystore AES-256-GCM encryption helper for sensitive
 * native SharedPreferences (home-screen widget state and WorkManager background
 * price alerts / DCA reminders).
 *
 * Fail-closed design: never silently falls back to writing plaintext financial
 * data to SharedPreferences if Keystore operations fail.
 */
object NativeEncryptedStore {
    private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
    private const val KEY_ALIAS = "portfolio_pulse_native_prefs_aes256_v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_BITS = 128
    private const val GCM_IV_BYTES = 12
    private const val PREFIX = "enc:v1:"

    @Synchronized
    fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE_PROVIDER)
        ks.load(null)
        val existing = ks.getKey(KEY_ALIAS, null)
        if (existing is SecretKey) {
            return existing
        }
        val keyGenerator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }

    internal fun encryptWithKey(plaintext: String, key: SecretKey): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        require(iv != null && iv.size == GCM_IV_BYTES) {
            "Unexpected GCM IV length: ${iv?.size}"
        }
        val ciphertext = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        return "$PREFIX${toHex(iv)}:${toHex(ciphertext)}"
    }

    internal fun decryptWithKey(encoded: String, key: SecretKey): String? {
        if (!encoded.startsWith(PREFIX)) return null
        val rest = encoded.substring(PREFIX.length)
        val sep = rest.indexOf(':')
        if (sep <= 0 || sep >= rest.length - 1) return null
        val iv = fromHex(rest.substring(0, sep)) ?: return null
        val ciphertext = fromHex(rest.substring(sep + 1)) ?: return null
        if (iv.size != GCM_IV_BYTES || ciphertext.size < GCM_TAG_BITS / 8) return null
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            val plainBytes = cipher.doFinal(ciphertext)
            String(plainBytes, Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    fun encrypt(plaintext: String): String = encryptWithKey(plaintext, getOrCreateKey())

    fun decrypt(encoded: String?): String? {
        if (encoded.isNullOrEmpty()) return null
        return try {
            decryptWithKey(encoded, getOrCreateKey())
        } catch (_: Exception) {
            null
        }
    }

    fun putEncryptedString(
        prefs: SharedPreferences,
        key: String,
        plaintext: String,
        clearAllOtherKeys: Boolean = false
    ) {
        val encrypted = encrypt(plaintext)
        val editor = prefs.edit()
        if (clearAllOtherKeys) {
            editor.clear()
        }
        editor.putString(key, encrypted).apply()
    }

    fun getEncryptedString(prefs: SharedPreferences, key: String): String? {
        val raw = prefs.getString(key, null) ?: return null
        return decrypt(raw)
    }

    fun clearPrefs(context: Context, prefsName: String) {
        context.getSharedPreferences(prefsName, Context.MODE_PRIVATE).edit().clear().apply()
    }

    fun sha256Hex(input: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
        return toHex(digest)
    }

    internal fun toHex(bytes: ByteArray): String {
        val hexChars = "0123456789abcdef"
        val out = CharArray(bytes.size * 2)
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            out[i * 2] = hexChars[v ushr 4]
            out[i * 2 + 1] = hexChars[v and 0x0F]
        }
        return String(out)
    }

    internal fun fromHex(hex: String): ByteArray? {
        if (hex.length % 2 != 0) return null
        val out = ByteArray(hex.length / 2)
        for (i in out.indices) {
            val hi = Character.digit(hex[i * 2], 16)
            val lo = Character.digit(hex[i * 2 + 1], 16)
            if (hi < 0 || lo < 0) return null
            out[i] = ((hi shl 4) or lo).toByte()
        }
        return out
    }
}
