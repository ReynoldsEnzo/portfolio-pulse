package com.portfoliopulse.portfolio_pulse

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.content.pm.SigningInfo
import android.os.Build
import androidx.annotation.RequiresApi
import java.io.File
import java.security.MessageDigest
import java.util.Locale

/**
 * Immutable snapshot of an installed package's or downloaded APK archive's
 * signing certificate and manifest identity, normalized into lowercase 64-char SHA-256 hex digests.
 */
internal data class ApkSigningSnapshot(
    val packageName: String,
    val versionCode: Long,
    val currentSignerDigests: Set<String>,
    val signingHistoryDigests: List<String>,
    val hasMultipleSigners: Boolean
)

/**
 * Cryptographic APK signing certificate & version verifier that blocks compromised-GitHub-account
 * supply-chain attacks even when both the release APK and `SHA256SUMS.txt` are replaced (or when
 * an attacker replays an older legitimately signed APK under a spoofed release tag).
 *
 * - Uses API 28+ [PackageManager.GET_SIGNING_CERTIFICATES] combined with [PackageManager.GET_SIGNATURES]
 *   on API 28-32 (mitigating AOSP Issue #159537841 where Android 9/10 returned `signingInfo == null`
 *   for archive queries unless `GET_SIGNATURES` was also passed), API 33+ [PackageManager.PackageInfoFlags]
 *   with fallback, and API 23-27 [PackageManager.GET_SIGNATURES].
 * - Enforces package name binding, strict cryptographic `versionCode` anti-downgrade/anti-replay,
 *   strict multi-signer set equality (rejecting duplicate/degenerate signers), forward-only APK
 *   Signature Scheme v3 key rotation lineage checks (blocking old-key rollback), optional
 *   compile-time release certificate SHA-256 pinning, and strict path confinement inside
 *   `cacheDir/apk_updates`.
 */
internal object ApkSignatureVerifier {
    private val sha256HexRegex = Regex("^[0-9a-f]{64}$")

    fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        val hex = StringBuilder(digest.size * 2)
        for (b in digest) {
            val v = b.toInt() and 0xFF
            hex.append("0123456789abcdef"[v ushr 4])
            hex.append("0123456789abcdef"[v and 0x0F])
        }
        return hex.toString()
    }

    /**
     * Normalizes an optional SHA-256 certificate fingerprint (accepting colon-separated
     * or uppercase hex) into lowercase 64-char hex. Returns `null` when blank/null,
     * and throws [IllegalArgumentException] when non-blank yet malformed (fail-closed).
     */
    fun normalizeSha256Fingerprint(raw: String?): String? {
        if (raw == null || raw.isBlank()) return null
        val cleaned = raw
            .replace(":", "")
            .replace(Regex("\\s+"), "")
            .lowercase(Locale.ROOT)
        if (!sha256HexRegex.matches(cleaned)) {
            throw IllegalArgumentException(
                "Malformed SHA-256 signing certificate fingerprint."
            )
        }
        return cleaned
    }

    /**
     * Verifies [apkFile] resolves strictly inside `<cacheDir>/apk_updates/` as a regular `.apk` file.
     */
    fun isAllowedApkPath(apkFile: File, cacheDir: File): Boolean {
        val updatesDir = File(cacheDir, "apk_updates").canonicalFile
        val canonicalApk = apkFile.canonicalFile
        val updatesPrefix = updatesDir.path.trimEnd(File.separatorChar) + File.separator
        return canonicalApk.path.startsWith(updatesPrefix) &&
            canonicalApk.isFile &&
            canonicalApk.name.lowercase(Locale.ROOT).endsWith(".apk")
    }

    /**
     * Extracts a signing snapshot from raw DER certificate byte arrays (used by API 23-27
     * legacy `PackageInfo.signatures` and as AOSP Issue #159537841 fallback on API 28-29).
     * Fails closed (`null`) on blank package name, invalid versionCode, empty array,
     * empty byte elements, or duplicate certificate entries.
     */
    fun extractSnapshotFromLegacyCertBytes(
        packageName: String?,
        versionCode: Long,
        certByteArrays: List<ByteArray>?
    ): ApkSigningSnapshot? {
        if (packageName.isNullOrBlank() || versionCode <= 0L || certByteArrays.isNullOrEmpty()) {
            return null
        }
        val digests = LinkedHashSet<String>(certByteArrays.size)
        for (raw in certByteArrays) {
            if (raw.isEmpty()) return null
            val digest = sha256Hex(raw)
            // Reject duplicate signer entries fail-closed
            if (!digests.add(digest)) return null
        }
        if (digests.isEmpty()) return null
        return ApkSigningSnapshot(
            packageName = packageName,
            versionCode = versionCode,
            currentSignerDigests = digests,
            signingHistoryDigests = emptyList(),
            hasMultipleSigners = digests.size > 1
        )
    }

    /**
     * Extracts a signing snapshot from API 23-27 legacy [PackageInfo.signatures].
     * Fails closed (`null`) if package name is blank, versionCode <= 0, or any signature is missing/empty/duplicate.
     */
    fun extractSnapshotFromLegacySignatures(
        packageName: String?,
        versionCode: Long,
        signatures: Array<out Signature>?
    ): ApkSigningSnapshot? {
        if (signatures == null || signatures.isEmpty()) return null
        return extractSnapshotFromLegacyCertBytes(
            packageName = packageName,
            versionCode = versionCode,
            certByteArrays = signatures.map { it.toByteArray() }
        )
    }

    /**
     * Extracts a signing snapshot from normalized API 28+ [SigningInfo] components.
     * Pure JVM-testable helper shared by [extractSnapshotFromSigningInfo].
     */
    fun extractSnapshotFromSigningInfoParts(
        packageName: String?,
        versionCode: Long,
        hasMultipleSigners: Boolean,
        currentSignerCertBytes: List<ByteArray>?,
        hasPastSigningCertificates: Boolean,
        historySignerCertBytes: List<ByteArray>?
    ): ApkSigningSnapshot? {
        if (packageName.isNullOrBlank() || versionCode <= 0L || currentSignerCertBytes.isNullOrEmpty()) {
            return null
        }
        val currentDigests = LinkedHashSet<String>(currentSignerCertBytes.size)
        for (raw in currentSignerCertBytes) {
            if (raw.isEmpty()) return null
            val digest = sha256Hex(raw)
            // Reject duplicate signer entries fail-closed
            if (!currentDigests.add(digest)) return null
        }
        if (hasMultipleSigners) {
            if (currentDigests.size < 2) return null
            return ApkSigningSnapshot(
                packageName = packageName,
                versionCode = versionCode,
                currentSignerDigests = currentDigests,
                signingHistoryDigests = emptyList(),
                hasMultipleSigners = true
            )
        }
        if (currentDigests.size != 1) return null

        val historyDigests: List<String> = if (hasPastSigningCertificates) {
            if (historySignerCertBytes.isNullOrEmpty()) return null
            val list = ArrayList<String>(historySignerCertBytes.size)
            for (raw in historySignerCertBytes) {
                if (raw.isEmpty()) return null
                list.add(sha256Hex(raw))
            }
            if (list.last() != currentDigests.single()) return null
            if (list.toSet().size != list.size) return null
            list
        } else {
            listOf(currentDigests.single())
        }

        return ApkSigningSnapshot(
            packageName = packageName,
            versionCode = versionCode,
            currentSignerDigests = currentDigests,
            signingHistoryDigests = historyDigests,
            hasMultipleSigners = false
        )
    }

    /**
     * Extracts a signing snapshot from API 28+ [SigningInfo], preserving multi-signer
     * status and verified APK Signature Scheme v3 signing certificate lineage.
     */
    @RequiresApi(Build.VERSION_CODES.P)
    fun extractSnapshotFromSigningInfo(
        packageName: String?,
        versionCode: Long,
        signingInfo: SigningInfo?
    ): ApkSigningSnapshot? {
        if (signingInfo == null) return null
        val currentSigs = signingInfo.apkContentsSigners ?: return null
        val hasPast = signingInfo.hasPastSigningCertificates()
        val histSigs = if (hasPast) signingInfo.signingCertificateHistory else null
        return extractSnapshotFromSigningInfoParts(
            packageName = packageName,
            versionCode = versionCode,
            hasMultipleSigners = signingInfo.hasMultipleSigners(),
            currentSignerCertBytes = currentSigs.map { it.toByteArray() },
            hasPastSigningCertificates = hasPast,
            historySignerCertBytes = histSigs?.map { it.toByteArray() }
        )
    }

    /**
     * Resolves an API 28+ snapshot with fallback to legacy signatures ONLY when
     * `signingInfoSnapshot` is `null` (mitigating AOSP Issue #159537841 on Android 9/10
     * where `getPackageArchiveInfo` left `signingInfo == null`). If `signingInfo` WAS
     * present but invalid/malformed, callers must NOT fall back to legacy signatures.
     */
    fun resolveApi28SnapshotWithFallback(
        signingInfoPresent: Boolean,
        signingInfoSnapshot: ApkSigningSnapshot?,
        legacyFallbackSnapshot: ApkSigningSnapshot?
    ): ApkSigningSnapshot? {
        return if (signingInfoPresent) {
            signingInfoSnapshot
        } else {
            legacyFallbackSnapshot
        }
    }

    /**
     * Pure fail-closed verification policy comparing the currently installed app's
     * signing snapshot against a downloaded APK archive's signing snapshot (and optional
     * compile-time pinned release signing certificate SHA-256).
     */
    fun verifySnapshotsMatch(
        installed: ApkSigningSnapshot?,
        downloaded: ApkSigningSnapshot?,
        expectedPinnedCertSha256: String? = null
    ): Boolean {
        val pinned = try {
            normalizeSha256Fingerprint(expectedPinnedCertSha256)
        } catch (_: IllegalArgumentException) {
            return false
        }

        if (installed == null || downloaded == null) return false
        if (installed.packageName.isBlank() || installed.packageName != downloaded.packageName) {
            return false
        }
        // Cryptographic anti-downgrade & anti-replay check on manifest versionCode
        // (covered by APK signature; blocks replaying older legitimately signed APKs under a fake tag)
        if (installed.versionCode <= 0L || downloaded.versionCode <= installed.versionCode) {
            return false
        }
        if (installed.currentSignerDigests.isEmpty() || downloaded.currentSignerDigests.isEmpty()) {
            return false
        }
        if (installed.currentSignerDigests.any { !sha256HexRegex.matches(it) } ||
            downloaded.currentSignerDigests.any { !sha256HexRegex.matches(it) } ||
            downloaded.signingHistoryDigests.any { !sha256HexRegex.matches(it) }
        ) {
            return false
        }

        // Multi-signer policy: require BOTH installed and downloaded APKs to be valid
        // multi-signer (>= 2 distinct signers) with the exact same signer set.
        // Single-cert pinning cannot authorize a multi-signer APK.
        if (installed.hasMultipleSigners || downloaded.hasMultipleSigners) {
            if (!installed.hasMultipleSigners || !downloaded.hasMultipleSigners) {
                return false
            }
            if (installed.currentSignerDigests.size < 2 || downloaded.currentSignerDigests.size < 2) {
                return false
            }
            if (pinned != null) {
                return false
            }
            return installed.currentSignerDigests == downloaded.currentSignerDigests
        }

        // Single-signer policy
        if (installed.currentSignerDigests.size != 1 || downloaded.currentSignerDigests.size != 1) {
            return false
        }
        val installedCurrent = installed.currentSignerDigests.single()
        val downloadedCurrent = downloaded.currentSignerDigests.single()

        val exactMatch = downloadedCurrent == installedCurrent

        // Forward-only APK Signature Scheme v3 key rotation:
        // Downloaded APK has a verified lineage `[..., installedCurrent, ..., downloadedCurrent]`
        // with distinct certificates ending in `downloadedCurrent`. Old compromised keys
        // cannot roll back an app already upgraded to a newer key because we strictly check
        // `installedCurrent` (never `installed.signingHistoryDigests`).
        val history = downloaded.signingHistoryDigests
        val hasDistinctLineage = history.size >= 2 &&
            history.last() == downloadedCurrent &&
            history.toSet().size == history.size
        val installedIndexInHistory = if (hasDistinctLineage) history.indexOf(installedCurrent) else -1
        val validForwardRotation = hasDistinctLineage &&
            installedIndexInHistory >= 0 &&
            installedIndexInHistory < history.lastIndex

        if (!exactMatch && !validForwardRotation) {
            return false
        }

        if (pinned != null) {
            val pinnedMatchesCurrent = downloadedCurrent == pinned
            // Because `!exactMatch && !validForwardRotation` already rejected rollbacks,
            // allowing `pinned` in a verified distinct lineage ending in `downloadedCurrent`
            // supports both initial rotation (A -> B under pin A) and post-rotation updates
            // (B -> B under root pin A) while rejecting unanchored keys.
            val pinnedInVerifiedLineage = hasDistinctLineage && history.contains(pinned)
            if (!pinnedMatchesCurrent && !pinnedInVerifiedLineage) {
                return false
            }
        }

        return true
    }

    /**
     * End-to-end Android check: confines [apkPath] to `.apk` files under `<cacheDir>/apk_updates/`,
     * loads signing certificates and version codes for both the running app and the downloaded
     * APK via [PackageManager], and verifies they match under [verifySnapshotsMatch].
     */
    fun verifyApkMatchesInstalled(
        context: Context,
        apkPath: String,
        expectedCertSha256: String? = null
    ): Boolean {
        val apkFile = File(apkPath)
        if (!isAllowedApkPath(apkFile, context.cacheDir)) {
            throw SecurityException("Chemin APK non autorisé.")
        }
        val canonicalApkPath = apkFile.canonicalPath
        val pm = context.packageManager
        val installedInfo = getInstalledPackageInfoForSigning(pm, context.packageName)
        val archiveInfo = getArchivePackageInfoForSigning(pm, canonicalApkPath)
        val installedSnapshot = extractSnapshot(installedInfo)
        val downloadedSnapshot = extractSnapshot(archiveInfo)
        return verifySnapshotsMatch(
            installed = installedSnapshot,
            downloaded = downloadedSnapshot,
            expectedPinnedCertSha256 = expectedCertSha256
        )
    }

    private fun extractVersionCode(pkgInfo: PackageInfo): Long {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkgInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            pkgInfo.versionCode.toLong()
        }
    }

    private fun getInstalledPackageInfoForSigning(
        pm: PackageManager,
        pkgName: String
    ): PackageInfo? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val info = pm.getPackageInfo(
                    pkgName,
                    PackageManager.PackageInfoFlags.of(
                        PackageManager.GET_SIGNING_CERTIFICATES.toLong()
                    )
                )
                if (info.signingInfo != null) {
                    info
                } else {
                    @Suppress("DEPRECATION")
                    val combined = (PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES).toLong()
                    pm.getPackageInfo(pkgName, PackageManager.PackageInfoFlags.of(combined))
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(
                    pkgName,
                    PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES
                )
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(pkgName, PackageManager.GET_SIGNATURES)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun getArchivePackageInfoForSigning(
        pm: PackageManager,
        canonicalApkPath: String
    ): PackageInfo? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val info = pm.getPackageArchiveInfo(
                    canonicalApkPath,
                    PackageManager.PackageInfoFlags.of(
                        PackageManager.GET_SIGNING_CERTIFICATES.toLong()
                    )
                )
                if (info != null && info.signingInfo != null) {
                    info
                } else {
                    @Suppress("DEPRECATION")
                    val combined = (PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES).toLong()
                    pm.getPackageArchiveInfo(
                        canonicalApkPath,
                        PackageManager.PackageInfoFlags.of(combined)
                    )
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                // Include GET_SIGNATURES alongside GET_SIGNING_CERTIFICATES on API 28-32 to
                // work around AOSP Issue #159537841 (Android 9/10 omitted collectCertificates()
                // unless GET_SIGNATURES was present, leaving signingInfo == null).
                @Suppress("DEPRECATION")
                pm.getPackageArchiveInfo(
                    canonicalApkPath,
                    PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES
                )
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageArchiveInfo(canonicalApkPath, PackageManager.GET_SIGNATURES)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun extractSnapshot(pkgInfo: PackageInfo?): ApkSigningSnapshot? {
        if (pkgInfo == null) return null
        val versionCode = extractVersionCode(pkgInfo)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = pkgInfo.signingInfo
            val signingInfoSnapshot = if (signingInfo != null) {
                extractSnapshotFromSigningInfo(pkgInfo.packageName, versionCode, signingInfo)
            } else {
                null
            }
            @Suppress("DEPRECATION")
            val legacyFallback = if (signingInfo == null) {
                extractSnapshotFromLegacySignatures(pkgInfo.packageName, versionCode, pkgInfo.signatures)
            } else {
                null
            }
            resolveApi28SnapshotWithFallback(
                signingInfoPresent = signingInfo != null,
                signingInfoSnapshot = signingInfoSnapshot,
                legacyFallbackSnapshot = legacyFallback
            )
        } else {
            @Suppress("DEPRECATION")
            extractSnapshotFromLegacySignatures(pkgInfo.packageName, versionCode, pkgInfo.signatures)
        }
    }
}
