import Foundation

/// The language-server screens' words: the status chip, the server sheet and the start card. Names from the person's
/// machines and server text go through `CodeVisibleText.plain` before they are put in a sentence; server product names
/// are shown as they are (never translated). Android twin: code/ui/CodeServerMessages.kt.
@MainActor
enum CodeServerMessages {
    /// The chip's line and symbol for a language's status.
    static func chip(_ status: CodeServerStatus) -> (text: String, symbol: String) {
        switch status {
        case .noServer: return (AppLocalized("No language server"), "circle.dashed")
        case .notSetUp(let server): return (join(server, AppLocalized("Not set up")), "bolt.horizontal.circle")
        case .notStarted(let server, let machine): return (join(server, plain(machine), AppLocalized("Not started")), "pause.circle")
        case .running(let server, let machine, let state): return (join(server, plain(machine), self.state(state)), symbol(state))
        case .stopped(let server, let machine, _, _):
            return (join(server, plain(machine), AppLocalized("Stopped (language server)")), "stop.circle")
        }
    }

    /// One state, as the chip and the sheet name it.
    static func state(_ state: CodeLspState) -> String {
        switch state {
        case .starting: return AppLocalized("Starting…")
        case .ready: return AppLocalized("Ready (language server)")
        case .indexing(_, let percent?):
            return AppLocalized("Indexing \((Double(percent) / 100).formatted(.percent.precision(.fractionLength(0))))")
        case .indexing: return AppLocalized("Indexing")
        case .restarting: return AppLocalized("Restarting…")
        case .stopped: return AppLocalized("Stopped (language server)")
        }
    }

    static func symbol(_ state: CodeLspState) -> String {
        switch state {
        case .starting, .restarting: "arrow.triangle.2.circlepath"
        case .ready: "checkmark.circle"
        case .indexing: "hourglass"
        case .stopped: "stop.circle"
        }
    }

    /// Why a client stopped, in the person's words (nil when it needs none: the project closing).
    static func stopped(_ stop: CodeLspStop, host: CodeLanguageService.HostStop?, machine: String) -> String {
        let name = plain(machine)
        switch host {
        case .closed: return AppLocalized("Stopped when the project closed.")
        case .background: return AppLocalized("Stopped while Senko was in the background.")
        case .hostKeys: return AppLocalized("Stopped because a build machine’s key was trusted or forgotten.")
        case .machineChanged: return AppLocalized("Stopped because its build machine was changed or removed.")
        case nil: break
        }
        switch stop.kind {
        case "user": return AppLocalized("You stopped it.")
        case "restartLimit": return AppLocalized("It kept crashing, so it was stopped. Check the log, then start it again.")
        case "flood": return AppLocalized("It sent more than Senko can take, so it was stopped.")
        case "notInstalled": return AppLocalized("It isn’t installed on \(name).")
        case "protocol": return AppLocalized("It sent something Senko couldn’t read, so it was stopped.")
        case "initializeFailed": return AppLocalized("It didn’t finish starting.")
        case "machineUnreachable":
            switch stop.code {
            case "network": return AppLocalized("The connection to \(name) was lost.")
            case "hostKeyChanged", "hostKeyUnknown": return AppLocalized("The key of \(name) changed or isn’t trusted.")
            case "auth": return AppLocalized("\(name) stopped accepting this device’s key.")
            case "badPath": return AppLocalized("The login PATH on \(name) now has an entry that would find programs in the project.")
            case "noServer": return AppLocalized("The server program is no longer on \(name).")
            case "stale": return AppLocalized("What would run on \(name) changed.")
            default: return AppLocalized("\(name) couldn’t be reached.")
            }
        default: return AppLocalized("It quit.")
        }
    }

    /// The start card's plain warning, above What can run.
    static func warning(server: String, machine: String, purpose: CodeServerStartCard.Purpose) -> String {
        let name = plain(machine)
        switch purpose {
        case .start:
            return AppLocalized("This runs \(server) on \(name) with your account there, in a copy of this project. The command is fixed, but the project’s own files decide what it then runs. Your saved changes reach the machine only when you start or sync.")
        case .syncRestart:
            return AppLocalized("Senko’s and your saved changes are copied to \(name) now, then \(server) starts again with this command. The project’s own files decide what it then runs, with your account there.")
        }
    }

    /// What can run: the facts the plan named (unknown codes left out), then the hook note.
    static func facts(_ codes: [String], restartLimit: Int = 3) -> [String] {
        codes.compactMap { fact($0, restartLimit: restartLimit) }
            + [AppLocalized("Per-folder shell hooks (direnv, mise activate) don’t apply: the server gets your login PATH.")]
    }

    static func fact(_ code: String, restartLimit: Int = 3) -> String? {
        switch code {
        case "syncsProject": AppLocalized("The project folder is copied to the machine first.")
        case "runsWithYourAccount": AppLocalized("It runs as your user on that machine.")
        case "mayRunProjectCode": AppLocalized("It may run the project’s build files and the tools they name.")
        case "projectFilesChooseWhatRuns":
            AppLocalized("The command is fixed, but the project’s toolchain files, plugins, wrappers and build definitions, and your shell startup files there, decide what it runs.")
        case "restartsAfterCrash": AppLocalized("If it crashes, it starts again with the same command, up to \(restartLimit) times, without asking.")
        case "rustToolchainFile": AppLocalized("A rust-toolchain file in the project picks the Rust toolchain, which may be downloaded and run.")
        case "cargoConfig": AppLocalized(".cargo/config.toml in the project can set wrappers and environment for Cargo.")
        case "buildScriptsOff": AppLocalized("Build scripts, proc macros and check on save are turned off for rust-analyzer.")
        case "projectTypescript": AppLocalized("The project’s own TypeScript in node_modules is used.")
        case "tsconfigPlugins": AppLocalized("Plugins listed in tsconfig.json load from node_modules.")
        case "projectInterpreter": AppLocalized("The Python interpreter or virtual environment the project names is run.")
        case "xcodeSelection": AppLocalized("The Xcode selected on the machine decides which tools run.")
        case "packageManifest": AppLocalized("Package.swift is project code, and its package plugins may run.")
        case "buildServer": AppLocalized("A buildServer.json in the project names a program that runs.")
        case "gradleOrMaven": AppLocalized("Gradle or Maven projects are imported: the wrapper, the build scripts and their plugins run.")
        case "goToolchain": AppLocalized("go.mod can ask for another Go toolchain, which may be downloaded and run.")
        case "compileCommands": AppLocalized("compile_commands.json and .clangd name the compiler and flags it uses.")
        default: nil
        }
    }

    /// A refused plan or start, in plain words.
    static func refusal(_ refusal: CodeServerRefusal, server: String, serverName: String, machine: String) -> String {
        let name = plain(machine)
        switch refusal {
        case .noServer:
            let programs = (CodeServerPrograms.names[server] ?? [serverName]).joined(separator: " / ")
            return AppLocalized("\(programs) isn’t installed on \(name), or its login PATH doesn’t reach it. Install it there, then check again.")
        case .badPath(let entry):
            switch entry {
            case "empty":
                return AppLocalized("The login PATH on \(name) has an empty entry, which would find programs in the project. Remove it in your shell profile on that machine, then check again.")
            case "relative":
                return AppLocalized("The login PATH on \(name) has a relative entry (like . or a literal ~/bin), which would find programs in the project. Change it to a full path in your shell profile on that machine, then check again.")
            case "project":
                return AppLocalized("The login PATH on \(name) has an entry inside the work folder, which would find programs in the project. Remove it in your shell profile on that machine, then check again.")
            case "unreadable":
                return AppLocalized("Senko couldn’t read the login PATH on \(name): it is too long or has unusual characters. Fix it in your shell profile on that machine, then check again.")
            default:
                return AppLocalized("The folder this project is copied to on \(name) has a name the server can’t use. Pick another work folder in Build machines.")
            }
        case .hostKeyUnknown: return AppLocalized("\(name) isn’t trusted yet. Check its key before anything connects.")
        case .hostKeyChanged: return AppLocalized("The key of \(name) changed, so Senko didn’t connect. Check it before anything connects.")
        case .starting: return AppLocalized("Another server of this project is starting. Try again when it has started.")
        case .busy: return AppLocalized("This project is already being copied to \(name). Try again in a moment.")
        case .limit:
            return AppLocalized("Too many servers run for this project, or the command is too long for the machine. Stop another server, or shorten the login PATH there.")
        case .notConfigured: return AppLocalized("Code isn’t ready to connect yet. Try again in a moment.")
        case .network: return AppLocalized("Couldn’t reach \(name). Check that it’s on and accepts SSH connections, then check again.")
        case .auth: return AppLocalized("\(name) didn’t accept this device’s key. Add the key on the machine from Build machines.")
        case .notMirror:
            return AppLocalized("The folder Code copies this project to on \(name) holds other files. Pick another work folder in Build machines, or empty that folder. Nothing ran.")
        case .conflict(let paths):
            let list = paths.prefix(5).map(CodeVisibleText.plain).joined(separator: ", ")
            return AppLocalized("Your own files on \(name) are in the way of the copy: \(list). Nothing ran.")
        case .invalid: return AppLocalized("\(name) refused the server’s command.")
        case .machineChanged: return AppLocalized("This build machine was changed or removed since the card was made. Nothing started.")
        case .other: return AppLocalized("The server couldn’t start. Check again.")
        }
    }

    private static func plain(_ text: String) -> String { CodeVisibleText.plain(text) }

    /// Parts of a chip line, in order (`·` is the same in every language).
    private static func join(_ parts: String...) -> String {
        parts.joined(separator: " · ") // l10n-ok: a separator, not a word
    }
}

/// The programs each catalogue row starts (src/shared/core/code/engine's catalogue), named on a `noServer` card so the
/// person knows what to install on the machine. Senko installs nothing.
enum CodeServerPrograms {
    static let names: [String: [String]] = [ // l10n-ok: program names
        "typescript": ["typescript-language-server"],
        "pyright": ["pyright-langserver"],
        "rust-analyzer": ["rust-analyzer"],
        "sourcekit-lsp": ["sourcekit-lsp"],
        "kotlin": ["kotlin-lsp", "kotlin-language-server"],
        "clangd": ["clangd"],
        "gopls": ["gopls"],
        "jdtls": ["jdtls"],
    ]
}
