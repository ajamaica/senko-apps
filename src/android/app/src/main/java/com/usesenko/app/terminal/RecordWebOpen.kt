package com.usesenko.app.terminal

/**
 * How a web page a guest's `senko-open` record names is opened (any guest process, or the agent steered by text it
 * read, can print one). Never with the user's browser cookies and storage: in a private WebView profile made for that
 * preview and deleted when it closes ([Mode.ISOLATED]) where the device's WebView has profiles; elsewhere not by itself
 * at all, only as a chip in the chat or terminal that the user taps ([Mode.CHIP]). A page the user opens from a link
 * they tap keeps the shared browser ([Mode.DEFAULT]). Records for chat files are not decided here.
 */
object RecordWebOpen {
    enum class Mode { DEFAULT, ISOLATED, CHIP }

    /**
     * [userPageShowing]: a preview the user opened is on screen; a record never replaces it (a guest's page in its place
     * could pass for the user's), so the record becomes a chip.
     */
    fun mode(fromRecord: Boolean, profilesSupported: Boolean, userPageShowing: Boolean = false): Mode = when {
        !fromRecord -> Mode.DEFAULT
        profilesSupported && !userPageShowing -> Mode.ISOLATED
        else -> Mode.CHIP
    }

    /**
     * Whether a preview the user opened is on screen: a web page ([previewUrl]) or an HTML file ([htmlFromRecord],
     * null when none) that a record did not open.
     */
    fun userPageShowing(previewUrl: String?, previewFromRecord: Boolean, htmlFromRecord: Boolean?): Boolean =
        (previewUrl != null && !previewFromRecord) || htmlFromRecord == false

    /** A file record never replaces a preview the user opened: it waits as a chip, as a web record does. */
    fun fileRecordWaits(userPageShowing: Boolean): Boolean = userPageShowing

    /** How a tapped record chip opens its page. */
    enum class ChipOpen {
        /** A fresh private profile. */
        PRIVATE,
        /** The shared overflow profile (past the process's cap): emptied when taken, never the default one. */
        OVERFLOW,
        /** No private profile can be had: the user is asked, with the full address, whether to open it in the browser. */
        ASK_BROWSER,
        /** The WebView definitely has no profiles: the shared preview, which the chip said ([chipSaysBrowserSession]). */
        SHARED_PREVIEW,
    }

    fun chipOpen(support: com.usesenko.app.ui.preview.ProfileSupport, hasRoom: Boolean): ChipOpen = when (support) {
        com.usesenko.app.ui.preview.ProfileSupport.UNSUPPORTED -> ChipOpen.SHARED_PREVIEW
        com.usesenko.app.ui.preview.ProfileSupport.UNKNOWN -> ChipOpen.ASK_BROWSER
        com.usesenko.app.ui.preview.ProfileSupport.SUPPORTED -> if (hasRoom) ChipOpen.PRIVATE else ChipOpen.OVERFLOW
    }

    /** A chip says "Opens in your browser session" when its tap will use the default profile. */
    fun chipSaysBrowserSession(support: com.usesenko.app.ui.preview.ProfileSupport): Boolean =
        support == com.usesenko.app.ui.preview.ProfileSupport.UNSUPPORTED

    /**
     * Whether a record's page opens by itself in a private preview: with room under the cap, and also when the check
     * failed (the private preview is then blocked, never the default profile); past the cap it waits as a chip.
     */
    fun opensPrivately(support: com.usesenko.app.ui.preview.ProfileSupport, hasRoom: Boolean): Boolean =
        support == com.usesenko.app.ui.preview.ProfileSupport.UNKNOWN || (support == com.usesenko.app.ui.preview.ProfileSupport.SUPPORTED && hasRoom)

    /**
     * At most one web record per [windowMillis] goes on to be opened; the others in that window are dropped, not
     * queued. [droppedInWindow] counts them for the log (never their addresses).
     */
    class Limiter(private val windowMillis: Long = WINDOW_MILLIS, private val clock: () -> Long = ::monotonicMillis) {
        private var opened: Long? = null
        var droppedInWindow = 0
            private set

        private var last: Triple<String, String?, Long>? = null

        /** [payload] from [session] was let through now. */
        @Synchronized fun accepted(payload: String, session: String?) { last = Triple(payload, session, clock()) }

        /**
         * Whether [payload] from [session] is the record let through last, within [REPEAT_MILLIS] (a long command's
         * live line, then its final output): it is not opened, nor counted, again.
         */
        @Synchronized fun isRepeat(payload: String, session: String?): Boolean {
            val seen = last ?: return false
            return seen.first == payload && seen.second == session && clock() - seen.third < REPEAT_MILLIS
        }

        @Synchronized fun admit(): Boolean {
            val now = clock()
            val last = opened
            if (last == null || now - last >= windowMillis) {
                opened = now
                droppedInWindow = 0
                return true
            }
            droppedInWindow++
            return false
        }
    }

    const val WINDOW_MILLIS = 10_000L

    /** How long the same record from the same run counts as a repeat. */
    const val REPEAT_MILLIS = 60_000L

    /** A clock that never steps back when the wall clock is changed (`System.nanoTime`, monotonic on Android and the JVM). */
    fun monotonicMillis(): Long = System.nanoTime() / 1_000_000

    /**
     * The host an `http(s)` address loads, as the WebView loads it, or null when the address could be read as naming
     * another host. Refused: a backslash anywhere (WHATWG reads it as `/`, `java.net.URI` and `android.net.Uri` do
     * not); user-info (`@` before the host) or `%` in the authority; a host with any character but ASCII letters,
     * digits, `-` and `.` (another script, joiners, bidi controls); a numeric host other than plain dotted decimal
     * ([canonicalNumber]); a port that is not a number up to 65535; an address `java.net.URI` does not read with that
     * same host. With none of these, every parser (WHATWG, `java.net.URI`, `android.net.Uri`) takes the same host,
     * shown lower case with a trailing dot kept.
     */
    fun webHost(url: String): String? = examine(url).first

    /** What is wrong with an `http(s)` address's host, so the user and the agent are told; null when nothing. */
    enum class HostProblem {
        /** A character outside ASCII letters, digits, `-` and `.` (another script, a joiner, a bidi control). */
        NON_ASCII,
        /** A user name (or password) before the host. */
        USER_NAME,
        /** `%` or `\` in the address's site part. */
        ESCAPE,
        /** A port that is not a number up to 65535. */
        PORT,
        /** A numeric host in a short or non-decimal form. */
        NUMBER,
        /** Anything else: no host, a scheme other than http(s), a form `java.net.URI` reads otherwise. */
        OTHER,
    }

    /** [webHost]'s reason for refusing [url], or null when it is accepted. */
    fun hostProblem(url: String): HostProblem? = examine(url).second

    private fun examine(url: String): Pair<String?, HostProblem?> {
        fun no(problem: HostProblem) = null to problem
        if ('\\' in url) return no(HostProblem.ESCAPE)
        val scheme = url.substringBefore("://", missingDelimiterValue = "").lowercase(java.util.Locale.ROOT)
        if (scheme != "http" && scheme != "https") return no(HostProblem.OTHER)
        val rest = url.substring(scheme.length + 3)
        val authority = rest.takeWhile { it != '/' && it != '?' && it != '#' }
        if ('@' in authority) return no(HostProblem.USER_NAME)
        if ('%' in authority) return no(HostProblem.ESCAPE)
        if (authority.isEmpty()) return no(HostProblem.OTHER)
        val (name, port) = if (authority.startsWith("[")) {
            val close = authority.indexOf(']').takeIf { it > 0 } ?: return no(HostProblem.OTHER)
            authority.substring(0, close + 1) to authority.substring(close + 1).removePrefix(":").takeIf { authority.length > close + 1 }
        } else authority.substringBefore(':') to authority.substringAfter(':', "").takeIf { ':' in authority }
        if (port != null && (port.isEmpty() || port.length > 5 || !port.all(Char::isDigit) || port.toInt() > 65535)) return no(HostProblem.PORT)
        if (name.isEmpty()) return no(HostProblem.OTHER)
        val ascii = if (name.startsWith("[")) name.lowercase(java.util.Locale.ROOT) else {
            // Plain ASCII names only: Java's IDN conversion (IDNA2003) and Chromium's (UTS46) disagree on some
            // characters (ß, ς, joiners), so a name in another script could show one host and load another. A name
            // already in punycode (`xn--…`) is ASCII and passes. Characters that draw nothing are refused here too.
            if (!name.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '-' || it == '.' }) return no(HostProblem.NON_ASCII)
            if (name.length > 254) return no(HostProblem.OTHER)
            if (!canonicalNumber(name)) return no(HostProblem.NUMBER)
            name.lowercase(java.util.Locale.ROOT)
        }
        val parsed = runCatching { java.net.URI(scheme + "://" + ascii + (port?.let { ":$it" } ?: "") + rest.substring(authority.length)) }.getOrNull()
            ?: return no(HostProblem.OTHER)
        val host = parsed.host ?: return no(HostProblem.OTHER)
        return if (host.equals(ascii, ignoreCase = true) || host.equals(ascii.removeSuffix("."), ignoreCase = true)) ascii to null else no(HostProblem.OTHER)
    }

    /**
     * WHATWG reads a host whose last label is a number (decimal, `0x` hex, or octal by a leading zero) as an IPv4
     * address in any of its short or numeric forms (`2130706433`, `0x7f.1`, `127.1` are all `127.0.0.1`). Only the
     * plain dotted-decimal form, which reads as it loads, passes; a name whose last label is not a number is a name.
     */
    private fun canonicalNumber(name: String): Boolean {
        val labels = name.split('.')
        val last = labels.last()
        val numeric = last.isNotEmpty() && (last.all(Char::isDigit) || last.startsWith("0x", ignoreCase = true) &&
            last.drop(2).all { it.isDigit() || it.lowercaseChar() in 'a'..'f' })
        if (!numeric) return true
        return labels.size == 4 && labels.all { part ->
            part.isNotEmpty() && part.length <= 3 && part.all(Char::isDigit) && (part == "0" || !part.startsWith("0")) && part.toInt() <= 255
        }
    }

    /**
     * What a chip or prompt names: the host [webHost] reads (punycode, no user name, port, path or query), shown whole;
     * for an address without one (`about:blank`) the address itself. An address [webHost] refuses (never a checked
     * record's) shows whole too, so nothing is hidden.
     */
    fun chipHost(url: String): String = webHost(url) ?: url

    /** [text] between LEFT-TO-RIGHT ISOLATE and POP DIRECTIONAL ISOLATE: it reads left to right inside any language's sentence. */
    fun isolatedLtr(text: String): String = "\u2066$text\u2069"
}
