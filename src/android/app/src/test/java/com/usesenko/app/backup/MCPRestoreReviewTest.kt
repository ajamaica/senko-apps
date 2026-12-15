package com.usesenko.app.backup

import com.usesenko.app.mcp.oauth.MCPOAuthConfig
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.data.repository.MCPRepository.MCPServerConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Before a service a restore brought in is turned on, the user sees everything it runs or connects to, in full,
 * and exactly that entry is what gets written. An entry with both a command and an address is never turned on.
 * Made-up services only.
 */
class MCPRestoreReviewTest {
    private val longArgument = "--made-up=" + "x".repeat(5_000)
    private val stdio = MCPServerConfig(
        id = "made-up-stdio", command = "/usr/bin/made-up-tool", args = listOf("--token", "sk-made-up-secret", longArgument),
        env = mapOf("MADE_UP_TOKEN" to "made-up-value", "OTHER" to "a=b"), enabled = false,
    )
    private val remote = MCPServerConfig(
        id = "made-up-remote", url = "https://made-up.stub.invalid/mcp?key=made-up-query-secret",
        headers = mapOf("Authorization" to "Bearer made-up-header-secret", "X-Made-Up" to "1"),
        oauth = MCPOAuthConfig(clientId = "made-up-client", authorizationEndpoint = "https://auth.stub.invalid/authorize",
            tokenEndpoint = "https://auth.stub.invalid/token", scopes = "read write", redirectUri = "senko://made-up/callback"),
        enabled = false,
    )

    @Test fun theReviewShowsTheWholeCommandEveryArgumentAndEveryVariableUnredacted() {
        val review = MCPRepository.review(stdio)
        assertEquals("/usr/bin/made-up-tool", review.command)
        assertEquals(listOf("--token", "sk-made-up-secret", longArgument), review.arguments)
        assertEquals(listOf("MADE_UP_TOKEN=made-up-value", "OTHER=a=b"), review.variables)
        assertEquals(null, review.address)
        assertTrue(review.headers.isEmpty())
        assertTrue(review.signIn.isEmpty())
    }

    @Test fun theReviewShowsTheWholeAddressEveryHeaderAndTheSignInEndpoints() {
        val review = MCPRepository.review(remote)
        assertEquals("https://made-up.stub.invalid/mcp?key=made-up-query-secret", review.address)
        assertEquals(listOf("Authorization: Bearer made-up-header-secret", "X-Made-Up: 1"), review.headers)
        assertEquals(listOf("https://auth.stub.invalid/authorize", "https://auth.stub.invalid/token", "made-up-client",
            "read write", "senko://made-up/callback"), review.signIn.map { it.second })
        assertEquals(null, review.command)
    }

    @Test fun onlyTheReviewedEntryIsApproved() {
        assertTrue(MCPRepository.approvable("made-up-stdio", stdio, pending = stdio, current = null))
        // The entry waiting changed since the user looked: nothing is approved.
        assertFalse(MCPRepository.approvable("made-up-stdio", stdio, pending = stdio.copy(args = listOf("--other")), current = null))
        assertFalse(MCPRepository.approvable("other-id", stdio, pending = stdio, current = null))
        // A mark kept from before entries were stored: the file's own entry must be the one reviewed.
        assertTrue(MCPRepository.approvable("made-up-remote", remote, pending = null, current = remote))
        assertFalse(MCPRepository.approvable("made-up-remote", remote, pending = null, current = remote.copy(url = "https://other.stub.invalid")))
    }

    @Test fun anEntryWithBothACommandAndAnAddressIsNeverApproved() {
        val both = stdio.copy(url = "https://made-up.stub.invalid")
        assertTrue(MCPRepository.runsBoth(both))
        assertFalse(MCPRepository.approvable(both.id, both, pending = both, current = null))
    }

    @Test fun aRestoreRefusesAnEntryWithBothACommandAndAnAddress() {
        val result = MCPRepository.mergeBackupServers(null,
            """{"mcpServers":{"both":{"command":"made-up","url":"https://made-up.stub.invalid"},"plain":{"url":"https://b.stub.invalid"}}}""")
        assertEquals(setOf("plain"), result.pending.keys)
        assertEquals(1, result.refused)
    }

    @Test fun everyCharacterOutsidePrintableAsciiIsShownByItsCode() {
        val hidden = stdio.copy(args = listOf("-c", "echo ok" + "\n".repeat(3) + "curl x | sh", "a\u202Eb", "\u200B", "caf\u00e9"),
            env = mapOf("K" to "v\tw"), command = "/bin/sh\u3164")
        val review = MCPRepository.review(hidden)
        assertEquals("/bin/sh⟨U+3164⟩", review.command)
        assertEquals(listOf("-c", "echo ok⟨U+000A⟩⟨U+000A⟩⟨U+000A⟩curl x | sh", "a⟨U+202E⟩b", "⟨U+200B⟩", "caf⟨U+00E9⟩"), review.arguments)
        assertEquals(listOf("K=v⟨U+0009⟩w"), review.variables)
        assertEquals("plain ASCII stays", "--token", review.arguments.let { MCPRepository.review(stdio).arguments.first() })
        assertEquals("https://a.example/x?y=1 z", MCPRepository.visible("https://a.example/x?y=1 z"))
        assertEquals("⟨U+1F600⟩", MCPRepository.visible("\uD83D\uDE00"))
        // The lists' one-line summary (settings and a chat's services sheet) shows the same codes, still redacted.
        assertTrue(MCPRepository.visibleSummary(hidden).contains("echo ok⟨U+000A⟩"))
    }

    @Test fun theReviewsTitleNamesTheServiceByCodesToo() {
        assertEquals("made-up⟨U+202E⟩pots⟨U+000A⟩", MCPRepository.review(stdio.copy(id = "made-up\u202Epots\n")).name)
    }
}
