import Foundation

/// The environment of a Code project's shell (`ShellScope.codeProject`): the chat's own environment (Senko's managed
/// variables, then the person's), less everything that would let the agent reach GitHub or an SSH agent. The SSH key
/// never exists in the guest; the GitHub token lives in Keychain and reaches the shell only through these variables, so
/// this is the one place it is kept out. Android twin: code/senko/CodeShellScope.kt.
enum CodeShellEnvironment {
    /// Never in a Code shell, whatever the integrations say.
    static let alwaysRemoved: Set<String> = ["GH_TOKEN", "GITHUB_TOKEN", "SSH_AUTH_SOCK"]

    /// The GitHub integration's id in `ServiceIntegration.catalog` (src/shared/integrations/catalog.json).
    static let githubIntegration = "github"

    /// A token this long or longer is also removed from inside other values (a URL with it as a password, an alias
    /// variable with a prefix); a shorter one only where it is the whole value, so a short token can't empty the shell.
    static let minimumEmbeddedTokenLength = 8

    /// `environment` without `alwaysRemoved`, without every `credentialKeys` entry of the GitHub integration, and without
    /// any variable whose value is the GitHub token: `githubToken`, and the value any GitHub credential key has in
    /// `environment` itself (the person's and Senko's own can differ). Values are compared with surrounding white space
    /// trimmed.
    static func filtered(_ environment: [String: String], integrations: [ServiceIntegration],
                         githubToken: String?) -> [String: String] {
        let github = integrations.first { $0.id == githubIntegration }
        let credentialKeys = Set(github?.credentialKeys ?? [])
        let names = alwaysRemoved.union(credentialKeys)
        var tokens = Set(credentialKeys.compactMap { environment[$0] })
        if let githubToken { tokens.insert(githubToken) }
        let secrets = tokens.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return environment.filter { name, value in
            guard !names.contains(name) else { return false }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return !secrets.contains { secret in
                trimmed == secret || (secret.count >= minimumEmbeddedTokenLength && value.contains(secret))
            }
        }
    }

    /// Variables git and other tools would read config from outside the project, gone.
    static let configVariablesRemoved: Set<String> = ["XDG_CONFIG_HOME", "GIT_CONFIG", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT"]

    /// A project's own HOME in the runtime: empty, made on demand, outside the project and outside /root (where the
    /// chat's shell keeps its dotfiles, credentials an earlier chat saved included).
    static func home(for project: CodeProjectID) -> String { "/home/senko-code/" + project.raw.uuidString.lowercased() }

    /// `environment` with `HOME` set to `home`, global and system git config off (`GIT_CONFIG_GLOBAL=/dev/null`,
    /// `GIT_CONFIG_NOSYSTEM=1`; a commit then needs the repository's own `user.name`/`user.email`, and git says so) and
    /// `configVariablesRemoved` unset.
    static func isolated(_ environment: [String: String], home: String) -> [String: String] {
        var result = environment.filter { !configVariablesRemoved.contains($0.key) }
        result["HOME"] = home
        result["GIT_CONFIG_GLOBAL"] = "/dev/null"
        result["GIT_CONFIG_NOSYSTEM"] = "1"
        // No git prompt ever waits on a terminal for a user name or password (there are no credentials to give).
        result["GIT_TERMINAL_PROMPT"] = "0"
        // The shell can't write /root (`CodeShellConfinement`): caches go to its HOME, temporary files to its own /tmp.
        result["NODE_COMPILE_CACHE"] = home + "/.cache/node-compile"
        result["TMPDIR"] = CodeShellConfinement.scratch
        return result
    }

    /// The only variables a Code project's shell gets (an allowlist; anything else the host, the runtime's defaults, the
    /// person or Senko's managed provider adds, `TYPESAFE_API_KEY` included, is dropped), and why each is there:
    /// - `PATH`, `HOME` (the private home), `TMPDIR` (the private /tmp), `PWD`, `OLDPWD`, `SHLVL`, `_`: what a shell sets or
    ///   needs to find programs and its folders.
    /// - `SHELL`, `USER`, `LOGNAME`, `TERM`, `LANG`, `LC_*`, `CHARSET`, `TZ`: locale, terminal and time for programs.
    /// - `ENV` (/etc/profile, BusyBox sh's startup file) and `PS1`: the shell's own setup.
    /// - `NO_COLOR`, `PYTHONDONTWRITEBYTECODE`, `GOMAXPROCS`, `NODE_COMPILE_CACHE` (in the private home): Senko's runtime
    ///   tuning (plain text output, no .pyc writes, two worker threads, Node's compile cache).
    /// - `GIT_CONFIG_GLOBAL`, `GIT_CONFIG_NOSYSTEM`, `GIT_TERMINAL_PROMPT`, `PAGER`, `GIT_PAGER`: git isolation and no
    ///   prompts or pagers waiting on a terminal.
    /// - The proxy variables (`http_proxy`, `https_proxy`, `all_proxy`, `no_proxy`, either case): a proxy, so the network
    ///   works behind one; dropped when the value carries credentials (`user:pass@`).
    /// Ordinary chats and the person's terminal don't go through this. Android twin: CodeShellEnvironment.allowed.
    static let allowedNames: Set<String> = Set([
        "PATH", "HOME", "TMPDIR", "PWD", "OLDPWD", "SHLVL", "_", "SHELL", "USER", "LOGNAME", "TERM", "LANG", "CHARSET", "TZ",
        "ENV", "PS1", "NO_COLOR", "PYTHONDONTWRITEBYTECODE", "GOMAXPROCS", "NODE_COMPILE_CACHE",
        "GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM", "GIT_TERMINAL_PROMPT", "PAGER", "GIT_PAGER",
    ]).union(proxyNames)
    static let proxyNames: Set<String> = ["http_proxy", "https_proxy", "all_proxy", "no_proxy", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY"]

    /// `environment` without anything outside `allowedNames` (`LC_*` too), and without a proxy that carries credentials.
    static func allowed(_ environment: [String: String]) -> [String: String] {
        environment.filter { name, value in
            (allowedNames.contains(name) || name.hasPrefix("LC_")) && !(proxyNames.contains(name) && value.contains("@"))
        }
    }

    /// The GitHub token in effect: the value of the integration's first credential key that is set
    /// (`ServiceIntegration.effectiveKey`, the rule `IntegrationEnvironment.key(for:store:)` uses), or nil.
    static func githubToken(in environment: [String: String], integrations: [ServiceIntegration]) -> String? {
        guard let github = integrations.first(where: { $0.id == githubIntegration }),
              let key = github.effectiveKey(values: environment) else { return nil }
        return environment[key]
    }
}

/// What a Code project's shell may change and see, enforced by the runtime for the session (`Confinement` in
/// `src/shared/core/runtime/src/fs/confine.rs`): every path is resolved first (links, `..`, the cwd), then the longest root
/// containing it decides. The shell writes only its project, its own HOME and its own `/tmp` (a private scratch folder
/// bound there for the conversation), and sees nothing of the chats' home or of the folders Senko itself reads later
/// (skills, MCP servers, memory, the shared Files folder with the other projects, each chat's offloads and browser data,
/// the person's mounted folders). The rest of the system (programs, toolchains, /etc) stays readable, not writable.
/// Android twin: code/senko/CodeShellEnvironment.kt (CodeShellConfinement).
enum CodeShellConfinement {
    /// The guest path of the private scratch folder.
    static let scratch = "/tmp"
    /// Never visible: the chats' HOME, other projects' HOMEs, and everything under Senko's folders (the project, and the
    /// conversation's own attachments, are let back in below). `/var/minis` is the old name of `/var/senko`.
    static let hidden = ["/root", "/home", GuestPaths.root, "/var/minis"]
    /// Readable, never writable: the files the person attached to this conversation.
    static let readable = [GuestPaths.root + "/attachments"]

    static func confinement(projectRoot: String, home: String) -> RustRuntimeSession.Confinement {
        // The project's git configuration, hooks, info and objects/info stay read-only, and no link goes inside a .git:
        // a later host push, or the person's own git, would trust them (`protect_git` in the runtime).
        RustRuntimeSession.Confinement(writable: [projectRoot, home, scratch], readable: readable, hidden: hidden, protectGit: true)
    }

    /// The host folder bound at `/tmp` for `sessionId`'s Code shell: the app's own temporary folder, one per
    /// conversation, so files there last between its commands and no other chat sees them.
    static func scratchDirectory(sessionId: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("senko-code-scratch", isDirectory: true)
            .appendingPathComponent(sessionId, isDirectory: true)
    }
}
