package com.usesenko.app.browser

import android.net.Uri
import android.webkit.CookieManager
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.coroutines.resume

/** Cookie operations retain the browser's native acceptance rules. */
internal object BrowserCookieActions {
    fun read(url: String, keywords: List<String>?, fuzzy: Boolean): BrowserActionResult {
        val header = CookieManager.getInstance().getCookie(url)
        if (header.isNullOrBlank()) return BrowserActionResult("No cookies set for $url")
        val rows = header.split(';').filter { '=' in it }.map { piece ->
            piece.substringBefore('=').trim() to piece.substringAfter('=').trim()
        }
        val selected = rows.filter { (name, _) ->
            keywords.isNullOrEmpty() || if (fuzzy) keywords.all { name.contains(it, ignoreCase = true) }
            else keywords.any { name.equals(it, ignoreCase = true) }
        }
        return BrowserActionResult(buildString {
            append("Cookies for $url (${selected.size} of ${rows.size}):")
            selected.forEach { (name, value) -> append("\n  $name = $value") }
        })
    }

    /** Sets [rows] for [requestedUrl], or for the open page when the caller names no URL. */
    suspend fun write(pageUrl: String, requestedUrl: String?, rows: List<Map<String, Any?>>?): BrowserActionResult {
        if (rows == null) return BrowserActionResult.error("set_cookies: 'cookies' must be a JSON array of cookie objects (e.g. [{\"name\":\"foo\",\"value\":\"bar\"}]). It was missing or could not be parsed — if you passed it as a string, ensure it is valid JSON; from the CLI prefer --cookies-file <path> to avoid shell escaping.")
        if (rows.isEmpty()) return BrowserActionResult.error("set_cookies: 'cookies' array is empty — provide at least one {name, value} object.")
        val target = requestedUrl ?: pageUrl
        val targetHost = Uri.parse(target).host.orEmpty()
        val accepted = ArrayList<String>()
        val rejected = ArrayList<String>()
        val domains = sortedSetOf<String>()
        val manager = CookieManager.getInstance()
        for (row in rows) {
            val name = text(row, "name")
            val data = text(row, "value")
            if (name.isNullOrEmpty() || data == null) { rejected.add("(missing name/value)"); continue }
            val secure = flag(row, "secure")
            val domain = text(row, "domain") ?: targetHost
            val sameSite = try {
                CookieSameSite.attribute(text(row, "sameSite", "same_site"), secure)
            } catch (invalid: IllegalArgumentException) {
                rejected.add("$name (${invalid.message})")
                continue
            }
            val cookie = buildString {
                append("$name=$data")
                if (domain.isNotEmpty()) append("; Domain=$domain")
                append("; Path=${text(row, "path") ?: "/"}")
                if (secure) append("; Secure")
                // Cookie file imports write http_only; browser exports write httpOnly.
                if (flag(row, "http_only", "httpOnly")) append("; HttpOnly")
                // Zero or a negative time marks a session cookie, which carries no expiry.
                val seconds = text(row, "expires", "expirationDate")?.toDoubleOrNull()
                if (seconds != null && seconds.isFinite() && seconds > 0) {
                    val format = SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss 'GMT'", Locale.US)
                    format.timeZone = TimeZone.getTimeZone("GMT")
                    append("; Expires=${format.format(Date((seconds * 1000).toLong()))}")
                }
                append(sameSite)
            }
            val stored = try {
                withContext(Dispatchers.Main) {
                    // A cookie store that never answers must not hold the tool call open.
                    withTimeoutOrNull(5_000) {
                        suspendCancellableCoroutine<Boolean> { waiter ->
                            manager.setCookie(target, cookie) { if (waiter.isActive) waiter.resume(it) }
                        }
                    } == true
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                rejected.add("$name (${failure.message})")
                continue
            }
            if (stored) { accepted.add(name); domains.add(domain) } else rejected.add("$name (rejected by browser)")
        }
        withContext(Dispatchers.IO) { manager.flush() }
        if (accepted.isEmpty()) return BrowserActionResult.error("set_cookies: no cookies were set (every entry was invalid: ${rejected.joinToString(", ")})")
        return BrowserActionResult(buildString {
            append("Set ${accepted.size} cookie(s) for ${domains.joinToString(", ")}: ${accepted.joinToString(", ")}")
            if (rejected.isNotEmpty()) append("\nSkipped ${rejected.size} invalid entry(ies): ${rejected.joinToString(", ")}")
        })
    }

    /** The first of [keys] present in [row]; an exact spelling wins over a differently cased one. */
    private fun field(row: Map<String, Any?>, keys: Array<out String>): Any? {
        val exact = keys.firstOrNull(row::containsKey)
        val value = if (exact != null) row[exact]
        else keys.firstNotNullOfOrNull { key -> row.entries.firstOrNull { it.key.equals(key, ignoreCase = true) } }?.value
        return value.takeUnless { it === JSONObject.NULL }
    }

    private fun text(row: Map<String, Any?>, vararg keys: String): String? = field(row, keys)?.toString()

    private fun flag(row: Map<String, Any?>, vararg keys: String): Boolean = when (val value = field(row, keys)) {
        is Boolean -> value
        is Number -> value.toDouble() != 0.0
        is String -> value.lowercase(Locale.ROOT) in setOf("true", "1", "yes")
        else -> false
    }
}
