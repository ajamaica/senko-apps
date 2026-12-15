package com.usesenko.app.code.senko

import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.data.ServiceIntegration

/**
 * The environment of a Code project's shell (ShellScope.CodeProject): the chat's own environment (the runtime's
 * defaults, Senko's managed variables, then the person's), less everything that would let the agent reach GitHub or an
 * SSH agent, with its own HOME and no global git config. The SSH key never exists in the guest; the GitHub token lives in
 * the person's encrypted variables and reaches a shell only through the environment, so this is the one place it is kept
 * out. Plain JVM code. iOS twin: Code/Senko/CodeShellScope.swift (CodeShellEnvironment).
 */
object CodeShellEnvironment {
    /** Never in a Code shell, whatever the integrations say. */
    val ALWAYS_REMOVED: Set<String> = setOf("GH_TOKEN", "GITHUB_TOKEN", "SSH_AUTH_SOCK")

    /** The GitHub integration's id in ServiceIntegration.catalog (src/shared/integrations/catalog.json). */
    const val GITHUB_INTEGRATION = "github"

    /**
     * A token this long or longer is also removed from inside other values (a URL with it as a password, an alias with a
     * prefix); a shorter one only where it is the whole value, so a short token can't empty the shell.
     */
    const val MINIMUM_EMBEDDED_TOKEN_LENGTH = 8

    /**
     * A name that reads as a GitHub credential even when the catalog doesn't list it (a second token the person stored
     * as `GITHUB_PAT`, `GH_ENTERPRISE_TOKEN`, `MY_GITHUB_TOKEN`): any name with GITHUB or a GH_ prefix that also says
     * TOKEN, PAT, KEY or SECRET, any case.
     */
    fun looksLikeGitHubCredential(name: String): Boolean {
        val upper = name.uppercase()
        val github = "GITHUB" in upper || upper.startsWith("GH_")
        return github && listOf("TOKEN", "PAT", "KEY", "SECRET").any { it in upper }
    }

    /** Variables git and other tools would read config from outside the project. */
    val CONFIG_VARIABLES_REMOVED: Set<String> = setOf("XDG_CONFIG_HOME", "GIT_CONFIG", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT")

    /**
     * [environment] without [ALWAYS_REMOVED], without every `credentialKeys` entry of the GitHub integration, and without
     * any variable whose value is a GitHub token: [githubToken], and the value any GitHub credential key has in
     * [environment] itself (the person's and Senko's own can differ). Values are compared trimmed; a token of at least
     * [MINIMUM_EMBEDDED_TOKEN_LENGTH] characters also removes a value that contains it.
     */
    fun filtered(environment: Map<String, String>, integrations: List<ServiceIntegration>, githubToken: String?): Map<String, String> {
        val credentialKeys = integrations.firstOrNull { it.id == GITHUB_INTEGRATION }?.credentialKeys.orEmpty().toSet()
        val names = ALWAYS_REMOVED + credentialKeys
        val tokens = credentialKeys.mapNotNull { environment[it] } + listOfNotNull(githubToken)
        val secrets = tokens.map { it.trim() }.filter { it.isNotEmpty() }.toSet()
        return environment.filter { (name, value) ->
            if (name in names || looksLikeGitHubCredential(name)) return@filter false
            val trimmed = value.trim()
            secrets.none { secret -> trimmed == secret || (secret.length >= MINIMUM_EMBEDDED_TOKEN_LENGTH && value.contains(secret)) }
        }
    }

    /**
     * A project's own HOME in the runtime: empty, made on demand, outside the project and outside /root (where the chat's
     * shell keeps its dotfiles, credentials an earlier chat saved included).
     */
    fun home(project: CodeProjectId): String = "/home/senko-code/" + project.raw.lowercase()

    /**
     * [environment] with HOME set to [home], global and system git config off (`GIT_CONFIG_GLOBAL=/dev/null`,
     * `GIT_CONFIG_NOSYSTEM=1`; a commit then needs the repository's own identity, and git says so) and
     * [CONFIG_VARIABLES_REMOVED] unset.
     */
    fun isolated(environment: Map<String, String>, home: String): Map<String, String> =
        environment.filterKeys { it !in CONFIG_VARIABLES_REMOVED } +
            mapOf("HOME" to home, "GIT_CONFIG_GLOBAL" to "/dev/null", "GIT_CONFIG_NOSYSTEM" to "1",
                // No git prompt ever waits on a terminal for a user name or password (there are no credentials to give).
                "GIT_TERMINAL_PROMPT" to "0",
                // The shell can't write /root (CodeShellConfinement): caches go to its HOME, temporary files to its own /tmp.
                "NODE_COMPILE_CACHE" to "$home/.cache/node-compile", "TMPDIR" to CodeShellConfinement.SCRATCH)

    /** The GitHub token in effect: the value of the integration's first credential key that is set, or null. */
    fun githubToken(environment: Map<String, String>, integrations: List<ServiceIntegration>): String? {
        val github = integrations.firstOrNull { it.id == GITHUB_INTEGRATION } ?: return null
        return github.effectiveKey(environment)?.let { environment[it] }
    }

    /**
     * The only variables a Code project's shell gets (an allowlist; anything else the host, the runtime's defaults, the
     * person or Senko's managed provider adds, `TYPESAFE_API_KEY` included, is dropped), and why each is there:
     * - `PATH`, `HOME` (the private home), `TMPDIR` (the private /tmp), `PWD`, `OLDPWD`, `SHLVL`, `_`: what a shell sets or
     *   needs to find programs and its folders.
     * - `SHELL`, `USER`, `LOGNAME`, `TERM`, `LANG`, `LC_*`, `CHARSET`, `TZ`: locale, terminal and time for programs.
     * - `ENV` (/etc/profile, BusyBox sh's startup file) and `PS1`: the shell's own setup.
     * - `NO_COLOR`, `PYTHONDONTWRITEBYTECODE`, `GOMAXPROCS`, `NODE_COMPILE_CACHE` (in the private home): Senko's runtime
     *   tuning (plain text output, no .pyc writes, two worker threads, Node's compile cache).
     * - `GIT_CONFIG_GLOBAL`, `GIT_CONFIG_NOSYSTEM`, `GIT_TERMINAL_PROMPT`, `PAGER`, `GIT_PAGER`: git isolation and no prompts
     *   or pagers waiting on a terminal.
     * - The proxy variables (`http_proxy`, `https_proxy`, `all_proxy`, `no_proxy`, either case): the device's proxy, so the
     *   network works behind one; dropped when the value carries credentials (`user:pass@`).
     * Ordinary chats and the person's terminal don't go through this. iOS twin: CodeShellEnvironment.allowed.
     */
    val ALLOWED_NAMES: Set<String> = setOf(
        "PATH", "HOME", "TMPDIR", "PWD", "OLDPWD", "SHLVL", "_", "SHELL", "USER", "LOGNAME", "TERM", "LANG", "CHARSET", "TZ",
        "ENV", "PS1", "NO_COLOR", "PYTHONDONTWRITEBYTECODE", "GOMAXPROCS", "NODE_COMPILE_CACHE",
        "GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM", "GIT_TERMINAL_PROMPT", "PAGER", "GIT_PAGER",
    ) + PROXY_NAMES

    private val PROXY_NAMES: Set<String>
        get() = setOf("http_proxy", "https_proxy", "all_proxy", "no_proxy", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY")

    /** [environment] without anything outside [ALLOWED_NAMES] (`LC_*` too), and without a proxy that carries credentials. */
    fun allowed(environment: Map<String, String>): Map<String, String> = environment.filter { (name, value) ->
        (name in ALLOWED_NAMES || name.startsWith("LC_")) && !(name in PROXY_NAMES && '@' in value)
    }

    /** [environment] as a Code project's shell gets it: [filtered], then [isolated] with [home]. */
    fun forProject(environment: Map<String, String>, integrations: List<ServiceIntegration>, home: String): Map<String, String> =
        isolated(filtered(environment, integrations, githubToken(environment, integrations)), home)
}

/**
 * What a Code project's shell may change and see, enforced by the runtime for the session (`Confinement` in
 * src/shared/core/runtime/src/fs/confine.rs): every path is resolved first (links, `..`, the cwd), then the longest root
 * containing it decides. The shell writes only its project, its own HOME and its own /tmp (a private scratch folder bound
 * there for the conversation), and sees nothing of the chats' home or of the folders Senko itself reads later: skills,
 * MCP servers (`senko-global/mcp-servers/servers.json`), memory, the shared Files folder with the other projects, each
 * chat's offloads and browser data, and the person's mounted folders (all under /var/senko). The rest of the system
 * (programs, toolchains, /etc, /usr/local/lib/senko-mcp-cli, which Senko runs) stays readable, not writable.
 * iOS twin: Code/Senko/CodeShellScope.swift (CodeShellConfinement).
 */
object CodeShellConfinement {
    /** The guest path of the private scratch folder. */
    const val SCRATCH = "/tmp"

    /**
     * Never visible: the chats' HOME, other projects' HOMEs and everything under Senko's folders (the project, and the
     * conversation's own attachments, are let back in). `/var/minis` is the old name of `/var/senko`.
     */
    val HIDDEN: List<String> = listOf("/root", "/home", "/var/senko", "/var/minis")

    /** Readable, never writable: the files the person attached to this conversation. */
    val READABLE: List<String> = listOf("/var/senko/attachments")

    fun confinement(projectRoot: String, home: String): com.usesenko.app.sandbox.RustConfinement =
        // The project's git configuration, hooks, info and objects/info stay read-only, and no link goes inside a .git:
        // a later host push, or the person's own git, would trust them (protect_git in the runtime).
        com.usesenko.app.sandbox.RustConfinement(writable = listOf(projectRoot, home, SCRATCH), readable = READABLE, hidden = HIDDEN, protectGit = true)

    /** The host folder bound at /tmp for [sessionId]'s Code shell: one per conversation, in the app's cache. */
    fun scratchDirectory(context: android.content.Context, sessionId: String): java.io.File {
        val plain = sessionId.isNotEmpty() && sessionId.length <= 128 && sessionId.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '-' || it == '_' }
        val name = if (plain) sessionId else java.security.MessageDigest.getInstance("SHA-256")
            .digest(sessionId.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
        return java.io.File(context.cacheDir, "senko-code-scratch/$name")
    }
}
