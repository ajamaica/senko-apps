package com.usesenko.app.browser

/**
 * Where a web search goes when its engine cannot be reached. Some networks drop every packet to Google or DuckDuckGo
 * (mainland China does), so the same search is run on Bing, which those networks carry. iOS twin: BrowserSearchFallback.
 */
internal object BrowserSearchFallback {
    const val FALLBACK_HOST = "www.bing.com"
    /** How long an engine that did not answer is skipped without trying it again. */
    const val MEMORY_MS = 600_000L

    private val address = Regex("^(https?)://([^/?#]*)([^?#]*)(?:\\?([^#]*))?", RegexOption.IGNORE_CASE)

    /** The host of an http(s) address, lowercase and without user or port; null for anything else. */
    fun host(url: String): String? = address.find(url.trim())?.groupValues?.get(2)
        ?.substringAfterLast('@')?.substringBefore(':')?.lowercase()?.takeIf { it.isNotEmpty() }

    /** The Bing address for a Google or DuckDuckGo search or home page; null for anything else. */
    fun alternative(url: String): String? {
        val parts = address.find(url.trim())?.groupValues ?: return null
        val host = host(url) ?: return null
        if (!isSearchEngine(host)) return null
        val path = parts[3].removeSuffix("/")
        // The query is carried over still encoded, so `+` and `%2B` keep their meaning.
        val query = parts[4].split('&').firstOrNull { it.startsWith("q=") }?.removePrefix("q=").orEmpty().replace(" ", "+")
        return when {
            path.isEmpty() && query.isEmpty() -> "https://$FALLBACK_HOST/"
            query.isNotEmpty() && path in setOf("", "/search", "/html", "/lite") -> "https://$FALLBACK_HOST/search?q=$query"
            else -> null
        }
    }

    /** `google.com`, `www.google.co.jp`, `google.com.hk`, `duckduckgo.com`, `html.duckduckgo.com`. */
    fun isSearchEngine(host: String): Boolean {
        if (host == "duckduckgo.com" || host.endsWith(".duckduckgo.com")) return true
        val labels = host.split('.').let { if (it.firstOrNull() == "www") it.drop(1) else it }
        if (labels.firstOrNull() != "google") return false
        // google.<tld>, or a country form such as google.co.jp and google.com.hk.
        return labels.size == 2 || (labels.size == 3 && labels[1] in setOf("co", "com") && labels[2].length == 2)
    }

    private val unreachable = HashMap<String, Long>()

    /** Remembers that [host] did not answer, so the next search skips the wait. */
    @Synchronized
    fun noteUnreachable(host: String, now: Long = System.currentTimeMillis()) {
        unreachable[host.lowercase()] = now + MEMORY_MS
    }

    @Synchronized
    fun isKnownUnreachable(host: String, now: Long = System.currentTimeMillis()): Boolean {
        val until = unreachable[host.lowercase()] ?: return false
        if (until > now) return true
        unreachable.remove(host.lowercase())
        return false
    }

    /** Whether the address bar's own engine was just found unreachable (its suggestions then come from the fallback). */
    val defaultEngineIsUnreachable: Boolean get() = isKnownUnreachable("www.google.com")

    @Synchronized
    fun forget() = unreachable.clear()
}

/** How a `navigate` load ended. */
internal sealed interface NavigationOutcome {
    data object Finished : NavigationOutcome
    /** The site answered, but the page was still loading at the limit. */
    data object TimedOut : NavigationOutcome
    /** The site sent nothing within the response limit. */
    data object NoResponse : NavigationOutcome
    /** The connection itself failed; [reason] is WebView's description. */
    data class Failed(val reason: String) : NavigationOutcome

    val reached: Boolean get() = this is Finished || this is TimedOut
}

/**
 * `navigate` on a network that may not carry the site. A search engine that is not reached gets one try; the same
 * search then runs on the fallback engine, and later searches go there directly. iOS twin: BrowserUseManager.navigate.
 */
internal object BrowserReach {
    /** Where the navigation ended: the [outcome] of loading [target], with a [detour] note when it is not the address asked for. */
    data class Landing(val outcome: NavigationOutcome, val target: String, val detour: String?)

    suspend fun open(
        url: String,
        fallback: (String) -> String? = BrowserSearchFallback::alternative,
        load: suspend (String) -> NavigationOutcome,
    ): Landing {
        val host = BrowserSearchFallback.host(url)
        val other = fallback(url)
        if (other != null && host != null && BrowserSearchFallback.isKnownUnreachable(host)) {
            return Landing(load(other), other, detourNote(url, other))
        }
        val first = load(url)
        if (!first.reached && other != null) {
            val second = load(other)
            if (second.reached) {
                if (host != null) BrowserSearchFallback.noteUnreachable(host)
                return Landing(second, other, detourNote(url, other))
            }
        }
        return Landing(first, url, null)
    }

    fun noResponseMessage(url: String, seconds: Long): String =
        "${BrowserSearchFallback.host(url) ?: url} did not respond within $seconds seconds, so no page was loaded. " +
            "The site may be blocked or unreachable on this network, and trying it again is unlikely to help. Use a different site."

    fun failedMessage(url: String, reason: String): String =
        "${BrowserSearchFallback.host(url) ?: url} could not be loaded ($reason), so no page was loaded. " +
            "The site may be blocked or unreachable on this network. Use a different site if it fails again."

    fun detourNote(url: String, other: String): String {
        val to = BrowserSearchFallback.host(other) ?: "another engine"
        return "${BrowserSearchFallback.host(url) ?: "The search engine"} cannot be reached on this network, so this search ran on $to instead. " +
            "Use $to for further searches."
    }
}
