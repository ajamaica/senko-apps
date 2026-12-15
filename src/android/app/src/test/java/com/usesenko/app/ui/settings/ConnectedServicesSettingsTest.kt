package com.usesenko.app.ui.settings

import com.usesenko.app.data.repository.MCPRepository.MCPServerConfig
import com.usesenko.app.mcp.oauth.MCPOAuthController
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test

class ConnectedServicesSettingsTest {
    private fun oauthDraft() = MCPDraft.from(null, " fixture-secret ").copy(
        name = " fixture ",
        url = " https://example.invalid/mcp ",
        oauthClientId = " client ",
        oauthAuthEndpoint = " https://example.invalid/authorize ",
        oauthTokenEndpoint = " https://example.invalid/token ",
    )

    @Test fun stdioConversionUsesAndroidWhitespaceAndMapSemantics() = runTest {
        val draft = MCPDraft.from(null, "").copy(
            name = " fixture ", transport = 2, command = " fixture-command ",
            args = " one\ttwo  three ", env = " =ignored\n A = first\nmalformed\nA= last=with:separators ",
            headers = "X-Test: a:b", startupTimeout = "0", note = " \n ",
            url = "https://example.invalid/unused",
        )
        val config = draft.config(now = { 123L })
        assertEquals("fixture", config.id)
        assertTrue(config.enabled)
        assertEquals("fixture-command", config.command)
        assertEquals(listOf("one", "two", "three"), config.args)
        assertEquals(mapOf("A" to "last=with:separators"), config.env)
        assertEquals(mapOf("X-Test" to "a:b"), parseKeyValueLines(draft.headers, ':'))
        assertEquals("A=last=with:separators", mapToLines(config.env, "="))
        assertEquals(0, config.startupTimeoutSeconds)
        assertEquals(123L, config.createdAt)
        assertNull(config.url)
        assertNull(config.note)
        assertNull(draft.copy(startupTimeout = "invalid").config { 123L }.startupTimeoutSeconds)
        assertNull(draft.copy(startupTimeout = "").config { 123L }.startupTimeoutSeconds)
        assertEquals(45, draft.copy(startupTimeout = " 45 ").config { 123L }.startupTimeoutSeconds)
        assertEquals(emptyList<String>(), draft.copy(args = "").config { 123L }.args)
        assertEquals(emptyMap<String, String>(), draft.copy(env = "").config { 123L }.env)
    }

    @Test fun editPreservesOriginalIdentityEnabledAndCreationTimeWithoutClock() = runTest {
        val original = MCPServerConfig(id = "fixed", enabled = false, createdAt = 123L, url = "https://example.invalid/mcp")
        val draft = MCPDraft.from(original, "").copy(name = "changed", transport = 1)
        val config = draft.config { error("Editing must not request a creation timestamp") }
        assertEquals("fixed", config.id)
        assertFalse(config.enabled)
        assertEquals(123L, config.createdAt)
        assertNull(config.command)
        assertEquals(0, MCPDraft.from(config, "").transport)
    }

    @Test fun unsuccessfulEditSaveWritesTrimmedSecretBeforeUpdateAndRetainsDraft() = runTest {
        val original = MCPServerConfig(id = "fixed", enabled = false, createdAt = 123L, url = "https://example.invalid/mcp")
        val draft = oauthDraft().copy(original = original, note = "unsaved")
        val before = draft.copy()
        val events = mutableListOf<String>()
        val saved = draft.save(
            config = draft.config { error("No clock for edit") },
            secret = { id, value ->
                events += "secret"
                assertEquals("fixed", id)
                assertEquals("fixture-secret", value)
            },
            add = { error("Editing must call update") },
            update = { config ->
                events += "update"
                assertEquals("unsaved", config.note)
                false
            },
        )
        assertFalse(saved)
        assertEquals(listOf("secret", "update"), events)
        assertEquals(before, draft)
    }

    @Test fun authorizeWritesSecretBeforeControllerAndReturnsEachResultWithoutPersisting() = runTest {
        val draft = oauthDraft()
        val config = draft.config { 123L }
        for (expected in listOf(
            MCPOAuthController.Result.Success,
            MCPOAuthController.Result.Cancelled,
            MCPOAuthController.Result.Failed("fixture failure"),
        )) {
            val events = mutableListOf<String>()
            val result = draft.authorize(
                config = config,
                secret = { id, value ->
                    events += "secret"
                    assertEquals("fixture", id)
                    assertEquals("fixture-secret", value)
                },
                authorize = { id, url, oauth ->
                    events += "authorize"
                    assertEquals("fixture", id)
                    assertEquals("https://example.invalid/mcp", url)
                    assertEquals("client", oauth.clientId)
                    expected
                },
            )
            assertSame(expected, result)
            assertEquals(listOf("secret", "authorize"), events)
            assertEquals(" fixture-secret ", draft.oauthClientSecret)
        }
    }

    @Test fun incompleteOAuthAndSTDIODropOAuthAndSTDIOSaveAddsWithoutSecret() = runTest {
        val incomplete = oauthDraft().copy(oauthTokenEndpoint = "")
        assertNull(incomplete.config { 123L }.oauth)
        val draft = oauthDraft().copy(transport = 2, command = "fixture-command")
        val config = draft.config { 123L }
        assertNull(config.oauth)
        var adds = 0
        assertTrue(draft.save(
            config = config,
            secret = { _, _ -> error("STDIO must not write the secret store") },
            add = { adds++; assertEquals(config, it); true },
            update = { error("New service must not call update") },
        ))
        assertEquals(1, adds)
    }

    @Test fun aNewServiceCannotTakeTheNameOfOneAlreadyThere() {
        val taken = { name: String -> name == "kept" }
        val draft = MCPDraft(name = " kept ", url = "https://example.invalid/mcp")
        assertEquals(com.usesenko.app.R.string.mcp_form_error_name_taken, draft.validationError(taken))
        assertNull(draft.copy(name = "other").validationError(taken))
        // An edit keeps its own name, which is of course already there.
        val original = MCPServerConfig(id = "kept", url = "https://example.invalid/mcp")
        assertNull(MCPDraft.from(original, "").validationError(taken))
    }

    @Test fun aNewNameOnSeveralLinesIsRefusedAndInnerSpacesAreKept() {
        assertEquals(
            com.usesenko.app.R.string.mcp_form_error_name_one_line,
            MCPDraft(name = "two\nlines", url = "u").validationError(),
        )
        assertEquals(com.usesenko.app.R.string.mcp_form_error_name_one_line, MCPDraft(name = "tab\there", url = "u").validationError())
        assertNull(MCPDraft(name = " two words \n", url = "u").validationError())
    }

    @Test fun aHeaderOrEnvironmentLineWithoutItsSeparatorIsNamedInsteadOfDropped() {
        val headers = MCPDraft(name = "n", url = "u", headers = "A: 1\n\nfixture-broken\nB: 2")
        assertEquals(MCPFormProblem(com.usesenko.app.R.string.mcp_form_error_header_line, 3), headers.problem())
        assertEquals(com.usesenko.app.R.string.mcp_form_error_header_line, headers.validationError())
        assertEquals(
            MCPFormProblem(com.usesenko.app.R.string.mcp_form_error_header_line, 1),
            headers.copy(headers = ": no name").problem(),
        )
        val env = MCPDraft(name = "n", transport = 2, command = "c", env = "A=1\nfixture-broken")
        assertEquals(MCPFormProblem(com.usesenko.app.R.string.mcp_form_error_env_line, 2), env.problem())
        // Only the selected transport's text is checked; blank lines are fine.
        assertNull(headers.copy(transport = 2, command = "c").problem())
        assertNull(env.copy(env = "A=1\n \nB=x=y").problem())
    }

    @Test fun aTimeoutThatIsNotAWholeNumberOfSecondsIsRefused() {
        val draft = MCPDraft(name = "n", transport = 2, command = "c")
        assertNull(draft.copy(startupTimeout = "45").validationError())
        assertNull(draft.copy(startupTimeout = " ").validationError())
        assertEquals(com.usesenko.app.R.string.mcp_form_error_timeout, draft.copy(startupTimeout = "99999999999").validationError())
        assertEquals(com.usesenko.app.R.string.mcp_form_error_timeout, draft.copy(startupTimeout = "4x").validationError())
        assertEquals(com.usesenko.app.R.string.mcp_form_error_timeout, draft.copy(startupTimeout = "0").validationError())
    }

    @Test fun aBlankAddressIsNoAddress() {
        assertNull(MCPDraft(name = "n", url = " \n ").config { 1L }.url)
    }

    @Test fun theServiceDiscardQuestionHasItsOwnWordsInEveryLanguage() {
        val keys = listOf("mcp_discard_title", "mcp_discard_body", "mcp_discard_confirm", "mcp_discard_cancel")
        val files = java.io.File("src/main/res").listFiles()!!.map { java.io.File(it, "strings.xml") }.filter { it.isFile }
        assertTrue(files.size > 20)
        for (file in files) {
            val text = file.readText()
            for (key in keys) assertTrue("${file.parentFile.name} lacks $key", text.contains("name=\"$key\""))
        }
        // The persona's own words (they name the persona in many languages) stay out of the services sheet.
        val screen = java.io.File("src/main/java/com/usesenko/app/ui/settings/MCPIntegrationsScreen.kt").readText()
        assertFalse(screen.contains("soul_discard_"))
    }

    @Test fun aNewFormNeverShowsOrSignsOutAnotherServicesSignIn() {
        // A saved service "github" is signed in; a new form types its name.
        val typed = FormSignIn(savedId = null, storedAuthorized = false)
        assertFalse(typed.isAuthorized("github"))
        assertNull(typed.signOutTarget("github"))
        // The form signs in under a new name, then the name is typed over with the saved one.
        typed.authorized("fresh")
        assertTrue(typed.isAuthorized(" fresh "))
        assertEquals("fresh", typed.signOutTarget("fresh"))
        assertFalse(typed.isAuthorized("github"))
        assertNull(typed.signOutTarget("github"))
        typed.signedOut()
        assertFalse(typed.isAuthorized("fresh"))
    }

    @Test fun anEditFormShowsAndSignsOutItsOwnStoredService() {
        val edit = FormSignIn(savedId = "github", storedAuthorized = true)
        assertTrue(edit.isAuthorized("ignored"))
        assertEquals("github", edit.signOutTarget("ignored"))
        edit.signedOut()
        assertFalse(edit.isAuthorized("github"))
        edit.authorized("github")
        assertTrue(edit.isAuthorized("github"))
        assertFalse(FormSignIn(savedId = "github", storedAuthorized = false).isAuthorized("github"))
    }

    @Test fun aLineWithAnEmptyValueIsAcceptedAndTheMessageAsksOnlyForAName() {
        assertNull(MCPDraft(name = "n", url = "u", headers = "X-Empty:").problem())
        assertNull(MCPDraft(name = "n", transport = 2, command = "c", env = "EMPTY=").problem())
        val english = java.io.File("src/main/res/values/strings.xml").readText()
        for (key in listOf("mcp_form_error_header_line", "mcp_form_error_env_line")) {
            val text = Regex("name=\"$key\">([^<]*)<").find(english)!!.groupValues[1]
            assertFalse("$key must not ask for a value: $text", text.contains("value"))
        }
    }
}
