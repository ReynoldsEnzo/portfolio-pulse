package com.portfoliopulse.portfolio_pulse

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.RemoteException
import android.security.keystore.KeyExpiredException
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyNotYetValidException
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import java.security.KeyStore
import java.security.MessageDigest
import java.security.UnrecoverableEntryException
import java.security.UnrecoverableKeyException
import javax.crypto.AEADBadTagException
import javax.crypto.BadPaddingException
import javax.crypto.Cipher
import javax.crypto.IllegalBlockSizeException
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed Android Keystore AES-256-GCM encryption helper for sensitive
 * native SharedPreferences (home-screen widget state and WorkManager background
 * price alerts / DCA reminders).
 *
 * Security design:
 * - Fail-closed: never silently falls back to writing plaintext financial data.
 * - AES-GCM AAD binding (`enc:v2:`): binds every ciphertext to both the Keystore
 *   alias and the caller's storage key context so ciphertexts cannot be swapped
 *   across keys, with backward-compatible read fallback for legacy `enc:v1:`
 *   ciphertexts (automatically upgraded to `enc:v2:` on next write).
 * - Keystore recovery: detects permanent key invalidation/corruption
 *   (`KeyPermanentlyInvalidatedException`, `UnrecoverableKeyException`, etc.),
 *   cleanly deletes & recreates the Keystore entry without crash-loop DoS, and
 *   surfaces a typed [DecryptResult] signal to callers while preserving keys on
 *   transient errors (e.g., locked device / direct boot).
 */
object NativeEncryptedStore {
    internal const val KEYSTORE_PROVIDER = "AndroidKeyStore"
    internal const val KEY_ALIAS = "portfolio_pulse_native_prefs_aes256_v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_BITS = 128
    private const val GCM_IV_BYTES = 12
    private const val PREFIX_V1 = "enc:v1:"
    private const val PREFIX_V2 = "enc:v2:"
    internal const val DEFAULT_AAD_CONTEXT = "default"

    sealed class DecryptResult {
        data class Success(val plaintext: String) : DecryptResult()
        object NotFound : DecryptResult()
        object CorruptedCiphertext : DecryptResult()
        object KeyInvalidated : DecryptResult()
        object TransientError : DecryptResult()
    }

    internal interface KeyProvider {
        fun loadExistingKey(): SecretKey?
        fun loadOrCreateKey(): SecretKey
        fun deleteAndRecreateKey(): SecretKey
    }

    private val androidKeyStoreProvider = object : KeyProvider {
        override fun loadExistingKey(): SecretKey? = synchronized(this@NativeEncryptedStore) {
            val ks = KeyStore.getInstance(KEYSTORE_PROVIDER)
            ks.load(null)
            ks.getKey(KEY_ALIAS, null) as? SecretKey
        }

        override fun loadOrCreateKey(): SecretKey = synchronized(this@NativeEncryptedStore) {
            val ks = KeyStore.getInstance(KEYSTORE_PROVIDER)
            ks.load(null)
            val existing = ks.getKey(KEY_ALIAS, null)
            if (existing is SecretKey) {
                return@synchronized existing
            }
            generateFreshKey()
        }

        override fun deleteAndRecreateKey(): SecretKey = synchronized(this@NativeEncryptedStore) {
            try {
                val ks = KeyStore.getInstance(KEYSTORE_PROVIDER)
                ks.load(null)
                if (ks.containsAlias(KEY_ALIAS)) {
                    ks.deleteEntry(KEY_ALIAS)
                }
            } catch (_: Exception) {
                // Best-effort delete before generating replacement key.
            }
            generateFreshKey()
        }
    }

    private fun generateFreshKey(): SecretKey {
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

    @Synchronized
    fun getOrCreateKey(): SecretKey {
        return try {
            androidKeyStoreProvider.loadOrCreateKey()
        } catch (e: Exception) {
            if (isPermanentKeyInvalidation(e)) {
                androidKeyStoreProvider.deleteAndRecreateKey()
            } else {
                throw e
            }
        }
    }

    internal fun isPermanentKeyInvalidation(error: Throwable): Boolean {
        // First pass: if any exception in the cause chain is a known transient
        // Keystore/Keymaster/lock-state failure, NEVER delete the key.
        var cur: Throwable? = error
        var depth = 0
        while (cur != null && depth < 8) {
            if (cur is UserNotAuthenticatedException ||
                cur is KeyNotYetValidException ||
                cur is KeyExpiredException ||
                cur is RemoteException
            ) {
                return false
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                cur is android.security.KeyStoreException &&
                cur.isTransientFailure
            ) {
                return false
            }
            cur = cur.cause
            depth++
        }

        // Second pass: only genuinely permanent key invalidation or corruption
        // warrants deleting and recreating the Keystore entry (never bare
        // InvalidKeyException, which AOSP uses to wrap transient Keymaster errors).
        cur = error
        depth = 0
        while (cur != null && depth < 8) {
            if (cur is KeyPermanentlyInvalidatedException ||
                cur is UnrecoverableKeyException ||
                cur is UnrecoverableEntryException
            ) {
                return true
            }
            cur = cur.cause
            depth++
        }
        return false
    }

    internal fun buildAad(aadContext: String): ByteArray =
        "$KEY_ALIAS|$aadContext".toByteArray(Charsets.UTF_8)

    internal fun encryptWithKey(
        plaintext: String,
        key: SecretKey,
        aadContext: String = DEFAULT_AAD_CONTEXT
    ): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        require(iv != null && iv.size == GCM_IV_BYTES) {
            "Unexpected GCM IV length: ${iv?.size}"
        }
        cipher.updateAAD(buildAad(aadContext))
        val ciphertext = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        return "$PREFIX_V2${toHex(iv)}:${toHex(ciphertext)}"
    }

    /**
     * Test-only legacy v1 encoder (without AAD) used to verify backward-compatible
     * migration reads of pre-AAD persisted ciphertexts.
     */
    internal fun encryptLegacyV1WithKey(plaintext: String, key: SecretKey): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        require(iv != null && iv.size == GCM_IV_BYTES) {
            "Unexpected GCM IV length: ${iv?.size}"
        }
        val ciphertext = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        return "$PREFIX_V1${toHex(iv)}:${toHex(ciphertext)}"
    }

    private fun decryptWithKeyDetailed(
        encoded: String,
        key: SecretKey,
        aadContext: String
    ): DecryptResult {
        val (useAad, rest) = when {
            encoded.startsWith(PREFIX_V2) -> true to encoded.substring(PREFIX_V2.length)
            encoded.startsWith(PREFIX_V1) -> false to encoded.substring(PREFIX_V1.length)
            else -> return DecryptResult.CorruptedCiphertext
        }
        val sep = rest.indexOf(':')
        if (sep <= 0 || sep >= rest.length - 1) return DecryptResult.CorruptedCiphertext
        val iv = fromHex(rest.substring(0, sep)) ?: return DecryptResult.CorruptedCiphertext
        val ciphertext = fromHex(rest.substring(sep + 1)) ?: return DecryptResult.CorruptedCiphertext
        if (iv.size != GCM_IV_BYTES || ciphertext.size < GCM_TAG_BITS / 8) {
            return DecryptResult.CorruptedCiphertext
        }
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            if (useAad) {
                cipher.updateAAD(buildAad(aadContext))
            }
            val plainBytes = cipher.doFinal(ciphertext)
            DecryptResult.Success(String(plainBytes, Charsets.UTF_8))
        } catch (_: AEADBadTagException) {
            DecryptResult.CorruptedCiphertext
        } catch (_: BadPaddingException) {
            DecryptResult.CorruptedCiphertext
        } catch (_: IllegalBlockSizeException) {
            DecryptResult.CorruptedCiphertext
        }
    }

    internal fun decryptWithKey(
        encoded: String,
        key: SecretKey,
        aadContext: String = DEFAULT_AAD_CONTEXT
    ): String? {
        return try {
            (decryptWithKeyDetailed(encoded, key, aadContext) as? DecryptResult.Success)?.plaintext
        } catch (_: Exception) {
            null
        }
    }

    internal fun encryptWithProvider(
        plaintext: String,
        aadContext: String = DEFAULT_AAD_CONTEXT,
        keyProvider: KeyProvider = androidKeyStoreProvider
    ): String {
        return try {
            encryptWithKey(plaintext, keyProvider.loadOrCreateKey(), aadContext)
        } catch (e: Exception) {
            if (isPermanentKeyInvalidation(e)) {
                val freshKey = keyProvider.deleteAndRecreateKey()
                encryptWithKey(plaintext, freshKey, aadContext)
            } else {
                throw e
            }
        }
    }

    internal fun decryptDetailedWithProvider(
        encoded: String?,
        aadContext: String = DEFAULT_AAD_CONTEXT,
        keyProvider: KeyProvider = androidKeyStoreProvider
    ): DecryptResult {
        if (encoded.isNullOrEmpty()) return DecryptResult.NotFound
        return try {
            val key = keyProvider.loadExistingKey() ?: return DecryptResult.KeyInvalidated
            decryptWithKeyDetailed(encoded, key, aadContext)
        } catch (e: Exception) {
            if (isPermanentKeyInvalidation(e)) {
                try {
                    keyProvider.deleteAndRecreateKey()
                } catch (_: Exception) {
                    // Best-effort key reset; still surface KeyInvalidated to caller.
                }
                DecryptResult.KeyInvalidated
            } else {
                DecryptResult.TransientError
            }
        }
    }

    fun encrypt(plaintext: String, aadContext: String = DEFAULT_AAD_CONTEXT): String =
        encryptWithProvider(plaintext, aadContext, androidKeyStoreProvider)

    fun decryptDetailed(
        encoded: String?,
        aadContext: String = DEFAULT_AAD_CONTEXT
    ): DecryptResult = decryptDetailedWithProvider(encoded, aadContext, androidKeyStoreProvider)

    fun decrypt(encoded: String?, aadContext: String = DEFAULT_AAD_CONTEXT): String? =
        (decryptDetailed(encoded, aadContext) as? DecryptResult.Success)?.plaintext

    fun putEncryptedString(
        prefs: SharedPreferences,
        key: String,
        plaintext: String,
        clearAllOtherKeys: Boolean = false,
        synchronous: Boolean = false
    ) {
        val encrypted = encrypt(plaintext, aadContext = key)
        val editor = prefs.edit()
        if (clearAllOtherKeys) {
            editor.clear()
        }
        editor.putString(key, encrypted)
        if (synchronous) {
            editor.commit()
        } else {
            editor.apply()
        }
    }

    fun getEncryptedStringDetailed(prefs: SharedPreferences, key: String): DecryptResult {
        val raw = prefs.getString(key, null) ?: return DecryptResult.NotFound
        return decryptDetailed(raw, aadContext = key)
    }

    fun getEncryptedString(prefs: SharedPreferences, key: String): String? =
        (getEncryptedStringDetailed(prefs, key) as? DecryptResult.Success)?.plaintext

    fun clearPrefs(context: Context, prefsName: String, synchronous: Boolean = false) {
        val editor = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE).edit().clear()
        if (synchronous) {
            editor.commit()
        } else {
            editor.apply()
        }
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
