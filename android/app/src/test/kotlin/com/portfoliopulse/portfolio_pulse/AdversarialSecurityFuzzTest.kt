package com.portfoliopulse.portfolio_pulse

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Random

class AdversarialSecurityFuzzTest {

    private val pkg = "com.portfoliopulse.portfolio_pulse"

    private fun locateSharedSafVectorsFile(): File {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").canonicalFile
        while (dir != null) {
            val candidate = File(dir, "test/fixtures/saf_uri_vectors.json")
            if (candidate.isFile) return candidate
            dir = dir.parentFile
        }
        throw IllegalStateException("Could not locate shared test/fixtures/saf_uri_vectors.json")
    }

    @Test
    fun safUriValidator_matchesEverySharedCrossPlatformJsonVector() {
        val file = locateSharedSafVectorsFile()
        val root = JSONObject(file.readText(Charsets.UTF_8))
        val packageName = root.getString("packageName")
        val vectors = root.getJSONArray("vectors")
        assertTrue("Shared SAF vector file must not be empty", vectors.length() > 0)
        for (i in 0 until vectors.length()) {
            val item = vectors.getJSONObject(i)
            val label = item.getString("label")
            val uri = item.getString("uri")
            val expected = item.getBoolean("valid")
            assertEquals(
                "Shared vector mismatch ($label): $uri",
                expected,
                SafUriValidator.isValidSafUriString(uri, packageName)
            )
        }
    }

    @Test
    fun safUriValidator_blocksZeroPercent40AndUserIdAuthoritySmuggling() {
        val maliciousUris = listOf(
            // Direct 0%40 (percent-encoded '@') targeting this app's FileProvider & package
            "content://0%40$pkg.fileprovider/apk_updates/update.apk",
            "content://0%40$pkg/files/vault.portfolio",
            "content://0%40${pkg.uppercase()}.fileprovider/apk_updates/update.apk",
            "content://10%40$pkg.fileprovider/apk_updates/update.apk",
            "content://999%40$pkg.fileprovider/apk_updates/update.apk",
            // Double-encoded / mixed-case percent-encoding in authority
            "content://0%2540$pkg.fileprovider/apk_updates/update.apk",
            "content://0%252540$pkg.fileprovider/apk_updates/update.apk",
            "content://%30%40$pkg.fileprovider/apk_updates/update.apk",
            // 0%40 targeting external provider (percent-encoding in authority is never valid)
            "content://0%40com.android.externalstorage.documents/document/primary%3Atest.portfolio",
            // Literal user-ID '@' smuggling
            "content://0@$pkg.fileprovider/apk_updates/update.apk",
            "content://10@$pkg/internal",
            "content://0@com.android.externalstorage.documents/document/primary%3Atest.portfolio",
            "content://attacker@$pkg.fileprovider/secret",
            // Percent-encoded dot / character smuggling inside authority
            "content://com%2eportfoliopulse.portfolio_pulse.fileprovider/a.apk",
            "content://com.portfoliopulse.portfolio_pulse%2efileprovider/a.apk",
            // Explicit port & backslash authority confusion
            "content://$pkg.fileprovider:80/apk_updates/a.apk",
            "content://com.android.externalstorage.documents:443/document/1",
            "content://$pkg.fileprovider\\apk_updates/a.apk",
            "content://com.android.externalstorage.documents\\@evil/doc",
            // Control chars, NUL byte, CRLF, whitespace, non-ASCII in authority
            "content://com.android.externalstorage.documents\u0000/doc",
            "content://com.android.externalstorage.documents\r\n/doc",
            "content://com.android.externalstorage.documents /doc",
            "content://com.android.éxternalstorage.documents/doc",
            // Scheme smuggling
            "CONTENT://com.android.externalstorage.documents/doc",
            "content:/com.android.externalstorage.documents/doc",
            "content:///$pkg.fileprovider/a.apk"
        )

        for (uri in maliciousUris) {
            assertFalse("Expected malicious SAF URI to be rejected: $uri", SafUriValidator.isValidSafUriString(uri, pkg))
        }
    }

    @Test
    fun safUriValidator_parsedUriAndDisallowedAuthorityBlockDecodedUserInfo() {
        // Simulates Android Uri.parse("content://0%40<pkg>.fileprovider/...").authority
        // returning the percent-decoded "0@<pkg>.fileprovider".
        val maliciousAuthorities = listOf(
            "0@$pkg.fileprovider",
            "0@$pkg",
            "10@$pkg.fileprovider",
            "0%40$pkg.fileprovider",
            "0%2540$pkg.fileprovider",
            "0@com.android.externalstorage.documents",
            "0%40com.android.externalstorage.documents",
            "$pkg.fileprovider:8080",
            "$pkg:0",
            "$pkg.fileprovider\\foo",
            " $pkg.fileprovider",
            "com.android.externalstorage.documents ",
            ""
        )

        for (auth in maliciousAuthorities) {
            assertFalse(
                "Expected parsed SAF authority to be rejected: '$auth'",
                SafUriValidator.isValidParsedSafUri("content", auth, pkg)
            )
        }

        // Defense in depth: isDisallowedAuthority itself strips userId@ / 0%40 / :port
        assertTrue(SafUriValidator.isDisallowedAuthority("0@$pkg.fileprovider", pkg))
        assertTrue(SafUriValidator.isDisallowedAuthority("0%40$pkg.fileprovider", pkg))
        assertTrue(SafUriValidator.isDisallowedAuthority("10@$pkg", pkg))
        assertTrue(SafUriValidator.isDisallowedAuthority("$pkg.fileprovider:80", pkg))
        assertTrue(SafUriValidator.isDisallowedAuthority("0@$pkg.fileprovider:443", pkg))
    }

    @Test
    fun safUriValidator_allowsLegitimatePercentEncodedPathsWhileFuzzingUnsafeAuthorities() {
        // Percent-encoding in the PATH (like primary%3A...%2F...) is standard for Android SAF
        // and MUST remain accepted when the authority itself is clean and external.
        val validUris = listOf(
            "content://com.android.externalstorage.documents/document/primary%3AFinance%2Fmy%20portfolio.portfolio",
            "content://com.android.providers.downloads.documents/document/msf%3A1000042",
            "content://org.nextcloud.documents/document/a%40b.com%2Fportfolio.portfolio",
            "content://com.google.android.apps.docs.storage/document/acc%3D1%3Bdoc%3Dencoded%3Dabc"
        )
        for (uri in validUris) {
            assertTrue("Expected legitimate SAF URI to be accepted: $uri", SafUriValidator.isValidSafUriString(uri, pkg))
        }

        // Deterministic fuzzing: any generated authority containing '@', '%', '\\', ':',
        // whitespace, or control chars MUST always be rejected.
        val rng = Random(0x5AF_F022L)
        val badChars = charArrayOf('@', '%', '\\', ':', ' ', '\t', '\n', '\r', '\u0000')
        val baseAuthorities = listOf(
            "com.android.externalstorage.documents",
            "org.nextcloud.documents",
            "$pkg.fileprovider",
            pkg
        )
        for (i in 0 until 200) {
            val base = baseAuthorities[rng.nextInt(baseAuthorities.size)]
            val bad = badChars[rng.nextInt(badChars.size)]
            val pos = rng.nextInt(base.length + 1)
            val mutatedAuth = base.substring(0, pos) + bad + base.substring(pos)
            val uri = "content://$mutatedAuth/document/primary%3Atest.portfolio"
            assertFalse("Fuzzed authority must be rejected: $uri", SafUriValidator.isValidSafUriString(uri, pkg))
            assertFalse(
                "Fuzzed parsed authority must be rejected: $mutatedAuth",
                SafUriValidator.isValidParsedSafUri("content", mutatedAuth, pkg)
            )
        }
    }
}
