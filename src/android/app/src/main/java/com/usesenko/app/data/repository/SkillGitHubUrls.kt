package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.GitHubInfo
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * Which addresses a skill may be fetched from. Every request of an import is
 * checked against it before it is made: the typed address, the listing built
 * from it, every `download_url` a listing names and every hop of a redirect.
 */
internal object SkillAddressPolicy {
    /** The hosts a user may type. */
    val TYPED_HOSTS = setOf("github.com", "raw.githubusercontent.com")
    /** The hosts a fetch may go to: those two, and the listing API the app itself asks. */
    val FETCH_HOSTS = TYPED_HOSTS + "api.github.com"

    /** `https`, one of [FETCH_HOSTS] exactly, the default port, no user-info. Nothing else is fetched. */
    fun allows(url: HttpUrl): Boolean =
        url.isHttps && url.host in FETCH_HOSTS && url.port == 443 && url.username.isEmpty() && url.password.isEmpty()
}

/**
 * GitHub skill address policy. The typed address is parsed once, with the
 * parser the HTTP client itself uses, so there is one reading of what the host
 * is; what is fetched is rebuilt from the parsed parts, never the typed text.
 */
internal open class SkillGitHubUrls {
    private class Input(val url: HttpUrl) {
        val parts = url.pathSegments.filter(String::isNotEmpty)
        val encodedParts = url.encodedPathSegments.filter(String::isNotEmpty)
        val isRaw = url.host == RAW_HOST
        val branchIndex = if (isRaw) 2 else 3
    }

    /**
     * The address as it will be read: always `https`. An `http` address is upgraded (both hosts serve `https`, and
     * a skill fetched in clear could be replaced on the way), a bare `host/path` gets the scheme, and any other
     * scheme is refused. So is a backslash or a control character (parsers disagree about where the host ends
     * then), user-info, a port other than the default, and every host but the two.
     */
    private fun input(value: String): Input? {
        val trimmed = value.trim()
        if (trimmed.any { it == '\\' || it.isISOControl() || it.isWhitespace() }) return null
        val text = when {
            trimmed.startsWith(SECURE, ignoreCase = true) -> SECURE + trimmed.substring(SECURE.length)
            trimmed.startsWith(CLEAR, ignoreCase = true) -> SECURE + trimmed.substring(CLEAR.length)
            anyScheme.containsMatchIn(trimmed) -> return null
            else -> SECURE + trimmed
        }
        val url = text.toHttpUrlOrNull() ?: return null
        if (url.host !in SkillAddressPolicy.TYPED_HOSTS || !SkillAddressPolicy.allows(url)) return null
        return Input(url)
    }

    open fun location(value: String): GitHubInfo? {
        val input = input(value) ?: return null
        val branch = input.branchIndex
        if (input.parts.size <= branch) return null
        val remaining = input.parts.drop(branch + 1)
        val directory = if (remaining.lastOrNull().equals("SKILL.md", ignoreCase = true)) remaining.dropLast(1) else remaining
        return GitHubInfo(input.parts[0], input.parts[1], input.parts[branch], directory.joinToString("/"))
    }

    /** The address of the skill's document on the raw host, rebuilt from the parts of what was typed. */
    open fun document(value: String): String? {
        val input = input(value) ?: return null
        val parts = input.encodedParts
        val path: List<String>
        if (input.isRaw) {
            if (parts.size < 3) return null
            path = if (input.parts.last().equals("SKILL.md", ignoreCase = true)) parts else parts + "SKILL.md"
        } else {
            if (parts.size < 4) return null
            val below = parts.drop(4)
            path = parts.take(2) + parts[3] + if (below.joinToString("/").endsWith("SKILL.md", ignoreCase = true)) below else below + "SKILL.md"
        }
        val rebuilt = HttpUrl.Builder().scheme("https").host(RAW_HOST)
        path.forEach { rebuilt.addEncodedPathSegment(it) }
        // A raw address may carry a query of its own (an access token of a private repository); a fragment is never sent.
        if (input.isRaw) rebuilt.encodedQuery(input.url.encodedQuery)
        return rebuilt.build().toString()
    }

    private companion object {
        const val RAW_HOST = "raw.githubusercontent.com"
        const val SECURE = "https://"
        const val CLEAR = "http://"
        val anyScheme = Regex("^[A-Za-z][A-Za-z0-9+.-]*://")
    }
}
