package com.portfoliopulse.portfolio_pulse

/**
 * Validates Android Storage Access Framework (SAF) URIs before passing them to
 * [android.content.ContentResolver].
 *
 * Android's ContentResolver accepts `file://` URIs directly, which would let a
 * tampered or corrupted `safUri` entry read or overwrite internal app files.
 * Only external `content://` URIs with a non-empty authority outside this app's
 * own provider namespace (e.g. its FileProvider) are accepted.
 */
object SafUriValidator {
    const val SCHEME_CONTENT = "content"

    fun isValidParsedSafUri(
        scheme: String?,
        authority: String?,
        packageName: String
    ): Boolean {
        if (scheme != SCHEME_CONTENT) return false
        val auth = authority?.trim()
        if (auth.isNullOrEmpty()) return false
        if (isDisallowedAuthority(auth, packageName)) return false
        return true
    }

    fun isDisallowedAuthority(authority: String, packageName: String): Boolean {
        val pkg = packageName.trim()
        if (pkg.isEmpty()) return false
        return authority.equals(pkg, ignoreCase = true) ||
            authority.startsWith("$pkg.", ignoreCase = true)
    }

    /**
     * Pure-JVM validation of a raw SAF URI string (compatible with Android
     * `content://` URIs whose path segments may contain provider-specific
     * characters). Rejects control characters, whitespace padding, non-`content`
     * schemes (`file://`, `android.resource://`, `http://`, etc.), empty
     * authorities (`content:///...`), and this app's own authorities.
     */
    fun isValidSafUriString(uriStr: String?, packageName: String): Boolean {
        if (uriStr.isNullOrEmpty()) return false
        if (uriStr != uriStr.trim()) return false
        if (uriStr.any { it.code < 0x20 || it.code == 0x7F }) return false
        val prefix = "$SCHEME_CONTENT://"
        if (!uriStr.startsWith(prefix)) return false
        val afterPrefix = uriStr.substring(prefix.length)
        val endAuth = afterPrefix.indexOfFirst { it == '/' || it == '?' || it == '#' }
        val authority = if (endAuth < 0) afterPrefix else afterPrefix.substring(0, endAuth)
        if (authority.isEmpty() || authority.any { it.isWhitespace() || it == '@' }) {
            return false
        }
        return isValidParsedSafUri(SCHEME_CONTENT, authority, packageName)
    }
}
