package com.usesenko.app.util

/**
 * What may be shown or recorded of text that can carry a secret. Text in, text
 * out: nothing here reads a store, logs or keeps what it was given.
 */
object SecretRedaction {
    /** Stands in for a hidden value. */
    const val MASK = "•••"

    private val variableName = Regex("[A-Za-z_][A-Za-z0-9_]*")

    /** One or more schemes and `://`: `https://`, `jdbc:postgresql://`. */
    private val schemePrefix = Regex("[A-Za-z][A-Za-z0-9+.-]*(?::[A-Za-z][A-Za-z0-9+.-]*)*://")
    private val reference = Regex("\\$\\$[A-Za-z_][A-Za-z0-9_]*")
    private val namedHost = Regex("[^:@%\\[\\]]*(?::(?:\\d*|\\$\\$[A-Za-z_][A-Za-z0-9_]*))?")
    private val bracketHost = Regex("\\[[0-9A-Fa-f:.]+\\](?::\\d*)?")
    /** Without a scheme: `user:password@` in front (or the mark that was put in its place), or a query with a value. */
    private val credentialShape = Regex("(?:[^\\s@/?#]*:[^\\s@]*|$MASK)@\\S+")
    /**
     * A query with a value, or a query followed by the mark that stands for a whole fragment: when the only `=` of
     * an address was in its fragment, that mark is all that is left to tell that an address stood here.
     */
    private val queryShape = Regex("[^\\s?#]+\\?(?:\\S*=\\S+|[^\\s#]*#$MASK)")
    private val parameterSeparator = Regex("[&;]")

    /** A parameter without a value this long is taken for a token. */
    private const val LONG_BARE_PARAMETER = 12

    /** A scheme, `://` and something after it, with no white space anywhere. */
    fun isUrl(text: String): Boolean =
        schemePrefix.matchAt(text, 0)?.let { it.value.length < text.length } == true && text.none(Char::isWhitespace)

    /**
     * An address as it may be shown. The host shown is the host a client would
     * contact: the authority ends at the first `/`, `\`, `?` or `#`, and the host
     * is what follows its last `@`. User-info is never shown and never silently
     * dropped: [MASK] and `@` stand where it was. Every query value and the
     * fragment become [MASK]; parameter names stay, and so does a `$$NAME`
     * reference. A long parameter without a value is masked too.
     *
     * When the text cannot be read in one way only (a separator inside what
     * looks like a password, an `@` in the path, an `@` in the query or the
     * fragment of an address without user-info, an encoded host, a port that
     * is not a number), nothing of it is shown but its scheme: scheme and
     * [MASK].
     */
    fun address(text: String): String {
        val parts = Parts.of(text.trim())
        val hostIsClear = if (parts.host.startsWith("[")) bracketHost.matches(parts.host) else namedHost.matches(parts.host)
        val unclear = !hostIsClear ||
            // An `@` or a `\` after the authority: part of a password, or bait placed to look like a host.
            '@' in parts.path || '\\' in parts.path ||
            // No user-info, but an `@` further on: a password with `?` or `#` in it, cut where the authority ends
            // (`user:12?ss@host`, `tok#en@host`). What stands before it is part of that password, not a host to show.
            (parts.userInfo == null && ('@' in parts.query.orEmpty() || '@' in parts.fragment.orEmpty()))
        // Without a scheme the bare mark would be any three dots; this form still reads as an address that was hidden.
        if (unclear) return if (parts.scheme.isEmpty()) "$MASK@$MASK" else parts.scheme + MASK

        return buildString {
            append(parts.scheme)
            if (parts.userInfo != null) append(MASK).append('@')
            append(parts.host)
            append(parts.path)
            if (parts.query != null) append('?').append(shownParameters(parts.query))
            if (parts.fragment != null) {
                append('#')
                if (parts.fragment.isNotEmpty()) append(MASK)
            }
        }
    }

    /** An address cut where a client cuts it: the authority ends at the first `/`, `\`, `?` or `#`. */
    private class Parts(
        val scheme: String, val userInfo: String?, val host: String, val path: String, val query: String?, val fragment: String?,
    ) {
        companion object {
            fun of(text: String): Parts {
                val scheme = schemePrefix.matchAt(text, 0)?.value.orEmpty()
                val rest = text.substring(scheme.length)
                val authorityEnd = rest.indexOfFirst { it == '/' || it == '\\' || it == '?' || it == '#' }.let { if (it < 0) rest.length else it }
                val authority = rest.substring(0, authorityEnd)
                val tail = rest.substring(authorityEnd)
                val userInfoEnd = authority.lastIndexOf('@')
                val fragmentAt = tail.indexOf('#')
                val beforeFragment = if (fragmentAt < 0) tail else tail.substring(0, fragmentAt)
                val queryAt = beforeFragment.indexOf('?')
                return Parts(
                    scheme = scheme,
                    userInfo = if (userInfoEnd < 0) null else authority.substring(0, userInfoEnd),
                    host = authority.substring(userInfoEnd + 1),
                    path = if (queryAt < 0) beforeFragment else beforeFragment.substring(0, queryAt),
                    query = if (queryAt < 0) null else beforeFragment.substring(queryAt + 1),
                    fragment = if (fragmentAt < 0) null else tail.substring(fragmentAt + 1),
                )
            }
        }
    }

    /**
     * Where the address in a word begins: at its scheme, or at its start when it has one of the scheme-less shapes.
     * Null when the word holds none. A scheme that stands behind an `@`, a `?` or a `#` belongs to an address inside
     * another one (`user:password@host/?next=https://…`): the outer one, from the start of the word, is the address.
     * The finder gives the same answer for an address and for what [address] shows of it: the mark is accepted
     * wherever [address] can put it.
     */
    private fun addressStart(word: String): Int? {
        val schemeAt = schemeStart(word)
        val nested = schemeAt != null && word.substring(0, schemeAt).any { it == '@' || it == '?' || it == '#' }
        return when {
            schemeAt != null && !nested -> schemeAt
            // Without an `@` the credential shape cannot match; trying it would walk back over every `:` of a long word.
            ('@' in word && credentialShape.matches(word)) || queryShape.matches(word) -> 0
            else -> schemeAt
        }
    }

    /** A scheme is at most this long, `jdbc:postgresql` and its like included. */
    private const val SCHEME_MAX = 64

    /**
     * Where the first scheme of [word] begins, as `schemePrefix.find` would say, found from its `://` backwards so
     * that a long word without one costs one search, not one per character.
     */
    private fun schemeStart(word: String): Int? {
        val separator = word.indexOf("://")
        if (separator <= 0) return null
        var start = separator
        while (start > 0 && separator - start < SCHEME_MAX && word[start - 1].let { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it in "+.-:" }) start--
        while (start < separator) {
            if (schemePrefix.matchAt(word, start)?.range?.last == separator + 2) return start
            start++
        }
        return null
    }

    /** The parameters of a query, each shown or masked, with the `&` and `;` between them kept. */
    private fun shownParameters(query: String): String {
        var end = 0
        return buildString {
            for (separator in parameterSeparator.findAll(query)) {
                append(shownParameter(query.substring(end, separator.range.first))).append(separator.value)
                end = separator.range.last + 1
            }
            append(shownParameter(query.substring(end)))
        }
    }

    private fun shownParameter(parameter: String): String {
        val equalsAt = parameter.indexOf('=')
        if (equalsAt < 0) return if (parameter.length >= LONG_BARE_PARAMETER || '@' in parameter) MASK else parameter
        val value = parameter.substring(equalsAt + 1)
        return if (value.isEmpty() || reference.matches(value)) parameter else parameter.substring(0, equalsAt + 1) + MASK
    }

    /**
     * A text with every address in it shown as [address] shows it: a whole
     * value that is one, one among other words, one with white space around
     * it, one without a scheme (`user:password@host`, `host/path?name=value`).
     * Everything else in the text stays as it is.
     */
    fun inText(text: String): String = Regex("\\S+").replace(text) { run ->
        val word = run.value
        val start = addressStart(word) ?: return@replace word
        word.substring(0, start) + address(word.substring(start))
    }

    /**
     * Whether a text holds an address part that [address] hid: such a text is a display, never the value itself.
     * It is the mirror of [inText]: the same finder picks the addresses, and in one of them the mark stands where
     * [address] puts it: as the user-info, as a query or fragment value, as a bare query or fragment parameter, or
     * as everything after the scheme. The mark anywhere else (`password=•••` in a note, a bare `•••`) is ordinary
     * text.
     */
    fun holdsHiddenAddressPart(text: String): Boolean = Regex("\\S+").findAll(text).any { run ->
        val start = addressStart(run.value) ?: return@any false
        val parts = Parts.of(run.value.substring(start))
        fun hidden(parameters: String?): Boolean = parameters.orEmpty().split('&', ';').any { it == MASK || it.substringAfter('=', "") == MASK }
        parts.userInfo == MASK || hidden(parts.query) || hidden(parts.fragment) ||
            (parts.scheme.isNotEmpty() && parts.userInfo == null && parts.host == MASK && parts.path.isEmpty())
    }

    /**
     * A command and its arguments as they may be shown, read word by word (an
     * argument that holds white space is several words; one layer of quotes
     * around a word is set aside for the reading and kept in what is shown).
     * Everything stays except, each becoming [MASK]:
     *
     * - the value of a flag whose name holds one of [sensitiveWords], given as
     *   the next word (also when it begins with one dash) or after `=`; `-p`
     *   counts as such a flag; when that value is `Bearer` or `Basic`, the
     *   word after it as well;
     * - the value of a `NAME=value` word, also behind a flag (`--env=NAME=value`,
     *   `-eNAME=value`);
     * - after a `Name:` or `Name:value` word with such a name, that value and
     *   every word up to the next flag;
     * - the word after `Bearer` or `Basic`;
     * - the password of `-u user:password` and `--user`;
     * - the hidden parts of a word that is an address ([address]).
     *
     * Kept, because they are not secrets and say what the service is: a flag
     * followed by a `--flag` or by nothing; a number after a name with a
     * segment that counts something (`--max-tokens 4096`); the value of a name
     * whose last segment is file, path or dir; a `$$NAME` reference. Segments
     * are what `-`, `_` and `.` divide a name into, so `min` in ADMIN and
     * `file` in profile are not such segments.
     *
     * A secret given as a bare positional argument cannot be told from any
     * other word and is shown.
     */
    fun commandLine(command: String, arguments: List<String>): String {
        val words = (listOf(command) + arguments).flatMap { it.split(whiteSpace) }.filter { it.isNotEmpty() }
        var pending: Pending? = null
        return words.joinToString(" ") { word ->
            val lead = word.first().takeIf(::isQuote)?.toString().orEmpty()
            val unled = word.substring(lead.length)
            val trail = unled.lastOrNull()?.takeIf(::isQuote)?.toString().orEmpty()
            val core = unled.substring(0, unled.length - trail.length)
            if (core.isEmpty()) return@joinToString word

            val waiting = pending
            val takesTheWord = when (waiting) {
                null -> false
                // A value may begin with a dash; two dashes begin another flag, and the first one had no value.
                is Pending.Next -> !core.startsWith("--")
                Pending.UntilFlag -> !(core.length > 1 && core.startsWith("-"))
            }
            if (waiting != null && takesTheWord) {
                // `--auth Bearer token`: the value was only the scheme, so the secret is the word after it.
                if (waiting is Pending.Next) pending = if (core.lowercase() in schemeWords) Pending.Next { MASK } else null
                return@joinToString lead + waiting.show(core) + trail
            }
            val (shown, next) = shownWord(core)
            pending = next
            lead + shown + trail
        }
    }

    /** What a word has announced about the words after it. */
    private sealed class Pending(val show: (String) -> String) {
        class Next(show: (String) -> String) : Pending(show)
        object UntilFlag : Pending({ MASK })
    }

    private fun isQuote(character: Char): Boolean = character == '\'' || character == '"'

    private val whiteSpace = Regex("\\s+")
    private val sensitiveWords = listOf(
        "key", "token", "secret", "password", "auth", "bearer", "pass", "pwd", "cred", "cookie", "session", "jwt", "sig",
    )
    private val schemeWords = setOf("bearer", "basic")
    private val countingWords = setOf("max", "min", "limit", "count", "num", "size", "length", "timeout", "ttl", "budget")
    private val placeEndings = setOf("file", "path", "dir")
    private val userFlags = setOf("-u", "--user")
    private val shortFlagAssignment = Regex("-[A-Za-z]([A-Za-z_][A-Za-z0-9_]*)")

    private fun isSensitive(name: String): Boolean = sensitiveWords.any { name.contains(it, ignoreCase = true) }
    /** What `-`, `_` and `.` divide a name into: `--max-tokens` is max and tokens, ADMIN_PASSWORD is admin and password. */
    private fun segments(name: String): List<String> = name.lowercase().split('-', '_', '.', ':', '=').filter { it.isNotEmpty() }
    private fun namesAPlace(name: String): Boolean = segments(name).lastOrNull() in placeEndings
    private fun countsSomething(name: String): Boolean = segments(name).any { it in countingWords }

    /** The value that belongs to a secret-looking [name]: hidden, unless it plainly is not the secret. */
    private fun secretValue(name: String, value: String): String = when {
        value.isEmpty() || reference.matches(value) -> value
        namesAPlace(name) -> inText(value)
        value.all(Char::isDigit) && countsSomething(name) -> value
        else -> MASK
    }

    private fun userAndPassword(value: String): String =
        value.indexOf(':').let { colonAt -> if (colonAt < 0 || colonAt == value.lastIndex) value else value.substring(0, colonAt + 1) + MASK }

    /** One word as it may be shown, and what it announces about the words after it. */
    private fun shownWord(word: String): Pair<String, Pending?> {
        if (word.lowercase() in schemeWords) return word to Pending.Next { MASK }
        val equalsAt = word.indexOf('=')
        if (word.length > 1 && word.startsWith("-")) {
            if (equalsAt < 0) return word to when {
                word in userFlags -> Pending.Next(::userAndPassword)
                word == "-p" -> Pending.Next { value -> if (value.all(Char::isDigit)) value else MASK }
                isSensitive(word) -> Pending.Next { value -> secretValue(word, value) }
                else -> null
            }
            val name = word.substring(0, equalsAt)
            val value = word.substring(equalsAt + 1)
            shortFlagAssignment.matchEntire(name)?.let { return "$name=${secretValue(it.groupValues[1], value)}" to null }
            return when {
                value.isEmpty() -> word to null
                name in userFlags -> "$name=${userAndPassword(value)}" to null
                // `--auth=Bearer token`: the value named the scheme, the secret is the word after it.
                isSensitive(name) -> "$name=${secretValue(name, value)}" to
                    if (value.lowercase() in schemeWords) Pending.Next { MASK } else null
                // Any other flag: its value is read as a word of its own (`--env=NAME=value`, `--header=Name:`).
                else -> shownWord(value).let { (shown, next) -> "$name=$shown" to next }
            }
        }
        if (schemePrefix.matchAt(word, 0) != null) return address(word) to null
        if (equalsAt > 0 && variableName.matches(word.substring(0, equalsAt))) {
            return word.substring(0, equalsAt + 1) + secretValue(word.substring(0, equalsAt), word.substring(equalsAt + 1)) to null
        }
        val colonAt = word.indexOf(':')
        if (colonAt > 0 && isSensitive(word.substring(0, colonAt))) {
            val name = word.substring(0, colonAt + 1)
            if (colonAt == word.lastIndex) return word to Pending.UntilFlag
            // `Authorization:Bearer token`: what follows a hidden header value belongs to it, up to the next flag.
            val shown = secretValue(name, word.substring(colonAt + 1))
            return name + shown to if (shown == MASK) Pending.UntilFlag else null
        }
        return inText(word) to null
    }

    private val position = Regex("\\bcharacter (\\d+)")

    /**
     * What a log line may say about text that did not parse: the class of the
     * failure and, when its message names one, the character position. Never
     * the message itself: a JSON parser ends it with the text it was given,
     * and that text is a services file or a pasted configuration.
     */
    fun parseFailure(error: Throwable): String {
        val at = position.find(error.message.orEmpty())?.groupValues?.get(1)
        return error.javaClass.simpleName + if (at == null) "" else " at character $at"
    }

    // What a log line may hold of a provider's error answer.

    /** A segment that is one of these, or [sensitiveWords], makes a field name one that carries a secret. */
    private val sensitiveSegments = sensitiveWords.toSet() +
        setOf("authorization", "credential", "signature", "passwd", "apikey")
    /** A segment that ends in one of these does too: apikey, authtoken, clientsecret. */
    private val sensitiveEndings = listOf("key", "token", "secret", "password")
    /** Names whose value is a whole header line: a scheme word and a credential, or several cookies. */
    private val lineSegments = setOf("authorization", "auth", "cookie")
    private val camelBoundary = Regex("(?<=[a-z0-9])(?=[A-Z])")

    private fun fieldSegments(name: String): List<String> = segments(camelBoundary.replace(name, "_"))
    private fun singular(segment: String): String = if (segment.length > 3 && segment.endsWith("s")) segment.dropLast(1) else segment
    private fun saysSecret(segment: String): Boolean = segment in sensitiveSegments || sensitiveEndings.any(segment::endsWith)

    /**
     * A field or header name with a segment that says secret: `api_key`, `accessToken`, `X-Api-Key`, `Set-Cookie`,
     * and their plurals (`keys`, `api_tokens`, `secrets`).
     */
    private fun isSensitiveField(name: String): Boolean =
        fieldSegments(name).let { segments -> segments.any { saysSecret(it) || saysSecret(singular(it)) } || segments.joinToString("_") in sensitiveNames }
    /** Whole names that say secret though no segment of theirs does: the codes of a sign-in. */
    private val sensitiveNames = setOf("device_code", "code_verifier")
    /** Only a plural says secret (`tokens`, `prompt_tokens`, `keys`): a bare number under such a name is a count. */
    private fun isPluralOnly(name: String): Boolean = fieldSegments(name).none(::saysSecret)
    private fun isLineField(name: String): Boolean = fieldSegments(name).any { singular(it) in lineSegments }

    /** The inside of a string in [quote]s, written so that a long string is read in a loop, not in recursion. */
    private fun quotedText(quote: Char): String = "[^$quote\\\\]*+(?:\\\\.[^$quote\\\\]*+)*+"
    private fun quotedField(quote: Char): Regex = quotedText(quote).let { text ->
        Regex("$quote($text)$quote(\\s*:\\s*)($quote$text(?:$quote|$)|[^\\s,}\\]\\[{\"']+)")
    }

    /** The credential after a scheme word, when it is long enough to be one. `Token` and `ApiKey` only as headers spell them. */
    private val schemeValue = Regex("\\b((?i:Bearer|Basic)|Token|ApiKey|Api-Key|Digest)(\\s+)[A-Za-z0-9._~+/=*-]{8,}")
    /** `"name": "value"` and `"name": scalar`, in double or single quotes; a string cut off by the end of the text counts as one. */
    private val jsonField = quotedField('"')
    private val singleQuotedField = quotedField('\'')
    /** A quoted name whose value is an array or an object. */
    private val containerFields = listOf('"', '\'').map { q -> Regex("$q(${quotedText(q)})$q\\s*:\\s*(?=[\\[{])") }
    /** The same inside a JSON text that is itself a string: `\"name\":\"value\"`. */
    private val escapedJsonField = Regex("\\\\\"([^\"\\\\]*)\\\\\"(\\s*:\\s*)\\\\\"(.*?)(?:\\\\\"|$)")
    /**
     * `Name: value` and `name=value`, quoted or not; the value is one word. The name begins where a word begins, so
     * a long run without a separator is tried once, not once per character.
     */
    private val namedPair = Regex("(?<![A-Za-z0-9_.-])([A-Za-z][A-Za-z0-9_.-]*)((?:\\\\?[\"'])?\\s*[:=]\\s*(?:\\\\?[\"'])?)([^\\s\"'\\\\&,;}]+)")
    /** What is left of a header line after its name: up to the end of the line, or of the string it stands in. */
    private val restOfLine = Regex("[^\\r\\n\"']*")
    /** A cookie header: everything up to the end of its line. */
    private val cookieLine = Regex("\\b((?:Set-)?Cookie)(\\s*:\\s*)[^\\r\\n\"']+", RegexOption.IGNORE_CASE)
    /** Prefixes that well-known services give their keys and tokens. The prefix stays, what follows is hidden. */
    private val knownTokenPrefixes = listOf(
        "sk-", "sk_", "pk_", "rk_", "rk-", "ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_", "glpat-", "xoxa-", "xoxb-", "xoxp-",
        "xoxr-", "xoxs-", "AIza", "ya29.", "eyJ", "AKIA", "ASIA", "hf_", "gsk_", "xai-", "r8_", "whsec_", "pplx-", "nvapi-", "npm_",
        "pypi-", "dop_v1_", "SG.", "shpat_", "tvly-", "sess-", "csk-", "fw_",
    )
    private val knownToken = Regex(
        "(?<![A-Za-z0-9])(" + knownTokenPrefixes.joinToString("|", transform = Regex::escape) + ")[A-Za-z0-9_\\-.*…+/=]{8,}",
    )
    private val literals = setOf("null", "true", "false")

    /** At most this many characters of an answer are masked; the rest is never shown. */
    const val ANSWER_WINDOW = 65_536

    /** Where an answer may be cut before it is masked: no token, key, word after a scheme or pair value holds one. */
    private fun isSafeCut(character: Char): Boolean = character.isWhitespace() || character in ",;&{}[]"

    /** What is dropped of the end of a window that had to be cut inside a word: longer than a key's prefix and its start. */
    private const val UNSAFE_CUT_MARGIN = 128

    /**
     * The first [ANSWER_WINDOW] characters of [text], ending behind the last place where a cut splits nothing a
     * mask must see whole, and how much of the masked result may be shown: all of it, or, when the window holds no
     * such place and is cut inside one long word, all but its last [UNSAFE_CUT_MARGIN] characters, so a key the cut
     * split is never shown in part.
     */
    private fun answerWindow(text: String): Pair<String, Int> {
        if (text.length <= ANSWER_WINDOW) return text to Int.MAX_VALUE
        var cut = ANSWER_WINDOW
        while (cut > 0 && !isSafeCut(text[cut - 1])) cut--
        return if (cut > 0) text.substring(0, cut) to Int.MAX_VALUE
        else text.substring(0, ANSWER_WINDOW) to -UNSAFE_CUT_MARGIN
    }

    /**
     * What a log line or an error message may hold of the answer a provider
     * gave to a failed request: at most [cap] characters, with [MASK] for
     * anything that looks like a credential:
     *
     * - the value of a JSON field (double or single quotes), of a
     *   `Name: value` header and of a `name=value` pair whose name has a
     *   segment such as key, token, secret, password, auth, authorization,
     *   cookie, session ([sensitiveWords]; `apiKey`, `apikey` and the plurals
     *   count; a bare number under `max_tokens`, `prompt_tokens` or `keys` is a
     *   count and stays); an array or an object under such a name is masked
     *   whole;
     * - after a name that says authorization, auth or cookie, the rest of its
     *   line (`Authorization: Token abc`);
     * - the word after `Bearer`, `Basic`, `Token`, `ApiKey`, `Api-Key` or
     *   `Digest`;
     * - what follows a well-known key prefix ([knownTokenPrefixes]);
     * - the hidden parts of every address ([inText]).
     *
     * At most the first [ANSWER_WINDOW] characters are read, cut only behind
     * white space or a separator (`,`, `;`, `&`, a bracket), where no token,
     * key or pair value can be split (a window without such a place is one
     * long word: it is cut at the limit and the last [UNSAFE_CUT_MARGIN]
     * characters of its masked text are dropped). That window is masked whole
     * and cut to [cap] afterwards, so no secret is ever cut in two. Every step
     * is linear in the window. A key without a known
     * prefix that an answer quotes in plain prose ("the key abc… is not
     * valid") cannot be told from any other word and stays.
     */
    fun errorAnswer(text: String, cap: Int): String {
        val (window, margin) = answerWindow(text)
        var shown = schemeValue.replace(window) { it.groupValues[1] + it.groupValues[2] + MASK }
        shown = cookieLine.replace(shown) { it.groupValues[1] + it.groupValues[2] + MASK }
        shown = maskedContainers(shown)
        for ((pattern, quote) in listOf(jsonField to '"', singleQuotedField to '\'')) {
            shown = pattern.replace(shown) { field ->
                val (name, separator, value) = field.destructured
                if (!isSensitiveField(name)) return@replace field.value
                val quoted = value.startsWith(quote)
                val inner = if (quoted) value.removePrefix(quote.toString()).removeSuffix(quote.toString()) else value
                if (!quoted && inner in literals) return@replace field.value
                val hidden = fieldValue(name, inner, bare = !quoted)
                "$quote$name$quote$separator" + if (quoted) "$quote$hidden$quote" else hidden
            }
        }
        shown = escapedJsonField.replace(shown) { field ->
            val (name, separator, value) = field.destructured
            if (isSensitiveField(name)) "\\\"$name\\\"$separator\\\"${fieldValue(name, value, bare = false)}\\\"" else field.value
        }
        shown = maskedPairs(shown)
        shown = knownToken.replace(shown) { it.groupValues[1] + MASK }
        shown = inText(shown)
        if (margin < 0) shown = shown.dropLast(-margin)
        return shown.take(cap)
    }

    /**
     * A sensitive field's value as it may be logged: what [secretValue] keeps (a count, a reference) stays, and so
     * does a bare number under a name that only a plural makes sensitive; the rest is hidden.
     */
    private fun fieldValue(name: String, value: String, bare: Boolean): String = when {
        value == MASK -> value
        bare && value.all(Char::isDigit) && isPluralOnly(name) -> value
        else -> secretValue(name, value)
    }

    /** Every array or object under a secret name becomes `[•••]` or `{•••}`; one the text cuts off is masked to its end. */
    private fun maskedContainers(text: String): String = buildString {
        var from = 0
        // Each pattern's next match is kept until the reading passes it, so the text is searched once per pattern.
        val next = arrayOfNulls<MatchResult>(containerFields.size)
        val exhausted = BooleanArray(containerFields.size)
        while (true) {
            for (i in containerFields.indices) {
                if (exhausted[i] || (next[i]?.range?.first ?: -1) >= from) continue
                next[i] = containerFields[i].find(text, from)
                if (next[i] == null) exhausted[i] = true
            }
            val field = next.filterNotNull().filter { it.range.first >= from }.minByOrNull { it.range.first } ?: break
            val open = field.range.last + 1
            if (!isSensitiveField(field.groupValues[1])) {
                append(text, from, open)
                from = open
                continue
            }
            val end = containerEnd(text, open)
            append(text, from, open).append(text[open]).append(MASK).append(if (text[open] == '[') ']' else '}')
            from = end
        }
        append(text, from, text.length)
    }

    /** The index behind the bracket that closes the one at [open], strings skipped; the end of the text when none does. */
    private fun containerEnd(text: String, open: Int): Int {
        var depth = 0
        var quote: Char? = null
        var index = open
        while (index < text.length) {
            val character = text[index]
            when {
                quote != null -> if (character == '\\') index++ else if (character == quote) quote = null
                character == '"' || character == '\'' -> quote = character
                character == '[' || character == '{' -> depth++
                character == ']' || character == '}' -> if (--depth == 0) return index + 1
            }
            index++
        }
        return text.length
    }

    /**
     * Every `Name: value` and `name=value` with a secret name loses its value; after a name that says
     * authorization, auth or cookie, written as a header, the rest of the line goes with it. A pair with another
     * name is read again from just behind that name, because its value can hold a pair of its own
     * (`error: token=…`).
     */
    private fun maskedPairs(text: String): String = buildString {
        var from = 0
        while (true) {
            val pair = namedPair.find(text, from) ?: break
            val (name, separator, value) = pair.destructured
            val afterName = pair.range.first + name.length
            // An array or an object that [maskedContainers] has already hidden is left as it stands.
            val hiddenContainer = value.startsWith("[$MASK") || value.startsWith("{$MASK")
            if (!isSensitiveField(name) || value in literals || hiddenContainer) {
                append(text, from, afterName)
                from = afterName
                continue
            }
            append(text, from, pair.range.first).append(name).append(separator)
            from = pair.range.last + 1
            if (':' in separator && isLineField(name)) {
                append(MASK)
                from = restOfLine.matchAt(text, from)?.let { it.range.last + 1 } ?: from
            } else if (value.lowercase() in schemeWords) {
                append(value)
            } else {
                append(fieldValue(name, value, bare = true))
            }
        }
        append(text, from, text.length)
    }

    /**
     * What a log line may say about a command: its first word and how long the
     * whole of it is. The first word is read as [commandLine] reads one, so a
     * leading `NAME=value` or an address loses its secret, and it is cut at
     * [COMMAND_WORD_MAX] characters.
     */
    fun commandSummary(command: String): String {
        val first = command.trim().split(whiteSpace).firstOrNull().orEmpty()
        val shown = if (first.isEmpty()) "(empty)" else commandLine(first, emptyList()).take(COMMAND_WORD_MAX)
        return "$shown (${command.length} chars)"
    }

    const val COMMAND_WORD_MAX = 48

    /** A folder whose absolute path a log line must not carry, and the label that stands for it. */
    data class PathRoot(val label: String, val path: String)

    private fun isNameCharacter(character: Char): Boolean = character.isLetterOrDigit() || character == '.' || character == '_' || character == '-'
    /**
     * Whether a root ends where its path does: at the end of the text, at a `/`, at white space (a space
     * included), at a character that ends a path in a line (a quote, a closing bracket, `,`, `;`, `:`), or at a
     * full stop that ends a sentence (followed by white space or the end). With the longest root first, a sibling
     * folder whose name begins like a connected one (`Taxes 2023` beside `Taxes`) takes that folder's label: it
     * hides more, never less.
     */
    private fun endsAName(text: String, end: Int): Boolean {
        val next = text.getOrNull(end) ?: return true
        if (next == '/' || next.isWhitespace() || next in "\"'`)]}>,;:") return true
        return next == '.' && text.getOrNull(end + 1).let { it == null || it.isWhitespace() }
    }

    /**
     * Whether a root may begin at [at]: at the start of the text, behind a character that cannot be part of a path
     * (a space, a quote, `=`), or behind the `//` of a scheme (`file:///sdcard`). Behind a name or a single `/` it
     * is the middle of another path or of an address (`https://host/sdcard/x`), which is not this root.
     */
    private fun beginsAPath(text: String, at: Int): Boolean {
        if (at == 0) return true
        val before = text[at - 1]
        if (before == '/') return at >= 3 && text.startsWith("://", at - 3)
        return !isNameCharacter(before)
    }

    /** [roots] as [pathsUnderPreparedRoots] reads them: without a trailing `/`, none empty, the longest first. */
    fun preparedRoots(roots: List<PathRoot>): List<PathRoot> =
        roots.map { it.copy(path = it.path.trimEnd('/')) }.filter { it.path.length > 1 }.distinct().sortedByDescending { it.path.length }

    /**
     * A text with every path under one of [roots] shown relative to it, the
     * root replaced by its label: `/storage/emulated/0/Documents/a.txt`
     * becomes `<shared-storage>/Documents/a.txt`. The longest root wins, so a
     * folder inside shared storage keeps its own label. A path that only
     * begins like a root (`/storage/emulated/01`), and a root that stands in
     * the middle of another path or of an address, are left alone.
     * Everything else in the text stays as it is.
     */
    fun pathsUnderRoots(text: String, roots: List<PathRoot>): String = pathsUnderPreparedRoots(text, preparedRoots(roots))

    /** [pathsUnderRoots] for roots that [preparedRoots] has already put in order, for a caller that keeps them. */
    fun pathsUnderPreparedRoots(text: String, roots: List<PathRoot>): String {
        if ('/' !in text) return text
        var shown = text
        for (root in roots) {
            var from = 0
            while (true) {
                val at = shown.indexOf(root.path, from)
                if (at < 0) break
                val end = at + root.path.length
                if (endsAName(shown, end) && beginsAPath(shown, at)) {
                    shown = shown.substring(0, at) + root.label + shown.substring(end)
                    from = at + root.label.length
                } else from = end
            }
        }
        return shown
    }
}
