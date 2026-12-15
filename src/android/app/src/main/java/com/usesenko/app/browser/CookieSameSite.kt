package com.usesenko.app.browser

/** Normalize browser-export spellings without silently weakening cookie policy. */
internal object CookieSameSite {
    fun attribute(value: String?, secure: Boolean): String {
        val policy = when (value?.trim()?.lowercase(java.util.Locale.ROOT)) {
            null, "", "unspecified" -> return ""
            "strict" -> "Strict"
            "lax" -> "Lax"
            "none", "no_restriction" -> "None"
            else -> throw IllegalArgumentException("SameSite must be Strict, Lax or None")
        }
        require(policy != "None" || secure) { "SameSite=None requires secure=true" }
        return "; SameSite=$policy"
    }
}
