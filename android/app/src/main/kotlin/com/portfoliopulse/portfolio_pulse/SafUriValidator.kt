package com.portfoliopulse.portfolio_pulse

/**
 * Validates Android Storage Access Framework (SAF) URIs before passing them to
 * [android.content.ContentResolver].
 *
 * Android's ContentResolver accepts `file://` URIs directly and also strips
 * multi-user prefixes (`<userId>@`, including percent-encoded `0%40` after
 * `Uri.parse()` decodes the authority), which would let a tampered `safUri`
 * read or overwrite internal app files or reach this app's own FileProvider.
 * Only external `content://` URIs with a plain, non-empty authority outside
 * this app's provider namespace are accepted.
 */
object SafUriValidator {
    const val SCHEME_CONTENT = "content"

    /**
     * Rejects empty authorities, whitespace, control/non-ASCII characters,
     * user-info prefixes (`@`), percent-encoding (`%`, e.g. `0%40` / `0%2540`),
     * backslashes (`\`), and explicit ports (`:`).
     */
    private fun hasUnsafeAuthorityChars(authority: String): Boolean {
        if (authority.isEmpty()) return true
        return authority.any { ch ->
            ch.code < 0x21 ||
                ch.code > 0x7E ||
                ch.isWhitespace() ||
                ch == '@' ||
                ch == '%' ||
                ch == '\\' ||
                ch == ':' ||
                ch == '/' ||
                ch == '?' ||
                ch == '#'
        }
    }

    fun isValidParsedSafUri(
        scheme: String?,
        authority: String?,
        packageName: String
    ): Boolean {
        if (scheme != SCHEME_CONTENT) return false
        if (authority.isNullOrEmpty() || authority != authority.trim()) return false
        if (hasUnsafeAuthorityChars(authority)) return false
        if (isDisallowedAuthority(authority, packageName)) return false
        return true
    }

    fun isDisallowedAuthority(authority: String, packageName: String): Boolean {
        val pkg = packageName.trim()
        if (pkg.isEmpty()) return false
        // Defense in depth: strip any user-id prefix (`0@`, `10@`, or percent-encoded `0%40`)
        // and any `:port` suffix before matching against this app's package namespace.
        val normalized = authority
            .trim()
            .replace("%40", "@", ignoreCase = true)
            .substringAfterLast('@')
            .substringBefore(':')
        return normalized.equals(pkg, ignoreCase = true) ||
            normalized.startsWith("$pkg.", ignoreCase = true)
    }

    /**
     * Pure-JVM validation of a raw SAF URI string (compatible with Android
     * `content://` URIs whose path segments may contain provider-specific
     * characters). Rejects control characters, whitespace padding, non-`content`
     * schemes (`file://`, `android.resource://`, `http://`, etc.), empty
     * authorities (`content:///...`), user-ID / percent-encoded authority
     * smuggling (`0@`, `0%40`, `0%2540`), and this app's own authorities.
     */
    fun isValidSafUriString(uriStr: String?, packageName: String): Boolean {
        if (uriStr.isNullOrEmpty()) return false
        if (uriStr != uriStr.trim()) return false
        if (uriStr.any { it.code < 0x20 || it.code == 0x7F }) return false
        val prefix = "$SCHEME_CONTENT://"
        if (!uriStr.startsWith(prefix)) return false
        val afterPrefix = uriStr.substring(prefix.length)
        val endAuth = afterPrefix.indexOfFirst { it == '/' || it == '?' || it == '#' || it == '\\' }
        val authority = if (endAuth < 0) afterPrefix else afterPrefix.substring(0, endAuth)
        if (endAuth >= 0 && afterPrefix[endAuth] == '\\') return false
        if (hasUnsafeAuthorityChars(authority)) return false
        return isValidParsedSafUri(SCHEME_CONTENT, authority, packageName)
    }
}
