import Foundation

private let logger = AppLogger(category: "AIChatVM")

/// How an editor holds a chat.
enum EditorAttachMode: Equatable {
    /// The chat lives inside the editor: it belongs to the editor's document and
    /// leaves the session list, Live Activity and notifications to the editor.
    /// A detach stops its run.
    case embedded
    /// The editor only lends its tools, prompt section and note to a normal
    /// chat (a chat-opened browser). The chat keeps its own `documentRef`, Live
    /// Activity, notifications and `activeSessionId`, and a detach leaves its run going.
    case toolsOnly
}

/// The editor attached to a chat, and the agent runs in progress. Kept in a
/// holder so the view model's extensions can change it while `editorHost`
/// stays read-only to callers.
@MainActor
final class EditorHostState {
    weak var host: ChatEditorHost?
    /// How `host` was last attached; kept after a detach so a repeated detach
    /// of a tools-only attach still never stops the run. Callers read
    /// `editorAttachMode`, which is nil once the host is gone.
    var mode: EditorAttachMode = .embedded
    /// Runs that haven't reached their epilogue yet. A Stop marks each of them.
    var liveRuns: [EditorRun] = []
}

/// One agent run's editor state, owned by that `runAgentLoop` call and found
/// through the task-local `current`, so overlapping runs (a Stop doesn't wait
/// for the old run's epilogue) never end each other's message. Mirrors
/// Android's `EditorRunState`.
@MainActor
final class EditorRun {
    @TaskLocal static var current: EditorRun?
    /// The host `beginMessage()` was called on in this run. Held strongly so
    /// the run's end reaches it even after a detach.
    var messageHost: ChatEditorHost?
    /// A user Stop (or a detach) happened while this run was live.
    var stoppedByUser = false
    /// A tools-only host detached while this run was live: its tools stay
    /// offered for the rest of the run, and a call answers the kind's closed
    /// text (the browser's `refusals.closed`) instead of "Unknown tool". Goes
    /// with the run, so the next run has none of them.
    var detachedTools: DetachedEditorTools?
}

/// What a tools-only detach leaves the run that was live: the host's tool
/// definitions and the closed answer of its kind (`EditorDocumentCatalog`).
struct DetachedEditorTools {
    let tools: [AgentToolDefinition]
    let stubText: String
}

// MARK: - Editor host

extension AIChatViewModel {
    static let editorStubText = "The document isn't open. Ask the user to open it to make changes."

    var editorHost: ChatEditorHost? { editorHostState.host }
    /// How the current editor is attached; nil when none is.
    var editorAttachMode: EditorAttachMode? { editorHost == nil ? nil : editorHostState.mode }
    /// Only an `.embedded` attach makes the chat the editor's: a tools-only one stays a normal chat.
    var isEmbedded: Bool { editorHost != nil && editorAttachMode == .embedded }

    /// Hands this chat to an open editor: its tools, prompt section and
    /// per-request note join every request from now on. `.embedded` also makes
    /// the chat the document's; `.toolsOnly` leaves it a normal chat.
    func attach(_ host: ChatEditorHost, mode: EditorAttachMode = .embedded) {
        // A Code conversation never takes a lent (tools-only) host: its tools, prompt section and page note are not the
        // project's. Refused here, whoever calls, by what is known without waiting (its stored kind or a project command).
        if mode == .toolsOnly, isCodeConversationNow {
            logger.warning("[EditorHost] attach refused: a tools-only host on a Code conversation")
            return
        }
        editorHostState.host = host
        editorHostState.mode = mode
        switch mode {
        case .embedded:
            if let loaded = documentRef, loaded != host.documentRef {
                logger.warning("[EditorHost] attach: host document \(host.documentRef.kind)/\(host.documentRef.id) differs from the chat's \(loaded.kind)/\(loaded.id)")
            }
            documentRef = host.documentRef
            if !Self.embeddedViewModels.contains(where: { $0.vm === self }) { Self.embeddedViewModels.append(WeakEmbedded(self)) }
        case .toolsOnly:
            // Not the editor's chat: it isn't shown by the editor in the session's place.
            Self.embeddedViewModels.removeAll { $0.vm === self }
        }
        // A conversation that owns its shell is known as one from now on (host tools, the terminal's typed commands).
        if conversationOwnsShell, let sessionId { ShellScopeRegistry.markOwned(sessionId) }
        logger.info("[EditorHost] attach kind=\(host.documentRef.kind) mode=\(String(describing: mode)) session=\(self.sessionId ?? "nil")")
        // What was queued when the editor went away (`detach`) goes now, with the editor there.
        if mode == .embedded { resumeQueueIfIdle() }
    }

    /// The editor is going away. Embedded: a running turn is stopped first, so
    /// it ends as a Stop, and `documentRef` stays (the chat still belongs to
    /// it). Tools-only: the run keeps going as a normal chat turn; its editor
    /// tools get the stub from now on.
    func detach() {
        logger.info("[EditorHost] detach mode=\(String(describing: self.editorAttachMode)) processing=\(self.isProcessing) session=\(self.sessionId ?? "nil")")
        // Whatever the host waits on for this chat ends first (an approval with no run going included).
        editorHost?.chatDetached()
        // The last attach's mode, read even if the weak host is already gone.
        if editorHostState.mode == .toolsOnly {
            // A reply already streaming may still call the host's tools: they
            // stay offered for the live runs and answer as closed, without
            // giving the chat a document.
            if let host = editorHostState.host, !editorHostState.liveRuns.isEmpty {
                let detached = DetachedEditorTools(
                    tools: host.tools,
                    stubText: EditorDocumentCatalog.stubText(forKind: host.documentRef.kind) ?? Self.editorStubText)
                editorHostState.liveRuns.forEach { $0.detachedTools = detached }
            }
            editorHostState.host = nil
            Self.embeddedViewModels.removeAll { $0.vm === self }
            return
        }
        // Queued prompts stay queued: running them now would start a run
        // without the editor. They go when the chat is next attached (`attach`).
        if isProcessing { cancel(resumingQueue: false) }
        editorHostState.host = nil
        Self.embeddedViewModels.removeAll { $0.vm === self }
        // A draft nobody sent from has nothing to keep.
        if sessionId == nil, !isProcessing { ViewModelCache.shared.releaseDocumentDraft(self) }
    }

    /// Every name `performInvocation` handles itself. An editor tool with one
    /// of these names would never reach the host, so it is not offered.
    static let builtInToolNames: Set<String> = [
        "shell_execute", "file_read", "file_write", "file_edit",
        "memory_write", "memory_get", "browser_use", "read_image",
    ]
    private static var loggedCollisions: Set<String> = []

    /// The only built-in tools a host may take over (`ChatEditorHost.replacesBuiltInTools`).
    static let replaceableBuiltInToolNames: Set<String> = ["file_read", "file_write", "file_edit"]
    private static var loggedBadReplacements: Set<String> = []

    /// The built-in names the attached host takes over: its `replacesBuiltInTools`, keeping only replaceable names. A host
    /// naming any other built-in is a programming error, logged and ignored.
    var replacedBuiltInToolNames: Set<String> {
        guard let host = editorHost else { return [] }
        let asked = host.replacesBuiltInTools
        for name in asked.subtracting(Self.replaceableBuiltInToolNames) where Self.loggedBadReplacements.insert(name).inserted {
            logger.error("[EditorHost] ignored replacesBuiltInTools '\(name)': only file_read, file_write and file_edit can be replaced")
        }
        return asked.intersection(Self.replaceableBuiltInToolNames)
    }

    /// Whether a call to `name` goes to the attached host in place of the built-in tool. Compact mode doesn't matter: a
    /// replaced file tool never runs on the chat's own file path while the host is attached.
    func replacedBuiltIn(_ name: String) -> Bool { replacedBuiltInToolNames.contains(name) }

    // l10n-ok: model-only tool result.
    static let noShellText = "shell_unavailable: this conversation belongs to a Code project that isn't open, so it has no shell. Ask the user to open the project in Code, or use the file tools once it is open."

    // l10n-ok: model-only tool result.
    static let noFileToolsText = "unavailable: this conversation belongs to a Code project that isn't open, so it has no file tools. Ask the user to open the project in Code."

    // l10n-ok: model-only tool result.
    static func codeToolUnavailableText(_ name: String) -> String {
        "unavailable: \(name) isn't available in a Code project's conversation. Use the project's file tools and its shell; tell the user what you need instead."
    }

    /// A conversation that owns its shell (Code) as far as is known without waiting: by its stored document kind (the
    /// `code` kind with Code's flag off too), or marked by a project command.
    var isCodeConversationNow: Bool {
        conversationOwnsShell || sessionId.map(ShellScopeRegistry.isOwned) == true
    }

    /// Whether this chat's text views gate their links (ChatTextLinks, `chatLinksGated`), answered without waiting and
    /// failing closed: a Code conversation, and a stored chat whose kind isn't known yet (its row not read since launch,
    /// or the read failed), are gated; a draft (no row; a Code draft carries its document) and a chat whose row was
    /// read with another kind are not (`noteStoredKind`).
    var linksGated: Bool {
        if isCodeConversationNow { return true }
        guard let sessionId else { return false }
        return ShellScopeRegistry.known(sessionId) != false
    }

    /// What the chat learned of its stored kind from its own row (read on load, or written on creation).
    func noteStoredKind(_ sessionId: String) {
        if conversationOwnsShell { ShellScopeRegistry.markOwned(sessionId) } else { ShellScopeRegistry.noteOrdinary(sessionId) }
    }

    /// The same, asking the chat store when nothing is known yet; a store error counts as Code (fail closed).
    func isCodeConversation() async -> Bool {
        if isCodeConversationNow { return true }
        guard let sessionId else { return false }
        return await ShellScopeRegistry.owns(sessionId)
    }

    /// The only tools a Code conversation has, offered and run alike: the project's own tools (the attached host's, or
    /// its kind's stubs while it isn't open, which answer that it isn't open), the built-in file tools the host takes
    /// over, and the shell while the host has one. Everything else built in (`browser_use`, the memory tools,
    /// `read_image`, and the chat's own file tools with no host) is never offered, and answers `unavailable`: each would
    /// reach what the Code shell's runtime walls off (other chats, memory, the person's web sessions, the device).
    func codeConversationAllows(_ name: String, offering: Bool) -> Bool {
        // A host lent tools-only (a chat-opened browser's Ask Senko) is never the project's: none of its tools, and
        // nothing it would take over, reach a Code conversation. The shell still answers by the conversation's own scope.
        if editorAttachMode == .toolsOnly { return name == "shell_execute" && !offering }
        if replacedBuiltIn(name) { return true }
        if name == "shell_execute" { return offering ? editorHost?.shellPolicy?.scope != nil : true }
        return !Self.builtInToolNames.contains(name) && editorToolNames.contains(name)
    }

    /// Whether this conversation's shell belongs to its document (Code), by the document kind it is stored with,
    /// whether or not the editor is attached now.
    var conversationOwnsShell: Bool {
        guard let kind = documentRef?.kind ?? editorHost?.documentRef.kind else { return false }
        return EditorDocumentCatalog.ownsShell(kind)
    }

    /// Where this conversation's commands run, whoever runs them (the shell tool, card actions, probes): the attached
    /// host's policy scope, the chat's own shell for an ordinary chat, or nil (no shell) for a conversation that owns its
    /// shell and has no host, or whose host has none.
    func conversationShellScope() -> ShellScope? {
        if let policy = editorHost?.shellPolicy { return policy.scope }
        return conversationOwnsShell ? nil : .chat
    }

    /// Apple's compact prompt keeps only a few built-in tools, so the editor
    /// surface (tools and prompt section) is left out there.
    private var editorSurfaceHidden: Bool {
        AppleAI.usesCompactPrompt((resolveCurrentEntry()?.model ?? selectedModel).id)
    }

    /// The tools a tools-only host left this run when it detached mid-run;
    /// nil outside such a run. The task's own run when there is one, so an
    /// overlapping newer run never inherits them.
    var detachedEditorTools: DetachedEditorTools? {
        if let run = EditorRun.current { return run.detachedTools }
        return editorHostState.liveRuns.last { $0.detachedTools != nil }?.detachedTools
    }

    /// The host's tools; else, for the rest of a run a tools-only host
    /// detached from, that host's tools; else the document kind's stubs when
    /// the chat belongs to a document that isn't open. Names taken by built-in
    /// tools are dropped, except the ones the host replaces.
    func editorTools() -> [AgentToolDefinition] {
        guard !editorSurfaceHidden else { return [] }
        let tools: [AgentToolDefinition]
        if let host = editorHost {
            tools = host.tools
        } else if let detached = detachedEditorTools {
            tools = detached.tools
        } else if let ref = documentRef {
            tools = EditorDocumentCatalog.stubTools(for: ref.kind)
        } else {
            return []
        }
        let builtIns = Self.builtInToolNames.subtracting(replacedBuiltInToolNames)
        return tools.filter { tool in
            guard builtIns.contains(tool.name) else { return true }
            if Self.loggedCollisions.insert(tool.name).inserted {
                logger.warning("[EditorHost] dropped editor tool '\(tool.name)': the name belongs to a built-in tool")
            }
            return false
        }
    }

    var editorToolNames: Set<String> { Set(editorTools().map(\.name)) }

    func editorPromptFragment() -> String? {
        guard !editorSurfaceHidden else { return nil }
        if let host = editorHost { return host.promptSection.isEmpty ? nil : host.promptSection }
        guard let ref = documentRef else { return nil }
        return "This chat belongs to the \(ref.kind) \"\(ref.name)\", which isn't open right now. You can't change it until the user opens it."
    }

    /// What a request sends: the effective history with the editor's note
    /// on the latest user message. Never stored.
    func requestHistory() async -> [AgentMessage] {
        await withEditorNote { self.effectiveAgentHistory() }
    }

    /// The history `build` makes, with the attached editor's current note.
    /// The note is awaited first, so the history is read after the suspension.
    func withEditorNote(_ build: () -> [AgentMessage]) async -> [AgentMessage] {
        // Compact mode hides the editor surface; the note goes with it.
        guard let host = editorHost, !editorSurfaceHidden else { return build() }
        let browser = host.documentRef == BrowserEditorHost.documentRef
        var note = browser && checkoutHold ? "" : await host.contextNote()
        // Checked again: the tap may have come while the note was read.
        if browser, checkoutHold { note = CheckoutHold.resumed }
        return EditorContextNote.apply(note: note, to: build())
    }

    /// Runs an editor tool call: on the host when attached (opening the
    /// message on it first); a tool a tools-only host left this run answers
    /// its kind's closed text; else the "isn't open" stub.
    func runEditorTool(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        guard let host = editorHost else {
            if let detached = detachedEditorTools, detached.tools.contains(where: { $0.name == name }) {
                return EditorHostToolResult(text: detached.stubText, success: false, imagePNG: nil)
            }
            let text = EditorDocumentCatalog.stubText(forTool: name) ?? Self.editorStubText
            return EditorHostToolResult(text: text, success: false, imagePNG: nil)
        }
        openEditorMessage(on: host)
        guard name == BrowserAsk.toolName else { return await host.handle(name: name, argumentsJSON: argumentsJSON) }
        if checkoutHold { return EditorHostToolResult(text: CheckoutHold.notRun, success: false, imagePNG: nil) }
        let watch = CheckoutWatch(browserTabPool)
        let result = await host.handle(name: name, argumentsJSON: argumentsJSON)
        guard watch.covered else { return result }
        return EditorHostToolResult(text: CheckoutHold.leftOut, success: result.success, imagePNG: nil)
    }

    /// Opens the current run's message on `host` before its first host step (a tool call, or a shell policy's
    /// preflight), so `beginMessage` and `endMessage` always pair.
    func openEditorMessage(on host: ChatEditorHost) {
        if let run = EditorRun.current {
            if run.messageHost == nil {
                run.messageHost = host
                host.beginMessage()
            }
        } else {
            logger.warning("[EditorHost] tool call outside an agent run; beginMessage skipped")
        }
    }

    /// A new run, live until `endEditorRun`; a Stop meanwhile marks it.
    func beginEditorRun() -> EditorRun {
        let run = EditorRun()
        editorHostState.liveRuns.append(run)
        return run
    }

    func endEditorRun(_ run: EditorRun) {
        editorHostState.liveRuns.removeAll { $0 === run }
    }

    /// A Stop: every run still live ends as stopped.
    func markEditorRunsStopped() {
        editorHostState.liveRuns.forEach { $0.stoppedByUser = true }
    }

    /// Run epilogue: closes `run`'s message on the host it was begun on, if any.
    func finishEditorMessage(_ run: EditorRun, _ outcome: EditorMessageOutcome) {
        guard let host = run.messageHost else { return }
        run.messageHost = nil
        logger.info("[EditorHost] endMessage outcome=\(String(describing: outcome)) session=\(self.sessionId ?? "nil")")
        host.endMessage(outcome)
    }
}
