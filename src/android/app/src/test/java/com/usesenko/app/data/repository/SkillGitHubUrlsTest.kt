package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.GitHubInfo
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

/**
 * The address policy of a skill import. An address is parsed once, with the
 * parser the HTTP client uses, and what is fetched is rebuilt from its parts.
 * Made-up owners and repositories; nothing is fetched here.
 */
class SkillGitHubUrlsTest {
    private val urls = SkillGitHubUrls()
    private val raw = "https://raw.githubusercontent.com"

    @Test fun aTypedAddressIsTrimmedGetsHttpsAndHttpIsUpgraded() {
        for (input in listOf(" github.com/u/r/tree/b/d \n", "http://github.com/u/r/tree/b/d", "HTTP://github.com/u/r/tree/b/d",
            "https://github.com/u/r/tree/b/d", "HTTPS://GitHub.com/u/r/tree/b/d", "https://github.com:443/u/r/tree/b/d")) {
            assertEquals(input, "$raw/u/r/b/d/SKILL.md", urls.document(input))
            assertEquals(input, GitHubInfo("u", "r", "b", "d"), urls.location(input))
        }
        assertEquals("$raw/u/r/b/d/SKILL.md", urls.document("http://raw.githubusercontent.com/u/r/b/d/SKILL.md"))
        assertEquals("$raw/u/r/b/d/SKILL.md?x=1", urls.document(" http://raw.githubusercontent.com/u/r/b/d?x=1"))
    }

    @Test fun anyOtherSchemeIsRefused() {
        for (input in listOf("ftp://raw.githubusercontent.com/u/r/b/SKILL.md", "file:///made/up/SKILL.md", "content://made.up/SKILL.md",
            "ws://github.com/u/r/blob/b/d", "git+ssh://github.com/u/r/blob/b/d", "javascript://github.com/u/r/blob/b/d")) {
            assertNull(input, urls.document(input)); assertNull(input, urls.location(input))
        }
    }

    @Test fun onlyTheTwoHostsAreAcceptedAndNoLookAlike() {
        for (host in listOf("example.com", "github.com.made-up.invalid", "made-up-github.com", "api.github.com", "gist.github.com",
            "raw.githubusercontent.com.made-up.invalid", "localhost", "127.0.0.1", "[::1]", "10.0.2.2")) {
            val input = "https://$host/u/r/blob/b/SKILL.md"
            assertNull(input, urls.document(input)); assertNull(input, urls.location(input))
        }
    }

    @Test fun userInfoAndAnyPortButTheDefaultAreRefused() {
        for (input in listOf("https://made-up-user@github.com/u/r/blob/b/d", "https://made-up-user:made-up-pass@raw.githubusercontent.com/u/r/b/SKILL.md",
            "https://github.com:8443/u/r/blob/b/d", "http://github.com:80/u/r/blob/b/d", "https://raw.githubusercontent.com:444/u/r/b/SKILL.md")) {
            assertNull(input, urls.document(input)); assertNull(input, urls.location(input))
        }
    }

    @Test fun anAddressWhoseHostTwoParsersWouldReadDifferentlyIsRefused() {
        // A backslash before the `@`: one parser ends the host at the backslash, another reads what follows the `@`.
        for (input in listOf("https://raw.githubusercontent.com\\@made-up.invalid/u/r/b/SKILL.md", "https://github.com\\@made-up.invalid/u/r/blob/b/d",
            "https://made-up.invalid\\@github.com/u/r/blob/b/d", "https://github.com\\u/r/blob/b/d", "github.com\\@made-up.invalid/u/r/blob/b/d",
            "https://github.com/u/r/blob/b/d\tx", "https://github.com/u/r/blob/b/\nd")) {
            assertNull(input, urls.document(input)); assertNull(input, urls.location(input))
        }
        // An `@` in the path is only a character of the path.
        assertEquals("$raw/u/r/b/@made-up/SKILL.md", urls.document("https://github.com/u/r/blob/b/@made-up"))
    }

    @Test fun whatIsFetchedIsRebuiltFromThePartsNotTheTypedText() {
        // Dot segments are resolved by the parser before the parts are read; a fragment is never sent.
        assertEquals("$raw/u/r/b/SKILL.md", urls.document("https://raw.githubusercontent.com/u/r/b/x/../SKILL.md#part"))
        assertEquals("$raw/u/r/b/d/SKILL.md?token=a%2Fb", urls.document("https://raw.githubusercontent.com/u/r/b/d/SKILL.md?token=a%2Fb#part"))
        assertEquals("$raw/u/r/b/a%3Fb/SKILL.md?token=x", urls.document("https://raw.githubusercontent.com/u/r/b/a%3Fb?token=x"))
        assertEquals("$raw/u/r/b/SKILL.md", urls.document("https://raw.githubusercontent.com/u/r/b///"))
        // Every result is an address the fetch policy accepts.
        for (input in listOf("github.com/u/r/tree/b/d", "http://raw.githubusercontent.com/u/r/b/d")) {
            assertTrue(SkillAddressPolicy.allows(urls.document(input)!!.toHttpUrl()))
        }
    }

    @Test fun githubAddressesUseTheFourthSegmentAsBranchAndDropQueryAndFragment() {
        assertEquals(GitHubInfo("u", "r", "b", "dir"), urls.location("https://github.com/u/r/tree/b/dir/skill.MD"))
        assertEquals("$raw/u/r/b/dir/skill.MD", urls.document("https://github.com/u/r/tree/b/dir/skill.MD"))
        assertEquals("$raw/u/r/b/d/SKILL.md", urls.document("https://github.com/u/r/blob/b/d?x=y#z"))
        assertEquals("$raw/u/r/b/SKILL.md", urls.document("https://github.com/u/r/blob/b"))
        assertEquals(GitHubInfo("u", "r", "b", "prefixSKILL.md"), urls.location("https://github.com/u/r/arbitrary/b/prefixSKILL.md"))
        assertEquals("$raw/u/r/b/prefixSKILL.md", urls.document("https://github.com/u/r/arbitrary/b/prefixSKILL.md"))
        assertEquals(GitHubInfo("u", "r", "b", "雪 space/d"), urls.location("https://github.com/u/r/blob/b/雪%20space/d"))
        assertEquals("$raw/u/r/b/%E9%9B%AA%20space/d/SKILL.md", urls.document("https://github.com/u/r/blob/b/雪%20space/d"))
    }

    @Test fun rawAddressesUseTheThirdSegmentAsBranch() {
        assertEquals(GitHubInfo("u", "r", "b", "nested"), urls.location("$raw/u/r/b/nested/SKILL.md"))
        assertEquals(GitHubInfo("u", "r", "b", ""), urls.location("$raw/u/r/b"))
    }

    @Test fun shortAddressesAreRefused() {
        for (input in listOf("https://github.com", "https://github.com/u", "https://github.com/u/r", "https://github.com/u/r/blob")) {
            assertNull(input, urls.location(input)); assertNull(input, urls.document(input))
        }
        for (input in listOf(raw, "$raw/u", "$raw/u/r")) { assertNull(input, urls.location(input)); assertNull(input, urls.document(input)) }
    }

    @Test fun theFetchPolicyAcceptsOnlyHttpsOnTheKnownHostsAtTheDefaultPort() {
        for (allowed in listOf("https://github.com/u/r", "https://raw.githubusercontent.com/u/r/b/SKILL.md", "https://api.github.com/repos/u/r/contents/d?ref=b"))
            assertTrue(allowed, SkillAddressPolicy.allows(allowed.toHttpUrl()))
        for (refused in listOf("http://raw.githubusercontent.com/u/r/b/SKILL.md", "http://github.com/u/r", "https://made-up.invalid/u/r/b/SKILL.md",
            "https://raw.githubusercontent.com:8443/u/r/b/SKILL.md", "https://made-up@raw.githubusercontent.com/u/r/b/SKILL.md", "http://127.0.0.1:8080/x",
            "https://localhost/x", "https://objects.githubusercontent.com/x", "https://github.com.made-up.invalid/x"))
            assertFalse(refused, SkillAddressPolicy.allows(refused.toHttpUrl()))
    }
}
