import CryptoKit
import Foundation

/// A Code project's tools for its Senko chat, and its hold on `shell_execute`. The project's host (`CodeEditorHost`) lists
/// `definitions` and replaces the chat's own `file_read`, `file_write` and `file_edit` with Code's (same names, plus an
/// optional `revision`), so every file change goes through the project's engine session (`CodeFileTools`): unsaved
/// editor text is what Senko reads, each change is one undo step, and open tabs follow. `file_search` and `file_delete`
/// are Code's own. Paths are relative to the project root, or absolute under its guest root; anything else, and any write
/// under `.git/`, is refused before the engine (whose own confinement is the second check). The shell runs in a fresh
/// /bin/sh in the project root with no GitHub credentials (`ShellScope.codeProject`), after the classifier and, when it
/// finds a risk, the person's yes (`CodeApprovalBroker`). Android twin: code/senko/CodeAgentTools.kt.
@MainActor
final class CodeAgentTools {
    /// The built-in tools Code takes over.
    static let replaced: Set<String> = ["file_read", "file_write", "file_edit"]

    private(set) weak var host: CodeEditorHost?
    let broker: CodeApprovalBroker
    let settings: CodeProjectSettingsStore
    /// What the last rescan after a shell command found (Task 7's command card).
    private(set) var lastRescan: [CodeChange] = []
    #if DEBUG
    /// Tests: how many messages the host had begun when each preflight ran.
    private(set) var preflightBeginsForTests: [Int] = []
    #endif

    init(host: CodeEditorHost, clock: any Clock<Duration> = ContinuousClock(), settings: CodeProjectSettingsStore? = nil) {
        self.host = host
        broker = CodeApprovalBroker(clock: clock)
        self.settings = settings ?? .shared
    }

    var project: CodeProject? { host?.project }

    // MARK: Definitions

    /// `file_read`, `file_write` and `file_edit` in Code's shapes, then `file_search` and `file_delete`.
    static let definitions: [AgentToolDefinition] = [
        tool("file_read", "Read a file of the project as the editor has it now, unsaved changes included. Text comes with line numbers in its window header, the file's revision and its kind (text, read-only or binary); binary data gets a short hex preview.", required: ["path"], fields: [
            ("path", field(.string, "Path relative to the project root, or absolute inside it.")),
            ("offset", field(.integer, "First line, starting at 1. Ignored for tail reads. Pass the header's next_offset back here to continue a truncated read.")),
            ("lines", field(.integer, "Maximum number of lines to read; omit to use the remaining file.")),
            ("direction", field(.string, "Read from the head (default) or tail of the file.")),
            ("max_length", field(.integer, "Character budget, default 15000. Use smaller line windows when a read is truncated.")),
        ]),
        tool("file_write", "Create a file of the project, or replace or append to one, as one change the user can undo. Missing folders are created. For content above about 8 KB, write a first chunk and append the rest.", required: ["path", "content"], fields: [
            ("path", field(.string, "Path relative to the project root, or absolute inside it.")),
            ("content", field(.string, "Text to write. Split large content into smaller append calls.")),
            ("append", field(.boolean, "Append instead of replacing; default false.")),
            ("create_dirs", field(.boolean, "Create missing parent folders; they are created in any case.")),
            ("revision", field(.integer, "The revision file_read reported. If the file changed since, nothing is written and the answer is stale_revision.")),
        ]),
        tool("file_edit", "Replace old_string in a file of the project, as one change the user can undo. Read the file first and give a unique exact match, or set replace_all. An empty new_string deletes the matched text.", required: ["path", "old_string", "new_string"], fields: [
            ("path", field(.string, "Path relative to the project root, or absolute inside it.")),
            ("old_string", field(.string, "Existing text to match; include enough surrounding context to make it unique.")),
            ("new_string", field(.string, "Replacement text; use an empty string to delete the match.")),
            ("replace_all", field(.boolean, "Replace every match; default false.")),
            ("revision", field(.integer, "The revision file_read reported. If the file changed since, nothing is written and the answer is stale_revision.")),
        ]),
        tool("file_search", "Search the project's files as saved on disk (unsaved editor changes aren't searched). Ignored files (.gitignore) are skipped. Answers path:line: text lines.", required: ["pattern"], fields: [
            ("pattern", field(.string, "Text to find, or a regular expression with regex.")),
            ("regex", field(.boolean, "Treat pattern as a regular expression; default false.")),
            ("case_sensitive", field(.boolean, "Match case; default false.")),
            ("include", field(.string, "Only files matching these globs, comma-separated (for example *.swift,src/**).")),
            ("exclude", field(.string, "Skip files matching these globs, comma-separated.")),
            ("max_results", field(.integer, "Most matches to return; default 200, at most 2000.")),
        ]),
        tool("file_delete", "Move a file or folder of the project to the project's trash. The user is always asked first.", required: ["path"], fields: [
            ("path", field(.string, "Path relative to the project root, or absolute inside it.")),
        ]),
        // Phase 4 Task 10: git, GitHub and build machines. The ones that change something only make a card the user
        // taps; they answer after the tap ({"status":"done"|"declined"|"failed"|"waiting",…}).
        tool("git_status", "The project's git status: branch, commit, upstream with ahead/behind, and the staged, unstaged and conflicted files.", required: [], fields: []),
        tool("git_diff", "One file's git diff: its unstaged changes against the index, or with staged its staged changes against HEAD.", required: ["path"], fields: [
            ("path", field(.string, "Path relative to the project root, or absolute inside it.")),
            ("staged", field(.boolean, "The staged changes instead; default false.")),
        ]),
        tool("git_commit", "Propose a commit of what is staged (after staging paths, if given). The user sees the files, tree, parents, author and message on a card and commits or cancels; nothing is committed until they tap Commit.", required: ["message"], fields: [
            ("message", field(.string, "The commit message (the user may edit it).")),
            ("paths", field(.string, "Project paths to stage first, one per line (optional).")),
        ]),
        tool("git_push", "Propose pushing a branch (default: the current one) to its remote at the address the app stores. The user sees the remote, branch and commits on a card; nothing is pushed until they tap Push. Never forced.", required: [], fields: [
            ("branch", field(.string, "A local branch; default the checked-out one.")),
        ]),
        tool("github_pr_create", "Propose a GitHub pull request from the current branch, which must already be pushed. The user sees the repository, branches, title and body on a card and may edit them; nothing is created until they tap Open pull request.", required: ["title"], fields: [
            ("title", field(.string, "The pull request's title.")),
            ("body", field(.string, "Its description; default empty.")),
            ("base", field(.string, "The branch to merge into; default the repository's default branch.")),
        ]),
        tool("github_checks", "The GitHub checks of a branch (default the current one): {state, checks, failed:[{name, summary}]}. Also shows a live checks card.", required: [], fields: [
            ("ref", field(.string, "A branch name; default the checked-out one.")),
        ]),
        tool("build_machine_run", "Propose running a shell command on one of the user's build machines (the project is synced there first). The user sees the machine and the whole command and taps Run once or Don't run, every time. Answers with the exit code and the output's last lines.", required: ["command"], fields: [
            ("command", field(.string, "The command, exactly as it should run on the machine.")),
            ("machine", field(.string, "The machine's name; needed when there is more than one.")),
        ]),
        // Phase 5 Task 10: questions to a language server the person already started (read-only; nothing starts one).
        tool("lsp_diagnostics", "The problems the project's running language server reports (errors, warnings, notes), for one file or the whole project, with 1-based lines and columns. After your own edit it waits up to 5 seconds for the server to report on it (settled). If no server is running it answers needsServer: only the user can start one.", required: [], fields: [
            ("path", field(.string, "A file of the project; omit for every file the running servers report on.")),
            ("severity", AgentToolParam(type: .string, description: "The least severe to include: error, warning or info. Default: everything.", enumValues: ["error", "warning", "info"])),
        ]),
        tool("lsp_definition", "Where the symbol at a place in a file is defined, from the project's running language server: locations with 1-based line and column and the line's text. A place outside the project gives only its file name. If no server is running it answers needsServer: only the user can start one.", required: ["path", "line"], fields: [
            ("path", field(.string, "Path relative to the project root, or absolute inside it.")),
            ("line", field(.integer, "1-based line number, as file_read shows it.")),
            ("column", field(.integer, "1-based column in UTF-16 units. Give this or symbol.")),
            ("symbol", field(.string, "A name on that line; its first whole-word match is used. Give this or column.")),
        ]),
        tool("lsp_references", "Every reference to the symbol at a place in a file, from the project's running language server: locations with 1-based line and column and the line's text (at most 200). If no server is running it answers needsServer: only the user can start one.", required: ["path", "line"], fields: [
            ("path", field(.string, "Path relative to the project root, or absolute inside it.")),
            ("line", field(.integer, "1-based line number, as file_read shows it.")),
            ("column", field(.integer, "1-based column in UTF-16 units. Give this or symbol.")),
            ("symbol", field(.string, "A name on that line; its first whole-word match is used. Give this or column.")),
            ("includeDeclaration", field(.boolean, "Include the declaration itself; default true.")),
        ]),
    ]

    /// The arguments each Phase 4 tool takes: anything else (a `force`, a token, a URL) is refused before anything runs.
    static let allowedArguments: [String: Set<String>] = [
        "git_status": ["tool_title"],
        "git_diff": ["tool_title", "path", "staged"],
        "git_commit": ["tool_title", "message", "paths"],
        "git_push": ["tool_title", "branch"],
        "github_pr_create": ["tool_title", "title", "body", "base"],
        "github_checks": ["tool_title", "ref"],
        "build_machine_run": ["tool_title", "command", "machine"],
        "lsp_diagnostics": ["tool_title", "path", "severity"],
        "lsp_definition": ["tool_title", "path", "line", "column", "symbol"],
        "lsp_references": ["tool_title", "path", "line", "column", "symbol", "includeDeclaration"],
    ]

    /// What a Code chat lists while its project isn't open: the tools that aren't built-ins (`EditorDocumentCatalog`
    /// answers them with the shared "isn't open" text; the built-in file tools stay the chat's own).
    static let stubDefinitions: [AgentToolDefinition] = definitions.filter { !replaced.contains($0.name) }

    private static let names = Set(definitions.map(\.name))

    func handles(_ name: String) -> Bool { Self.names.contains(name) }

    private static func field(_ type: AgentParamType, _ description: String) -> AgentToolParam {
        AgentToolParam(type: type, description: description)
    }

    private static func tool(_ name: String, _ description: String, required: [String],
                             fields: [(String, AgentToolParam)]) -> AgentToolDefinition {
        // l10n-ok: model-only tool text.
        let all = [("tool_title", field(.string, "A short summary, about 5–10 words, in the user's language for the live tool header."))] + fields
        return AgentToolDefinition(name: name, description: description, parameters: Dictionary(uniqueKeysWithValues: all),
                                   required: ["tool_title"] + required, propertyOrdering: all.map(\.0))
    }

    // MARK: Dispatch

    /// `cardID`: the card key the host made for this call (`CodeEditorHost.beginCall`).
    func execute(name: String, argsJSON: String, cardID: String) async -> EditorHostToolResult {
        guard let host, host.session.isOpen else {
            return Self.fail("unavailable", "The project isn't open. Ask the user to open it.")
        }
        guard let args = ToolArguments(json: argsJSON) else { return Self.fail("invalid_args", "The arguments aren't a JSON object.") }
        let files = CodeFileTools(tools: self, host: host)
        switch name {
        case "file_read": return await files.read(args)
        case "file_write": return await files.write(args, cardID: cardID)
        case "file_edit": return await files.edit(args, cardID: cardID)
        case "file_search": return await files.search(args)
        case "file_delete": return await files.delete(args, cardID: cardID)
        default: break
        }
        guard let allowed = Self.allowedArguments[name] else { return Self.fail("invalid_args", "Code has no tool named \(name).") }
        if let extra = args.values.keys.sorted().first(where: { !allowed.contains($0) }) {
            return Self.fail("invalid_args", "\(name) takes no \(extra).")
        }
        let git = CodeGitTools(host: host)
        let github = CodeGitHubTools(host: host)
        switch name {
        case "git_status": return await git.status()
        case "git_diff": return await git.diff(args)
        case "git_commit": return await git.commitTool(args, key: cardID)
        case "git_push": return await git.pushTool(args, key: cardID)
        case "github_pr_create": return await github.pullRequestTool(args, key: cardID)
        case "github_checks": return await github.checksTool(args, key: cardID)
        case "build_machine_run": return await CodeRunTools(host: host).runTool(args, key: cardID)
        case "lsp_diagnostics": return await CodeLspTools(tools: self, host: host).diagnostics(args, cardID: cardID)
        case "lsp_definition": return await CodeLspTools(tools: self, host: host).definition(args, cardID: cardID)
        case "lsp_references": return await CodeLspTools(tools: self, host: host).references(args, cardID: cardID)
        default: return Self.fail("invalid_args", "Code has no tool named \(name).")
        }
    }

    /// A model-facing failure: the code first, so the model can branch on it. English: only the model reads it.
    static func fail(_ code: String, _ message: String) -> EditorHostToolResult {
        // l10n-ok: model-only tool result.
        EditorHostToolResult(text: code + ": " + message, success: false, imagePNG: nil)
    }

    // MARK: Paths

    /// `path` relative to the project root ("" is the root itself): relative already, or absolute under the guest root.
    /// Nil when it is outside the project: `..` anywhere, another absolute path (any absolute path for a folder the
    /// runtime can't see), or a NUL.
    func relative(_ path: String) -> String? {
        guard !path.contains("\0") else { return nil }
        var rest = path
        if path.hasPrefix("/") {
            let normalized = GuestPaths.normalize(path)
            guard let root = project?.guestRoot else { return nil }
            if normalized == root || normalized == root + "/" {
                rest = ""
            } else if normalized.hasPrefix(root + "/") {
                rest = String(normalized.dropFirst(root.count + 1))
            } else {
                return nil
            }
        }
        var parts: [String] = []
        for part in rest.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." { return nil }
            parts.append(String(part))
        }
        return parts.joined(separator: "/")
    }

    /// The project's folder inside the runtime when the runtime can see it: a library project whose folder is in the
    /// shared library the guest mounts (`SenkoPaths.shared/Code`). Nil for a bookmarked folder (and for a test store's
    /// library, which the guest can't see).
    var shellRoot: String? { project.flatMap(Self.runtimeRoot(of:)) }

    /// `shellRoot`'s rule for any project: the Run tab's runs on this device use it too (Phase 4 Task 9).
    static func runtimeRoot(of project: CodeProject) -> String? {
        guard let guestRoot = project.guestRoot, guestRoot.hasPrefix(CodeProject.guestLibrary) else { return nil }
        let name = String(guestRoot.dropFirst(CodeProject.guestLibrary.count))
        let library = AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("Code", isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL.path
        let root = project.hostRoot.resolvingSymlinksInPath().standardizedFileURL.path
        return root == library + "/" + name ? guestRoot : nil
    }

    // MARK: The shell

    /// `shell_execute` while the project is open: in the project root, classified first, asking when the classifier finds
    /// a risk, then a rescan so tabs and the tree see what the command changed. A folder the runtime can't see gets no
    /// shell (the preflight answers `shell_unavailable`; the file tools still work).
    func shellPolicy() -> EditorShellPolicy? {
        // No root the runtime sees: no scope at all (the preflight says why, and nothing can run).
        var scope: ShellScope?
        if let root = shellRoot, let project { scope = .codeProject(guestRoot: root, home: CodeShellEnvironment.home(for: project.id)) }
        return EditorShellPolicy(scope: scope, preflight: { [weak self] command, toolUseID in
            guard let self else { return CodeAgentTools.fail("unavailable", "The project isn't open.").text }
            return await self.preflight(command, toolUseID: toolUseID)
        }, finished: { [weak self] command, toolUseID, output, _, exitCode in
            await self?.commandFinished(command: command, toolUseID: toolUseID, output: output, exitCode: exitCode)
        })
    }

    /// Nil: the command runs. Otherwise the tool's answer, and nothing runs.
    /// `toolUseID`: the provider's; the call gets its own card key here (the command card after it reuses it).
    func preflight(_ command: String, toolUseID: String) async -> String? {
        #if DEBUG
        preflightBeginsForTests.append(host?.beginsForTests ?? -1)
        #endif
        // Every shell call the host sees gets its card key now, asking or not, so its row finds it by rank.
        let key = host?.beginCall(providerID: toolUseID, name: "shell_execute") ?? toolUseID
        guard shellRoot != nil else {
            // l10n-ok: model-only tool result.
            return "shell_unavailable: this folder is outside Senko's Linux runtime; copy it into Code to run commands. The file tools still work."
        }
        guard let host, host.session.isOpen else { return Self.fail("unavailable", "The project isn't open.").text }
        switch await CodeTrust.action(forShell: command, session: host.session) {
        case .run:
            return nil
        case .ask(let risks):
            let allowed = await ask(CodeApprovalRequest(toolUseID: toolUseID, kind: .shell(risks), detail: command, cardID: key))
            // l10n-ok: model-only tool result.
            return allowed ? nil : "authorization_denied: The user declined running this command (\(CodeTrust.describe(risks))). Don't try another way."
        }
    }

    /// After a command: the open files' folders and the tree's are read again; changed clean tabs reload. The command's
    /// card keeps what ran (as the host ran it), its exit status, the last lines of its output and the whole output.
    func commandFinished(command: String = "", toolUseID: String = "", output: String = "", exitCode: Int? = nil) async {
        if let host, !toolUseID.isEmpty {
            let key = host.currentCall(providerID: toolUseID) ?? host.beginCall(providerID: toolUseID, name: "shell_execute")
            let plain = CodePlainOutput.plain(output)
            let transcriptID = UUID().uuidString
            host.cards.saveTranscript(transcriptID, plain)
            var lines = plain.components(separatedBy: "\n")
            while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
            let card = CodeCommandCard(command: command, target: CodeCommandCard.deviceTarget, exitCode: exitCode,
                                       tail: Array(lines.suffix(CodeCommandCard.tailLines)), transcriptID: transcriptID)
            host.cards.update(key, sessionID: host.chatSessionID) { $0.command = card }
            host.endCall(providerID: toolUseID)
        }
        lastRescan = await rescan()
        if !lastRescan.isEmpty { host?.commandsChangedFiles() }
    }

    /// Asks the person (`broker`) and keeps the request and its answer on the call's card (`request.toolUseID` is the
    /// host's card key, so an answer binds to this call alone).
    func ask(_ request: CodeApprovalRequest) async -> Bool {
        let key = request.cardID ?? request.toolUseID
        host?.cards.update(key, sessionID: host?.chatSessionID) {
            $0.approval = CodeApprovalCard(request: request, decision: nil)
        }
        let allowed = await broker.request(request)
        host?.cards.update(key, sessionID: nil) { $0.approval?.decision = allowed }
        return allowed
    }

    /// Whether Senko's own changes may write `path`: a file of the project, relative already, not in `.git/`, not out of
    /// the project through a link.
    func isWritable(_ path: String) -> Bool {
        guard let host, !path.isEmpty, relative(path) == path else { return false }
        let files = CodeFileTools(tools: self, host: host)
        return !files.isGitInternal(path) && !files.leavesProject(path)
    }

    /// Accept of a waiting suggestion: its accepted card, or out of date (nothing written).
    func applySuggestion(_ suggestion: CodePendingSuggestions.Pending) async -> SuggestionOutcome {
        guard let host, host.session.isOpen else { return .outOfDate }
        if let card = await CodeFileTools(tools: self, host: host).apply(suggestion) { return .applied(card) }
        return .outOfDate
    }

    enum SuggestionOutcome {
        case applied(CodeDiffCard)
        case outOfDate
    }

    /// Saves a buffer Undo wrote (as Senko's own edits are), and lets the tab know.
    func saveAfterUndo(_ buffer: UInt64, revision: UInt64) async {
        guard let host else { return }
        let session = host.session
        if case .success(let saved) = await CodeWorkspaceModel.offMain({ try session.save(buffer: buffer, force: false) }) {
            host.workspace?.engineSaved(buffer: buffer, saved)
        }
    }

    /// The workspace's rescan (tabs and tree follow), or the engine's alone with no workspace.
    func rescan() async -> [CodeChange] {
        guard let host else { return [] }
        if let workspace = host.workspace { return await workspace.foregrounded() }
        let session = host.session
        return (try? await CodeWorkspaceModel.offMain { try session.rescan(dirs: [""]) }.get()) ?? []
    }

    // MARK: Read tokens

    /// What a `revision` the model holds stands for: a file's path and a digest of the text Senko read (or wrote) there.
    struct ReadRecord: Equatable {
        let path: String
        let digest: Data
    }

    /// The model's `revision`s: tokens that never repeat (one counter for the app's life, started from the clock, so a
    /// reopened project never hands out an old number again), each mapped to what was read. The engine's own revisions
    /// start again at 0 for every opened buffer, so they can't tell an old read from a new one for a file no tab holds.
    private(set) var reads: [UInt64: ReadRecord] = [:]
    private var readOrder: [UInt64] = []
    /// Reads kept per project; an older token is unknown, and an unknown token is stale.
    static let maxReads = 256
    private static var nextToken = UInt64(Date().timeIntervalSince1970 * 1_000) * 1_000

    /// A new token for `text` read at `path`.
    func token(path: String, text: String) -> UInt64 {
        Self.nextToken += 1
        let token = Self.nextToken
        reads[token] = ReadRecord(path: path, digest: Self.digest(text))
        readOrder.append(token)
        if readOrder.count > Self.maxReads { reads[readOrder.removeFirst()] = nil }
        return token
    }

    /// Whether `token` is a read of `path` whose text is exactly `text` now.
    func isCurrent(_ token: UInt64, path: String, text: String) -> Bool {
        guard let record = reads[token] else { return false }
        return record.path == path && record.digest == Self.digest(text)
    }

    static func digest(_ text: String) -> Data { Data(SHA256.hash(data: Data(text.utf8))) }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    // MARK: Build machines

    /// The build-machine card for `command` on `machine` (Phase 4 Task 10), and the tool's answer once the person
    /// tapped it (or the run ended first). The name is Phase 3's; by ruling (2026-11-29) nothing is remembered for build
    /// machines: every call asks, whatever `trustedBuildMachines` holds (no longer read). The run starts only from the
    /// card's own Run once (`CodeActionCards.confirm`).
    /// `key` is the card key the host minted for this call (the dispatcher's), used as it is: never looked up again by
    /// the provider's id, which may be absent.
    func requestOncePerProject(buildMachine machine: BuildMachine, command: String, key: String) async -> String {
        guard let host else { return CodeActionCards.unavailable }
        return await host.actionCards.propose(key, CodeRunTools.card(machine: machine, command: command))
    }
}
