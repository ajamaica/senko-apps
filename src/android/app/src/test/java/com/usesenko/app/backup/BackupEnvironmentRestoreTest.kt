package com.usesenko.app.backup

import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.sandbox.GuestEnvironment
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A restore brings back only variables that are secrets by their name (a key, a token, a secret, a password);
 * never one the app sets itself, and nothing that could change where programs connect or what they load. The
 * user is told how many were left out. Made-up values only.
 */
class BackupEnvironmentRestoreTest {
    @Test fun secretNamesAreRestorable() {
        for (name in listOf("OPENAI_API_KEY", "GITHUB_TOKEN", "HF_TOKEN", "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN",
            "STRIPE_SECRET", "DB_PASSWORD", "SSH_KEY", "api_key", "MY_TOKEN_ID")) assertTrue(name, EnvVarRepository.restorableFromBackup(name))
    }

    /** The rule iOS uses: a secret word (KEY, TOKEN, SECRET, PASSWORD, PAT) after the first, and no routing last word. */
    @Test fun namesWithoutASecretWordOrEndingInWhereSomethingGoesAreNot() {
        for (name in listOf(
            // plain data, but no secret word: iOS leaves these out of a restore, and so does Android now
            "AWS_DEFAULT_REGION", "GOOGLE_CLOUD_PROJECT", "OPENAI_ORG", "SMTP_USER", "SMTP_USERNAME", "NOTIFY_EMAIL", "MY_SERVICE_ID",
            // a secret word, then a last word saying where something goes or what runs
            "RESTIC_PASSWORD_COMMAND", "MY_TOKEN_FILE", "API_KEY_HELPER", "SECRET_KEY_PROVIDER", "TOKEN_SERVER", "KEY_ADDR",
            "API_KEY_ADDRESS", "VAULT_TOKEN_PROGRAM", "SSH_KEY_SOCK",
            // the six named in the iOS change
            "HTTPS_PROXY", "NPM_CONFIG_REGISTRY", "OPENAI_BASE_URL", "NODE_EXTRA_CA_CERTS", "GIT_SSH_COMMAND", "GIT_CONFIG_KEY_0",
            // not a plain ASCII name
            "API_KÉY", "API-KEY", "API KEY",
        )) assertFalse(name, EnvVarRepository.restorableFromBackup(name))
    }

    @Test fun anythingElseIsNot() {
        for (name in listOf(
            // loaders, interpreters, tools that run commands or read config
            "LD_PRELOAD", "LD_LIBRARY_PATH", "BASH_ENV", "ENV", "PROMPT_COMMAND", "PYTHONSTARTUP", "PYTHONPATH", "PYTHONHOME",
            "PYTHONWARNINGS", "PYTHONBREAKPOINT", "NODE_OPTIONS", "NODE_PATH", "PERL5OPT", "RUBYOPT", "GIT_SSH_COMMAND",
            "GIT_ASKPASS", "GIT_PROXY_COMMAND", "GIT_TEMPLATE_DIR", "GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0",
            "GIT_CONFIG_GLOBAL", "GIT_TOKEN", "NPM_CONFIG_REGISTRY", "NPM_CONFIG__AUTH_TOKEN", "PIP_INDEX_URL", "LESSOPEN", "MANPAGER",
            "BROWSER", "PS0", "HOME", "XDG_CONFIG_HOME", "PATH", "IFS", "SHELL", "EDITOR", "VISUAL", "PAGER",
            // where requests go
            "OPENAI_BASE_URL", "ANTHROPIC_BASE_URL", "API_HOST", "SERVICE_ENDPOINT", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
            "MY_API_URL", "DATA_DIR", "TOOL_OPTS", "TOOL_CMD", "TOOL_CONFIG_FILE",
            // the app's own
            "TYPESAFE_API_KEY", "SENKO_SESSION_ID", "SENKO_RUN_TOKEN",
            // a bare word
            "TOKEN", "KEY", "_KEY",
        )) assertFalse(name, EnvVarRepository.restorableFromBackup(name))
    }

    @Test fun aRestoreAddsOnlyRestorableNamesAndKeepsWhatTheDeviceAlreadyHas() {
        assertEquals(BackupImporter.EnvRestore.ADD, BackupImporter.environmentRestore("MADE_UP_TOKEN", "x", existing = null))
        // A restore never replaces the device's own value.
        assertEquals(BackupImporter.EnvRestore.UNCHANGED, BackupImporter.environmentRestore("MADE_UP_TOKEN", "x", existing = "y"))
        assertEquals(BackupImporter.EnvRestore.REFUSE, BackupImporter.environmentRestore("RESTIC_PASSWORD_COMMAND", "made-up", existing = null))
        assertEquals(BackupImporter.EnvRestore.REFUSE, BackupImporter.environmentRestore("LD_PRELOAD", "/made/up.so", existing = null))
        assertEquals(BackupImporter.EnvRestore.REFUSE, BackupImporter.environmentRestore("OPENAI_BASE_URL", "https://made-up.stub.invalid", existing = "https://other.stub.invalid"))
        assertEquals(BackupImporter.EnvRestore.UNCHANGED, BackupImporter.environmentRestore("PATH", "/usr/bin", existing = "/usr/bin"))
        assertEquals(BackupImporter.EnvRestore.REFUSE, BackupImporter.environmentRestore("TYPESAFE_API_KEY", "made-up", existing = null))
        assertEquals(BackupImporter.EnvRestore.REFUSE, BackupImporter.environmentRestore("https_proxy", "http://proxy.stub.invalid", existing = null))
    }

    @Test fun theAppsOwnNamesAreKnownAsManaged() {
        for (name in listOf("PATH", "HOME", "ENV", "BROWSER", "TERM", "TZ", "LANG", "LC_ALL", "PS1", "http_proxy", "HTTPS_PROXY", "no_proxy",
            "SENKO_CHAT_SESSION_ID", "TYPESAFE_BASE_URL", "TYPESAFE_API_KEY", "GOMAXPROCS", "NODE_COMPILE_CACHE"))
            assertTrue(name, GuestEnvironment.isManagedName(name))
        assertFalse(GuestEnvironment.isManagedName("OPENAI_API_KEY"))
    }

    @Test fun theNoticeIsInEveryLanguageWithTheSameArguments() {
        val res = File("src/main/res")
        val name = "name=\"backup_report_env_vars_not_restored\""
        val folders = res.listFiles()!!.filter { File(it, "strings.xml").isFile && File(it, "strings.xml").readText().contains("name=\"backup_report_unreadable\"") }
        assertTrue(folders.size >= 23)
        for (folder in folders) {
            val line = File(folder, "strings.xml").readLines().singleOrNull { name in it }
            assertTrue("${folder.name} lacks it", line != null)
            assertTrue(folder.name, "%1\$s" in line!! && "%2\$d" in line)
        }
    }
}
