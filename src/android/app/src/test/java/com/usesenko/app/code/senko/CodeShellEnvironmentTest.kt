package com.usesenko.app.code.senko

import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.data.ServiceIntegration
import com.usesenko.app.sandbox.ShellScope
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A Code project's shell environment on the JVM (Phase 3 Task 6; iOS twin CodeShellScopeTests'
 * testFilterDropsGitHubCredentialsByNameAndValue): GitHub credentials go by name and by value, aliases and the SSH agent
 * with them, everything else stays; the project's own HOME and no global git config; the chat's scope is unchanged.
 */
class CodeShellEnvironmentTest {
    private val catalog = ServiceIntegration.parseCatalog(File("../../shared/integrations/catalog.json").readText())

    @Test fun filteredDropsTokensAliasesAndSocket() {
        assertEquals(listOf("GH_TOKEN", "GITHUB_TOKEN"), catalog.first { it.id == "github" }.credentialKeys)
        val env = mapOf(
            "GH_TOKEN" to "ghp_longtoken123", "GITHUB_TOKEN" to "", "ALIAS" to " ghp_longtoken123 ",
            "URL" to "https://x:ghp_longtoken123@github.com/a", "SSH_AUTH_SOCK" to "/s", "OTHER" to "1", "HOME" to "/root",
        )
        val token = CodeShellEnvironment.githubToken(env, catalog)
        assertEquals("ghp_longtoken123", token)
        assertEquals(mapOf("OTHER" to "1", "HOME" to "/root"), CodeShellEnvironment.filtered(env, catalog, token))
        // The token named only by the caller still goes, by value.
        assertEquals(mapOf("B" to "2"), CodeShellEnvironment.filtered(mapOf("A" to "tok", "B" to "2"), emptyList(), "tok"))
        // GITHUB_TOKEN alone (GH_TOKEN unset) is the token in effect too.
        val second = mapOf("GITHUB_TOKEN" to "ghp_second12345", "COPY" to "ghp_second12345", "KEEP" to "x")
        assertEquals(mapOf("KEEP" to "x"), CodeShellEnvironment.filtered(second, catalog, CodeShellEnvironment.githubToken(second, catalog)))
        // With no integrations catalog at all, the three names still go.
        assertEquals(mapOf("KEEP" to "x"),
            CodeShellEnvironment.filtered(mapOf("GH_TOKEN" to "a", "GITHUB_TOKEN" to "b", "SSH_AUTH_SOCK" to "c", "KEEP" to "x"), emptyList(), null))
    }

    /** Fix round 1: a second GitHub credential under a name the catalog doesn't list goes too, by its name. */
    @Test fun filteredDropsOtherGitHubCredentialNames() {
        val env = mapOf("GITHUB_PAT" to "p1", "GH_ENTERPRISE_TOKEN" to "p2", "my_github_token" to "p3", "GITHUB_API_KEY" to "p4",
            "GH_SECRET" to "p5", "GITHUB_USER" to "me", "GHOST" to "1", "PATH" to "/usr/bin")
        assertEquals(mapOf("GITHUB_USER" to "me", "GHOST" to "1", "PATH" to "/usr/bin"), CodeShellEnvironment.filtered(env, catalog, null))
    }

    @Test fun filteredKeepsOtherKeys() {
        val env = mapOf("PATH" to "/usr/bin", "LANG" to "C.UTF-8", "OPENAI_API_KEY" to "sk-other", "SHORT" to "abc")
        assertEquals(env, CodeShellEnvironment.filtered(env, catalog, null))
        // A short token removes only a value that is exactly it, never one that merely contains it.
        assertEquals(mapOf("PATH" to "/usr/bin", "LANG" to "C.UTF-8", "OPENAI_API_KEY" to "sk-other"),
            CodeShellEnvironment.filtered(env, catalog, "abc"))
        assertEquals(mapOf("A" to "xabcx"), CodeShellEnvironment.filtered(mapOf("A" to "xabcx"), catalog, "abc"))
    }

    @Test fun isolatedHasItsOwnHomeAndNoGlobalGitConfig() {
        val id = CodeProjectId("6F1B2C3D-0000-4000-8000-ABCDEF012345")
        val home = CodeShellEnvironment.home(id)
        assertEquals("/home/senko-code/6f1b2c3d-0000-4000-8000-abcdef012345", home)
        assertFalse(home.startsWith("/root") || home.startsWith(CodeProject.GUEST_LIBRARY))
        val env = mapOf("HOME" to "/root", "XDG_CONFIG_HOME" to "/root/.config", "GIT_CONFIG" to "/x", "GIT_CONFIG_PARAMETERS" to "'a=b'",
            "GIT_CONFIG_COUNT" to "1", "GH_TOKEN" to "ghp_longtoken123", "KEEP" to "1")
        val project = CodeShellEnvironment.forProject(env, catalog, home)
        // Caches and temporary files stay inside what the runtime lets the shell write (CodeShellConfinement).
        // Phase 4 Task 10: GIT_TERMINAL_PROMPT=0, so no git prompt waits on a terminal for credentials.
        assertEquals(mapOf("HOME" to home, "GIT_CONFIG_GLOBAL" to "/dev/null", "GIT_CONFIG_NOSYSTEM" to "1", "GIT_TERMINAL_PROMPT" to "0", "KEEP" to "1",
            "NODE_COMPILE_CACHE" to "$home/.cache/node-compile", "TMPDIR" to "/tmp"), project)
    }

    @Test fun chatScopeUnchanged() {
        assertEquals("cd /root || exit;", ShellScope.CHAT_START_LINE)
        val scope = ShellScope.CodeProject("/var/senko/shared/Code/It's", "/home/senko-code/x")
        assertEquals("mkdir -p '/home/senko-code/x' 2>/dev/null; cd '/var/senko/shared/Code/It'\\''s' || exit;", scope.startLine)
        assertTrue(ShellScope.Chat is ShellScope)
    }
}
