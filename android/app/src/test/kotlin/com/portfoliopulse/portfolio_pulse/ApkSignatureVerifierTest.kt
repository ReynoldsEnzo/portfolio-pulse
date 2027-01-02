package com.portfoliopulse.portfolio_pulse

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.nio.file.Files

class ApkSignatureVerifierTest {

    private val pkg = "com.portfoliopulse.portfolio_pulse"
    private val certA = "a".repeat(64)
    private val certB = "b".repeat(64)
    private val certC = "c".repeat(64)
    private val certEvil = "e".repeat(64)

    private fun singleSigner(
        digest: String,
        versionCode: Long = 31L,
        packageName: String = pkg,
        history: List<String> = listOf(digest)
    ) = ApkSigningSnapshot(
        packageName = packageName,
        versionCode = versionCode,
        currentSignerDigests = setOf(digest),
        signingHistoryDigests = history,
        hasMultipleSigners = false
    )

    private fun multiSigner(
        digests: Set<String>,
        versionCode: Long = 31L,
        packageName: String = pkg
    ) = ApkSigningSnapshot(
        packageName = packageName,
        versionCode = versionCode,
        currentSignerDigests = digests,
        signingHistoryDigests = emptyList(),
        hasMultipleSigners = true
    )

    @Test
    fun sha256Hex_matchesStandardVector() {
        // SHA-256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
        assertEquals(
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            ApkSignatureVerifier.sha256Hex("abc".toByteArray(Charsets.UTF_8))
        )
    }

    @Test
    fun normalizeSha256Fingerprint_normalizesAndRejectsMalformed() {
        assertNull(ApkSignatureVerifier.normalizeSha256Fingerprint(null))
        assertNull(ApkSignatureVerifier.normalizeSha256Fingerprint(""))
        assertNull(ApkSignatureVerifier.normalizeSha256Fingerprint("   "))

        val colonUpper = (0 until 32).joinToString(":") { "AB" }
        assertEquals("ab".repeat(32), ApkSignatureVerifier.normalizeSha256Fingerprint(colonUpper))

        for (bad in listOf("abc", "z".repeat(64), "a".repeat(63), "a".repeat(65))) {
            try {
                ApkSignatureVerifier.normalizeSha256Fingerprint(bad)
                fail("Expected IllegalArgumentException for malformed fingerprint: $bad")
            } catch (_: IllegalArgumentException) {
                // Expected fail-closed behavior
            }
        }
    }

    @Test
    fun singleSigner_exactMatchSucceedsAndMismatchFails() {
        val installed = singleSigner(certA, versionCode = 31L)
        val matchingApk = singleSigner(certA, versionCode = 32L)
        val attackerApk = singleSigner(certEvil, versionCode = 32L)

        assertTrue(ApkSignatureVerifier.verifySnapshotsMatch(installed, matchingApk))
        assertTrue(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installed,
                matchingApk,
                expectedPinnedCertSha256 = certA.uppercase()
            )
        )
        assertFalse(ApkSignatureVerifier.verifySnapshotsMatch(installed, attackerApk))
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installed,
                attackerApk,
                expectedPinnedCertSha256 = certA
            )
        )
    }

    @Test
    fun versionCode_blocksDowngradeAndSameVersionReplayEvenWithValidSignature() {
        val installed = singleSigner(certA, versionCode = 32L)
        val olderLegitApk = singleSigner(certA, versionCode = 20L)
        val sameVersionApk = singleSigner(certA, versionCode = 32L)
        val zeroVersionApk = singleSigner(certA, versionCode = 0L)
        val newerLegitApk = singleSigner(certA, versionCode = 33L)

        assertFalse(
            "Downgrade to older legitimately signed APK must be rejected",
            ApkSignatureVerifier.verifySnapshotsMatch(installed, olderLegitApk, expectedPinnedCertSha256 = certA)
        )
        assertFalse(
            "Same-version replay APK must be rejected",
            ApkSignatureVerifier.verifySnapshotsMatch(installed, sameVersionApk, expectedPinnedCertSha256 = certA)
        )
        assertFalse(
            "Zero versionCode must be rejected",
            ApkSignatureVerifier.verifySnapshotsMatch(installed, zeroVersionApk, expectedPinnedCertSha256 = certA)
        )
        assertTrue(
            "Strictly newer versionCode with matching cert must succeed",
            ApkSignatureVerifier.verifySnapshotsMatch(installed, newerLegitApk, expectedPinnedCertSha256 = certA)
        )
    }

    @Test
    fun legacyApi23To27_emptyHistoryMatchesSingleAndMultiSignerCorrectly() {
        // API 23-27 GET_SIGNATURES produces empty signingHistoryDigests
        val installedLegacy = singleSigner(certA, versionCode = 31L, history = emptyList())
        val downloadedLegacyOk = singleSigner(certA, versionCode = 32L, history = emptyList())
        val downloadedLegacyBad = singleSigner(certEvil, versionCode = 32L, history = emptyList())

        assertTrue(ApkSignatureVerifier.verifySnapshotsMatch(installedLegacy, downloadedLegacyOk))
        assertTrue(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedLegacy,
                downloadedLegacyOk,
                expectedPinnedCertSha256 = certA
            )
        )
        assertFalse(ApkSignatureVerifier.verifySnapshotsMatch(installedLegacy, downloadedLegacyBad))
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedLegacy,
                downloadedLegacyOk,
                expectedPinnedCertSha256 = certB
            )
        )
    }

    @Test
    fun api28To29Fallback_usesLegacyOnlyWhenSigningInfoIsAbsentNotWhenMalformed() {
        val certBytesA = "cert-der-a".toByteArray(Charsets.UTF_8)
        val certBytesB = "cert-der-b".toByteArray(Charsets.UTF_8)
        val legacySnap = ApkSignatureVerifier.extractSnapshotFromLegacyCertBytes(
            packageName = pkg,
            versionCode = 32L,
            certByteArrays = listOf(certBytesA)
        )
        assertNotNull(legacySnap)

        // Android 9/10 AOSP bug #159537841: signingInfo is null -> fallback to legacy succeeds
        val resolvedFallback = ApkSignatureVerifier.resolveApi28SnapshotWithFallback(
            signingInfoPresent = false,
            signingInfoSnapshot = null,
            legacyFallbackSnapshot = legacySnap
        )
        assertEquals(legacySnap, resolvedFallback)

        // When signingInfo IS present but malformed/rejected -> MUST NOT fall back to legacy!
        val rejectedMalformed = ApkSignatureVerifier.resolveApi28SnapshotWithFallback(
            signingInfoPresent = true,
            signingInfoSnapshot = null,
            legacyFallbackSnapshot = legacySnap
        )
        assertNull(rejectedMalformed)

        // Extractor checks: valid single-signer with v3 lineage vs duplicate/degenerate signers
        val validV3 = ApkSignatureVerifier.extractSnapshotFromSigningInfoParts(
            packageName = pkg,
            versionCode = 32L,
            hasMultipleSigners = false,
            currentSignerCertBytes = listOf(certBytesB),
            hasPastSigningCertificates = true,
            historySignerCertBytes = listOf(certBytesA, certBytesB)
        )
        assertNotNull(validV3)
        assertEquals(2, validV3!!.signingHistoryDigests.size)

        // Reject duplicate signer entries in legacy and SigningInfo extractors
        assertNull(
            ApkSignatureVerifier.extractSnapshotFromLegacyCertBytes(
                packageName = pkg,
                versionCode = 32L,
                certByteArrays = listOf(certBytesA, certBytesA)
            )
        )
        assertNull(
            ApkSignatureVerifier.extractSnapshotFromSigningInfoParts(
                packageName = pkg,
                versionCode = 32L,
                hasMultipleSigners = true,
                currentSignerCertBytes = listOf(certBytesA, certBytesA),
                hasPastSigningCertificates = false,
                historySignerCertBytes = null
            )
        )
        // Reject degenerate hasMultipleSigners=true with only 1 cert
        assertNull(
            ApkSignatureVerifier.extractSnapshotFromSigningInfoParts(
                packageName = pkg,
                versionCode = 32L,
                hasMultipleSigners = true,
                currentSignerCertBytes = listOf(certBytesA),
                hasPastSigningCertificates = false,
                historySignerCertBytes = null
            )
        )
    }

    @Test
    fun crossPackageSubstitution_sameSignerDifferentPackageRejected() {
        val installed = singleSigner(certA, versionCode = 31L, packageName = pkg)
        val otherApp = singleSigner(certA, versionCode = 32L, packageName = "com.example.other_app")

        assertFalse(ApkSignatureVerifier.verifySnapshotsMatch(installed, otherApp))
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installed,
                otherApp,
                expectedPinnedCertSha256 = certA
            )
        )
    }

    @Test
    fun v3KeyRotation_allowsForwardRotationAndPostRotationPinAndBlocksOldKeyRollback() {
        // Forward rotation: installed on CertA -> downloaded rotated to CertB with lineage [CertA, CertB]
        val installedOnA = singleSigner(certA, versionCode = 31L)
        val rotatedToB = singleSigner(certB, versionCode = 32L, history = listOf(certA, certB))

        assertTrue(
            "Valid forward v3 key rotation must succeed",
            ApkSignatureVerifier.verifySnapshotsMatch(installedOnA, rotatedToB)
        )
        assertTrue(
            "Valid forward v3 key rotation from pinned CertA must succeed",
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedOnA,
                rotatedToB,
                expectedPinnedCertSha256 = certA
            )
        )

        // Post-rotation exactMatch (CertB -> CertB) while still carrying root pin CertA in verified lineage
        val installedOnB = singleSigner(certB, versionCode = 32L, history = listOf(certA, certB))
        val nextOnB = singleSigner(certB, versionCode = 33L, history = listOf(certA, certB))
        assertTrue(
            "Post-rotation CertB -> CertB update anchored to root pin CertA must succeed",
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedOnB,
                nextOnB,
                expectedPinnedCertSha256 = certA
            )
        )

        // Multi-step forward rotation [CertA, CertB, CertC]
        val rotatedToC = singleSigner(certC, versionCode = 34L, history = listOf(certA, certB, certC))
        assertTrue(ApkSignatureVerifier.verifySnapshotsMatch(installedOnA, rotatedToC))

        // ANTI-ROLLBACK: App is ALREADY upgraded to CertB (with lineage [CertA, CertB]).
        // Attacker steals old CertA and signs malicious APK with CertA only (even with higher versionCode!) -> REJECTED!
        val rollbackToA = singleSigner(certA, versionCode = 99L, history = listOf(certA))
        assertFalse(
            "Rollback to deprecated CertA must be rejected",
            ApkSignatureVerifier.verifySnapshotsMatch(installedOnB, rollbackToA)
        )
        assertFalse(
            "Rollback to deprecated CertA must be rejected even with pinned CertB",
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedOnB,
                rollbackToA,
                expectedPinnedCertSha256 = certB
            )
        )

        // Tampered/inconsistent history (last element != current signer or duplicate entries) -> REJECTED!
        val badTailHistory = singleSigner(certB, versionCode = 32L, history = listOf(certA, certC))
        assertFalse(ApkSignatureVerifier.verifySnapshotsMatch(installedOnA, badTailHistory))

        val duplicateHistory = singleSigner(certB, versionCode = 32L, history = listOf(certA, certB, certB))
        assertFalse(ApkSignatureVerifier.verifySnapshotsMatch(installedOnA, duplicateHistory))
    }

    @Test
    fun multiSigner_requiresExactSetEqualityAndRejectsDegenerateSubsetSupersetOrPinning() {
        val installedMulti = multiSigner(setOf(certA, certB), versionCode = 31L)

        // Exact same signer set -> allowed when unpinned
        assertTrue(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedMulti,
                multiSigner(setOf(certB, certA), versionCode = 32L)
            )
        )
        // Degenerate multi-signer with only 1 digest -> REJECTED
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                multiSigner(setOf(certA), versionCode = 31L),
                multiSigner(setOf(certA), versionCode = 32L)
            )
        )
        // Missing one signer (subset) -> REJECTED
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedMulti,
                singleSigner(certA, versionCode = 32L)
            )
        )
        // Extra untrusted signer (superset) -> REJECTED
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedMulti,
                multiSigner(setOf(certA, certB, certEvil), versionCode = 32L)
            )
        )
        // Single-signer app receiving multi-signer APK containing its cert + attacker cert -> REJECTED
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                singleSigner(certA, versionCode = 31L),
                multiSigner(setOf(certA, certEvil), versionCode = 32L)
            )
        )
        // Multi-signer APK with single pinned cert -> REJECTED fail-closed
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                installedMulti,
                multiSigner(setOf(certA, certB), versionCode = 32L),
                expectedPinnedCertSha256 = certA
            )
        )
    }

    @Test
    fun nullEmptyAndMalformedInputs_failClosed() {
        val validInstalled = singleSigner(certA, versionCode = 31L)
        val validDownloaded = singleSigner(certA, versionCode = 32L)
        assertFalse(ApkSignatureVerifier.verifySnapshotsMatch(null, validDownloaded))
        assertFalse(ApkSignatureVerifier.verifySnapshotsMatch(validInstalled, null))
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                validInstalled,
                validDownloaded,
                expectedPinnedCertSha256 = "not-valid-hex"
            )
        )
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                ApkSigningSnapshot(pkg, 31L, emptySet(), emptyList(), false),
                validDownloaded
            )
        )
        assertFalse(
            ApkSignatureVerifier.verifySnapshotsMatch(
                validInstalled,
                ApkSigningSnapshot(pkg, 32L, setOf("short"), emptyList(), false)
            )
        )
        assertNull(ApkSignatureVerifier.extractSnapshotFromLegacySignatures(pkg, 32L, null))
        assertNull(ApkSignatureVerifier.extractSnapshotFromLegacySignatures(pkg, 32L, emptyArray()))
        assertNull(ApkSignatureVerifier.extractSnapshotFromLegacySignatures("", 32L, null))
    }

    @Test
    fun isAllowedApkPath_confinesStrictlyToCacheApkUpdatesDirectory() {
        val cacheDir = Files.createTempDirectory("pp_apk_path_test_").toFile()
        try {
            val updatesDir = File(cacheDir, "apk_updates").apply { mkdirs() }
            val goodApk = File(updatesDir, "update_2.0.0.staging.apk").apply { writeBytes(byteArrayOf(1, 2, 3)) }
            val nonApk = File(updatesDir, "update_2.0.0.part").apply { writeBytes(byteArrayOf(1, 2, 3)) }
            val evilSiblingDir = File(cacheDir, "apk_updates_evil").apply { mkdirs() }
            val siblingApk = File(evilSiblingDir, "evil.apk").apply { writeBytes(byteArrayOf(1, 2, 3)) }
            val outsideApk = File(cacheDir, "outside.apk").apply { writeBytes(byteArrayOf(1, 2, 3)) }
            val symlinkEscape = File(updatesDir, "escape.apk")
            Files.createSymbolicLink(symlinkEscape.toPath(), outsideApk.toPath())

            assertTrue(ApkSignatureVerifier.isAllowedApkPath(goodApk, cacheDir))
            assertFalse(ApkSignatureVerifier.isAllowedApkPath(nonApk, cacheDir))
            assertFalse(ApkSignatureVerifier.isAllowedApkPath(updatesDir, cacheDir))
            assertFalse(ApkSignatureVerifier.isAllowedApkPath(siblingApk, cacheDir))
            assertFalse(ApkSignatureVerifier.isAllowedApkPath(outsideApk, cacheDir))
            assertFalse(
                ApkSignatureVerifier.isAllowedApkPath(
                    File(updatesDir, "../outside.apk"),
                    cacheDir
                )
            )
            assertFalse(
                "Symlink inside apk_updates pointing outside must be rejected",
                ApkSignatureVerifier.isAllowedApkPath(symlinkEscape, cacheDir)
            )
        } finally {
            cacheDir.deleteRecursively()
        }
    }
}
