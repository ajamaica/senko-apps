package com.usesenko.app.ui.browser

import com.usesenko.app.browser.BrowserSearchFallback
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import java.util.concurrent.TimeUnit

/** Turns address-bar input into a URL: explicit schemes pass through, hosts get https, anything else is a search. */
object BrowserInputResolver {
    private const val SEARCH_URL = "https://www.google.com/search?q="
    private val scheme = Regex("^[a-zA-Z][a-zA-Z0-9+.-]*://")
    private val ipv4 = Regex("^\\d{1,3}(\\.\\d{1,3}){3}$")
    private val hostLabel = Regex("^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$")
    private val tld = Regex("^[a-zA-Z]{2,63}$|^xn--[a-zA-Z0-9-]+$")

    fun resolve(input: String): String? {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) return null
        if (scheme.containsMatchIn(trimmed) || trimmed.startsWith("about:")) return trimmed
        if (looksLikeHost(trimmed)) return "https://$trimmed"
        return searchURL(trimmed)
    }

    /**
     * The search address for [query], byte-identical to iOS's `searchURL(for:)`: UTF-8, every byte percent-encoded
     * (uppercase hex) except the query-allowed ASCII set without `&+=?#`, so a space is `%20`, not `+`.
     */
    fun searchURL(query: String): String = SEARCH_URL + encodeQuery(query.trim())

    private const val QUERY_ALLOWED = "-._~!\$'()*,;:@/"

    internal fun encodeQuery(text: String): String = buildString {
        for (byte in text.toByteArray(Charsets.UTF_8)) {
            val c = (byte.toInt() and 0xFF).toChar()
            if (c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c in QUERY_ALLOWED) append(c)
            else append('%').append("%02X".format(byte.toInt() and 0xFF))
        }
    }

    /** True for `example.com`, `localhost:8080/x`, `192.168.0.1` — never for text with spaces. */
    fun looksLikeHost(input: String): Boolean {
        val trimmed = input.trim()
        if (trimmed.isEmpty() || trimmed.any { it.isWhitespace() }) return false
        val authority = trimmed.substringBefore('/').substringBefore('?').substringBefore('#')
        val host = if (':' in authority) authority.substringBeforeLast(':') else authority
        if (':' in authority) {
            val port = authority.substringAfterLast(':')
            if (port.isEmpty() || port.any { !it.isDigit() }) return false
        }
        if (host.equals("localhost", ignoreCase = true) || ipv4.matches(host)) return true
        val labels = host.split('.')
        if (labels.size < 2 || labels.any { !hostLabel.matches(it) }) return false
        return tld.matches(labels.last())
    }

    /** Display form of a URL's host without `www.`, or null when it has none. */
    fun displayHost(url: String): String? = host(url)?.removePrefix("www.")?.takeIf { it.isNotEmpty() }

    private val authority = Regex("^[a-zA-Z][a-zA-Z0-9+.-]*://([^/?#]*)")

    /**
     * The URL's host as iOS's Foundation `URL.host` reads it, or null when it has none: lenient like Foundation (an
     * underscore in the host, an unencoded space after it), an IPv6 host without its brackets, no user info or port,
     * case kept. Null for no `scheme://`, an empty host, a non-numeric port or a space in the host. Unlike Foundation, a
     * percent-encoded or non-ASCII host is returned as written (Foundation decodes it and gives an IDN host as punycode).
     */
    fun host(url: String): String? {
        val match = authority.find(url) ?: return null
        val hostAndPort = match.groupValues[1].substringAfterLast('@')
        fun portOk(rest: String) = rest.isEmpty() || (rest.startsWith(":") && rest.drop(1).all { it.isDigit() })
        val host = if (hostAndPort.startsWith("[")) {
            val end = hostAndPort.indexOf(']')
            if (end < 0 || !portOk(hostAndPort.substring(end + 1))) return null
            hostAndPort.substring(1, end)
        } else {
            val colon = hostAndPort.lastIndexOf(':')
            if (colon >= 0 && !portOk(hostAndPort.substring(colon))) return null
            if (colon >= 0) hostAndPort.substring(0, colon) else hostAndPort
        }
        return host.takeIf { it.isNotEmpty() && it.none(Char::isWhitespace) }
    }
}

/**
 * Google's search-suggestion endpoint (`client=firefox` returns `[query, [suggestions…]]`), or Bing's, which answers in
 * the same shape, while Google is unreachable.
 */
object BrowserSuggestions {
    private val client by lazy {
        OkHttpClient.Builder()
            .connectTimeout(3, TimeUnit.SECONDS)
            .readTimeout(3, TimeUnit.SECONDS)
            .build()
    }

    fun parse(body: String, limit: Int = 5): List<String> = runCatching {
        val list = JSONArray(body).getJSONArray(1)
        (0 until list.length()).map { list.getString(it).trim() }
            .filter { it.isNotEmpty() }.distinct().take(limit)
    }.getOrDefault(emptyList())

    internal fun requestUrl(query: String): String =
        if (BrowserSearchFallback.defaultEngineIsUnreachable) {
            "https://api.bing.com/osjson.aspx".toHttpUrl().newBuilder().addQueryParameter("query", query).build().toString()
        } else {
            "https://suggestqueries.google.com/complete/search".toHttpUrl().newBuilder()
                .addQueryParameter("client", "firefox")
                .addQueryParameter("q", query)
                .build().toString()
        }

    /** Fails silently: suggestions are optional. */
    suspend fun fetch(query: String): List<String> = withContext(Dispatchers.IO) {
        runCatching {
            client.newCall(Request.Builder().url(requestUrl(query)).build()).execute().use { response ->
                if (!response.isSuccessful) emptyList() else parse(response.body?.string().orEmpty())
            }
        }.getOrDefault(emptyList())
    }
}
