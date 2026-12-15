package com.usesenko.app.provider.gemini

import okhttp3.Request

/**
 * How a request to the Gemini API carries its key: in the `x-goog-api-key` header, never as a
 * `?key=` query value, because an address is kept by proxies, servers and crash reports. Shared
 * by chat, the model list, speech and the debug connection test.
 */
internal object GeminiRequests {
    const val KEY_HEADER = "x-goog-api-key"

    /** Adds the key header; none when there is no key (a keyless proxy). */
    fun Request.Builder.geminiKey(key: String?): Request.Builder = apply {
        if (!key.isNullOrEmpty()) header(KEY_HEADER, key)
    }

    /**
     * [base] (which may carry its own query, such as a proxy's tenant) followed by `/` and
     * [path], with [extraQuery] after the base's own query. A fragment on the base is dropped.
     */
    fun url(base: String, path: String, extraQuery: String? = null): String {
        val withoutFragment = base.substringBefore('#')
        val root = withoutFragment.substringBefore('?').trimEnd('/')
        val ownQuery = withoutFragment.substringAfter('?', "").takeIf { it.isNotEmpty() }
        val query = listOfNotNull(ownQuery, extraQuery?.takeIf { it.isNotEmpty() }).joinToString("&")
        return "$root/${path.trimStart('/')}" + if (query.isEmpty()) "" else "?$query"
    }
}
