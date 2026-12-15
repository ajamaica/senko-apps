import Foundation
import SwiftUI

/// A Code project on the shared editor chat: one per open project, made and kept by its workspace
/// (`CodeWorkspaceModel.senko`) for as long as the workspace is open, so Senko keeps working while the person is on
/// Code, Files, Git or Run. The chat holds it weakly. Its chat is the project's one chat (`DocumentRef` kind "code"),
/// shared with the chat screen through `ViewModelCache`. Android twin: code/senko/CodeEditorHost.kt.
@MainActor
final class CodeEditorHost: ChatEditorHost, EditorToolCards {
    nonisolated static let kind = "code"

    let project: CodeProject
    let session: CodeSession
    private(set) weak var workspace: CodeWorkspaceModel?
    let state = EditorPanelState()
    /// The project's chat. Set once in `init` (it needs `self` as its host).
    private(set) var chat: EditorChatSession!
    /// What the chip points at, while `state.chip` still shows its label.
    private(set) var chip: CodeContextChip?
    /// The project's tools, its shell policy and its approvals. Set once in `init` (it needs `self`).
    private(set) var agentTools: CodeAgentTools!
    /// The cards only the person's tap acts on (commit, push, pull request, build-machine run). Set once in `init`.
    private(set) var actionCards: CodeActionCards!
    /// The cards of Senko's work and the suggestions waiting (`cards.json` in the project's app data).
    let cards: CodeCardStore
    /// Senko's edits of files the person is typing in. Set once in `init` (it needs `self`).
    private(set) var pending: CodePendingSuggestions!
    /// The diff cards the current message landed, in order: what the panel's one Undo takes back.
    private(set) var messageCards: [String] = []
    /// A command of the current message changed files (the Updated row says those stay).
    private var commandsChanged = false
    /// The workspace closed: no card is drawn from here any more (the project's rows are today's).
    private(set) var isClosed = false
    /// The panel's Undo being worked out after a message (tests wait for it).
    private(set) var messageUndoCheck: Task<Void, Never>?
    #if DEBUG
    /// Tests: how each message ended.
    private(set) var outcomesForTests: [EditorMessageOutcome] = []
    private(set) var beginsForTests = 0
    /// Tests: how many Undos used the engine's own undo.
    var engineUndosForTests = 0
    #endif

    /// Hosts of open workspaces, by project: the chat list's route finds an open project's host here.
    private static var live: [CodeProjectID: WeakHost] = [:]
    private struct WeakHost { weak var host: CodeEditorHost? }

    /// `loadVM` is for tests; the app takes the scripted chat (`-codeAskFake`) or the cache.
    /// `cardsFolder`: the project's app-data folder, where `cards.json` lives; nil keeps cards in memory only.
    init(project: CodeProject, session: CodeSession, workspace: CodeWorkspaceModel?,
         loadVM: ((DocumentRef) async -> AIChatViewModel)? = nil, cardsFolder: URL? = nil) {
        self.project = project
        self.session = session
        self.workspace = workspace
        cards = CodeCardStore(folder: cardsFolder)
        let ref = project.documentRef
        if let load = loadVM ?? CodeAskLaunch.loadVM() {
            chat = EditorChatSession(ref: ref, host: self, loadVM: load)
        } else {
            chat = EditorChatSession(ref: ref, host: self)
        }
        agentTools = CodeAgentTools(host: self)
        actionCards = CodeActionCards(host: self)
        pending = CodePendingSuggestions(host: self)
        state.onRemoveChip = { [weak self] in self?.setChip(nil) }
        state.onUndo = { [weak self] in Task { await self?.undoMessage() } }
        // The cards of a chat that was deleted go: the project's chat is its newest session.
        Task { [weak self] in
            let newest = await ChatStore.shared.newestSession(for: ref)?.id
            self?.cards.prune(keeping: newest)
        }
        refreshContextLine()
        Self.live = Self.live.filter { $0.value.host != nil }
        Self.live[project.id] = WeakHost(host: self)
    }

    /// The open workspace's host for `id`, if any.
    static func live(_ id: CodeProjectID) -> CodeEditorHost? { live[id]?.host }

    /// The workspace closed: the chat lets go (a running turn ends as a Stop) and the chat list no longer finds this host.
    /// Has every row with a card measured again: the chat came back (while it was away the rows drew plain tool rows).
    func remeasureCards() {
        let rows = Set(cards.records.values.filter { !$0.isEmpty }.compactMap(\.providerID))
        for row in rows { NotificationCenter.default.post(name: .editorToolCardChanged, object: row) }
    }

    func workspaceClosed() {
        isClosed = true
        for model in checks.values { model.stop() }
        checks = [:]
        // An approval still waiting is a no: nothing runs after the project closes.
        agentTools.broker.denyAll()
        actionCards.runEnded()
        chat.close()
        if Self.live[project.id]?.host === self { Self.live[project.id] = nil }
    }

    // MARK: ChatEditorHost

    var documentRef: DocumentRef { project.documentRef }
    /// `file_read`, `file_write` and `file_edit` in Code's shapes (they replace the chat's own), `file_search` and
    /// `file_delete`.
    var tools: [AgentToolDefinition] { CodeAgentTools.definitions }
    var replacesBuiltInTools: Set<String> { CodeAgentTools.replaced }
    var shellPolicy: EditorShellPolicy? { agentTools.shellPolicy() }
    /// One call at a time, so a command the classifier read is the command that runs.
    var runsToolsOneAtATime: Bool { true }
    var promptSection: String { CodePrompt.section(project: project, shellAvailable: agentTools.shellRoot != nil) }

    func contextNote() async -> String {
        // The chip line only while the panel still shows that chip (it stays as it was sent while a message runs).
        let shown = chip.flatMap { chip in state.chip?.label == chip.label ? chip : nil }
        var note = CodeContext.note(project: project, workspace: workspace, chip: shown, pending: pending.all.count)
        // l10n-ok: model-only text. What the person did with Senko's cards after its last run ended.
        let later = actionCards.noteLines
        if !later.isEmpty { note += "\nSince your last message:\n" + later.map { "- " + $0 }.joined(separator: "\n") }
        return note
    }

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        guard agentTools.handles(name) else {
            // l10n-ok: model-only tool result.
            return EditorHostToolResult(text: "Code has no tool named \(name).", success: false, imagePNG: nil)
        }
        let key = beginCall(providerID: EditorToolCall.id ?? UUID().uuidString, name: name)
        return await agentTools.execute(name: name, argsJSON: argumentsJSON, cardID: key)
    }

    /// A new message's changes start: only its Undo is offered from now on (the panel's Undo is per message).
    func beginMessage() {
        #if DEBUG
        beginsForTests += 1
        #endif
        messageUndoCheck?.cancel()
        actionCards.beginMessage()
        messageCards = []
        commandsChanged = false
        state.undo = .none
        state.updatedNote = nil
    }

    /// The chat let go (the panel closed, the app went to the background): an approval still waiting is a no, run or
    /// not.
    func chatDetached() {
        agentTools.broker.denyAll()
        actionCards.runEnded()
    }

    /// However the message ended (done, Stop, an error, a limit, the chat letting go): nothing still waits for an
    /// answer, Senko is no longer editing, and the panel's Undo says whether the message's changes can be taken back.
    func endMessage(_ outcome: EditorMessageOutcome) {
        // Nothing of an ended message still waits for an answer; Senko's cards stay for the person.
        agentTools.broker.denyAll()
        actionCards.runEnded()
        if state.senkoEditing { state.senkoEditing = false }
        refreshMessageUndo()
        #if DEBUG
        outcomesForTests.append(outcome)
        #endif
    }

    // MARK: Cards

    /// The project's chat session now (cards are tagged with it).
    var chatSessionID: String? { chat.vm?.sessionId }

    /// The card key of the call running now for each provider id (calls run one at a time).
    private var calls: [String: String] = [:]

    /// A call the host is about to run: its own card key, whatever the provider's id (which can repeat across turns).
    func beginCall(providerID: String, name: String) -> String {
        let key = cards.mint(providerID: providerID, family: EditorToolCardLookup.family(toolName: name), sessionID: chatSessionID)
        calls[providerID] = key
        return key
    }

    /// The running call's card key for `providerID`, if it began here.
    func currentCall(providerID: String) -> String? { calls[providerID] }

    func endCall(providerID: String) { calls[providerID] = nil }

    /// The record a transcript row draws: the call with the row's id and family, at the row's rank.
    func cardRecord(for block: AssistantBlock, in messages: [ChatMessage]) -> CodeCardRecord? {
        guard let id = block.toolUseId else { return nil }
        let (family, rank) = EditorToolCardLookup.rank(of: block, in: messages)
        return cards.key(provider: id, family: family, rank: rank).flatMap { cards.record($0) }
    }

    /// Senko's edit landed: its card, and it joins the message's Undo. Senko is editing (for the panel only; typing is
    /// never paused).
    func landed(_ toolUseID: String, card: CodeDiffCard, live: CodeCardStore.LiveEdit) {
        cards.update(toolUseID, sessionID: chatSessionID) { $0.diff = card }
        cards.setLive(toolUseID, live)
        if !messageCards.contains(toolUseID) { messageCards.append(toolUseID) }
        if !state.senkoEditing { state.senkoEditing = true }
    }

    /// A command of this message changed files.
    func commandsChangedFiles() { commandsChanged = true }

    /// Works out the panel's Undo for the latest message's cards.
    func refreshMessageUndo() {
        messageUndoCheck?.cancel()
        let ids = messageCards
        messageUndoCheck = Task { [weak self] in
            guard let self else { return }
            let undo = await CodeMessageUndo.check(ids, host: self)
            guard !Task.isCancelled, ids == self.messageCards else { return }
            self.state.undo = undo
            self.state.updatedNote = undo != .none && self.commandsChanged ? AppLocalized("Changes made by commands stay") : nil
        }
    }

    /// The panel's Undo: every file of the latest message, or none.
    func undoMessage() async {
        // Single-shot: a second tap while it runs does nothing.
        guard cards.begin(Self.messageUndoKey) else { return }
        defer { cards.end(Self.messageUndoKey) }
        guard state.undo == .available else { return }
        let ids = messageCards
        switch await CodeMessageUndo.undo(ids, host: self) {
        case .success:
            state.undo = .none
            state.updatedNote = nil
        case .failure:
            state.undo = .unavailable(CodeMessageUndo.unavailableReason)
        }
    }

    /// A diff card's own Undo (also on older messages).
    /// Single-shot per card: a second tap (or the panel's Undo) while it runs does nothing, and an Undone card stays so.
    func undoCard(_ key: String) async {
        guard let card = cards.record(key)?.diff, card.undoable, cards.begin(key) else { return }
        defer { cards.end(key) }
        if case .failure(let refusal) = await CodeSenkoUndo.undo(card, toolUseID: key, host: self),
           cards.record(key)?.diff?.state != .undone {
            cards.update(key, sessionID: nil) {
                $0.diff?.state = .undoRefused
                $0.diff?.refusal = refusal
            }
        }
        if messageCards.contains(key) { refreshMessageUndo() }
    }

    static let messageUndoKey = "message-undo"

    /// Keep: the card is marked reviewed; nothing else changes.
    func keepCard(_ toolUseID: String) {
        cards.update(toolUseID, sessionID: nil) { if $0.diff?.state == .applied { $0.diff?.state = .kept } }
    }

    /// Open in Code (at the first change) or Edit (the editor takes the keyboard there).
    func openCard(_ toolUseID: String, edit: Bool) async {
        guard let workspace, let card = cards.record(toolUseID)?.diff, agentTools.isWritable(card.path) else { return }
        await workspace.show(card.path, selection: CodeSel(caret: CodePos(line: card.firstLine, col: 0)))
        workspace.showCode(focus: edit)
    }

    /// The person's Allow or Deny for `request`, the one its card shows; ignored unless that is the request waiting.
    func answer(_ request: CodeApprovalRequest, allow: Bool) {
        agentTools.broker.answer(request, allow: allow)
    }

    // MARK: EditorToolCards

    func card(toolUseID: String, family: String, rank: Int) -> AnyView? {
        guard !isClosed, session.isOpen else { return nil }
        #if DEBUG
        if let fixture = CodeCardFixtures.record(for: toolUseID) {
            return AnyView(CodeCardsView(host: self, cardID: toolUseID, fixture: fixture))
        }
        #endif
        guard let key = cards.key(provider: toolUseID, family: family, rank: rank), cards.record(key)?.isEmpty == false else { return nil }
        return AnyView(CodeCardsView(host: self, cardID: key))
    }

    // MARK: Language-server start cards (Phase 5 Task 10)

    /// The start cards Senko's questions raised, by the call's card key: made when the call found no running server,
    /// or made again `restored` (inert until Check again) for a card read back from an earlier launch.
    private(set) var serverCards: [String: CodeServerStartCard] = [:]

    enum ServerCardRaised { case raised, alreadyWaiting, notSetUp }

    /// A question of Senko's needs `row`'s server, which isn't running: its start card goes on the call's row (`key`,
    /// the host's own). Nothing is planned or started here: the card waits for the person to open it. One waiting card
    /// per server at a time; with no build machine chosen for `language`, the row only says where to choose one.
    func raiseServerCard(_ key: String, row: CodeLspServerRow, language: String) -> ServerCardRaised {
        let waiting = serverCards.values.contains { card in
            guard card.server == row.server else { return false }
            switch card.phase {
            case .idle, .planning, .ready, .starting, .refused: return true
            case .started, .restored, .declined: return false
            }
        }
        if waiting { return .alreadyWaiting }
        guard let service = workspace?.language, let machine = service.machine(forLanguage: language),
              let card = service.startCard(forLanguage: language, id: key) else {
            cards.update(key, sessionID: chatSessionID) {
                $0.serverStart = CodeServerStartRecord(server: row.server, serverName: row.displayName, language: language, machine: nil)
            }
            return .notSetUp
        }
        serverCards[key] = card
        cards.update(key, sessionID: chatSessionID) {
            $0.serverStart = CodeServerStartRecord(server: row.server, serverName: row.displayName, language: language, machine: machine.id)
        }
        return .raised
    }

    /// Row `key`'s start card: the one this launch made, else one made again from its record, `restored` (nothing on it
    /// acts until the person's Check again plans it anew). Nil with no machine (removed, or none chosen).
    func serverStartCard(_ key: String) -> CodeServerStartCard? {
        if let card = serverCards[key] { return card }
        guard let record = cards.record(key)?.serverStart, let id = record.machine, let service = workspace?.language,
              let machine = service.machines.first(where: { $0.id == id }) else { return nil }
        let card = CodeServerStartCard(service: service, purpose: .start, server: record.server, serverName: record.serverName,
                                       machine: machine, language: record.language, id: key, restored: true)
        serverCards[key] = card
        return card
    }

    #if DEBUG
    /// Tests: as after a relaunch, the card of `key` is no longer this launch's.
    func forgetServerCardForTests(_ key: String) { serverCards[key] = nil }
    #endif

    // MARK: Approvals on screen

    /// Approval cards (by card key) whose row is on screen now: the Senko tab shows the banner for a waiting request
    /// whose card isn't (the person scrolled up).
    private(set) var approvalsOnScreen: Set<String> = []
    /// Bumped when `approvalsOnScreen` changes, for views that follow it.
    let approvalScreen = CodeApprovalScreen()

    func approvalCard(_ key: String, onScreen: Bool) {
        if onScreen { approvalsOnScreen.insert(key) } else { approvalsOnScreen.remove(key) }
        if approvalScreen.shown != approvalsOnScreen { approvalScreen.shown = approvalsOnScreen }
    }

    /// The waiting card `key`'s command block sits at `place` in the transcript (Allow waits until it was read whole).
    func approvalCommand(_ key: String, at place: CodeOnScreen) { approvalScreen.command(key, at: place) }

    /// The banner's Review: the waiting card comes into view again, its top first (the list first goes to the bottom,
    /// where the newest card's row is, so the row exists).
    func revealApproval() {
        guard let request = agentTools.broker.current else { return }
        approvalScreen.revealed.remove(request.cardID ?? request.toolUseID)
        chat.vm?.forceScrollToBottom.send()
    }

    #if DEBUG
    /// Tests: tools on an injected clock (the approval timeout) and settings store.
    func useAgentToolsForTests(clock: any Clock<Duration>, settings: CodeProjectSettingsStore? = nil) {
        agentTools = CodeAgentTools(host: self, clock: clock, settings: settings)
        actionCards = CodeActionCards(host: self, clock: clock)
    }
    #endif

    /// The project's settings, from the same file the Git and Run tabs read (`<appData>/<id>/senko.json`): the remotes
    /// and commit author the git cards use. Without a cards folder (tests), the tools' store.
    var projectSettings: CodeProjectSettingsStore {
        #if DEBUG
        if let settingsForTests { return settingsForTests }
        #endif
        if let folder = cards.folder { return CodeProjectSettingsStore(root: folder.deletingLastPathComponent()) }
        return agentTools.settings
    }
    #if DEBUG
    var settingsForTests: CodeProjectSettingsStore?
    #endif

    // MARK: Cards' ways out

    /// Open in Run on a command card: the Run tab, showing that command and where it ran (nothing runs).
    func openInRun(_ card: CodeCommandCard) {
        guard let workspace, let run = workspace.run else { return }
        let target: CodeRunCommand.Target = card.target == CodeCommandCard.deviceTarget
            ? .device : UUID(uuidString: card.target).map(CodeRunCommand.Target.machine) ?? .device
        run.reveal(CodeRunCommand(label: "", command: card.command, target: target))
        workspace.phoneTab = .run
    }

    /// Push on a made commit's card: the Git tab, where the person pushes.
    func showGit() {
        workspace?.phoneTab = .git
    }

    /// The pull-request sheet's model for the checked-out branch's github.com remote (the Git tab's), or nil.
    func pullRequestModel() -> CodePullRequestModel? {
        guard let git = workspace?.git, let target = git.pullRequestTarget else { return nil }
        let bases = git.branches.filter { !$0.remote && $0.name != target.head }.map(\.name)
        return CodePullRequestModel(client: actionCards.github(), owner: target.owner, repo: target.repo, head: target.head,
                                    bases: bases, title: git.history.first?.summary ?? "")
    }

    // MARK: The panel

    /// ⌘K and "Ask Senko" in the editor's edit menu: the active tab's selection becomes the chip, and a caret clears a
    /// chip left from before (the current file is always in the note, never a chip). Senko comes into view. While a
    /// message runs the chip stays as it was sent.
    func askAboutSelection() {
        guard let workspace else { return }
        if chat.vm?.isProcessing != true { setChip(CodeContext.selection(in: workspace)) }
        workspace.showSenko()
    }

    // MARK: Checks

    /// The live checks of each checks card that has a GitHub repository, by card key; polled while the card shows
    /// (`CodeChecksCardView`), stopped when the workspace closes.
    private var checks: [String: CodeChecksModel] = [:]

    /// The live checks of the card `key`: made on first ask; nil without a GitHub repository, with the project closed,
    /// or with Code off.
    func checksModel(_ key: String, card: CodeChecksCard) -> CodeChecksModel? {
        guard CodeFeature.isEnabled, !isClosed, card.ownerAndRepo != nil, GitHubNames.isBranch(card.branch) else { return nil }
        if let model = checks[key] { return model }
        let model = CodeChecksModel(source: actionCards.github())
        checks[key] = model
        return model
    }

    /// Fix this on a failed check run: the check goes on the panel's chip, its failure text (the run's summary,
    /// annotations and the log's end, `GitHubClient.failureContext`) into the next request's note only, and
    /// "Fix the failing check <name>." goes in the composer. Nothing is sent: the person sends it (Phase 4 Task 10
    /// ruling: Fix only sets the chip). While a message runs only the composer text is set. The saved message holds the "About:" line, never the failure text. The failure text is the repository's
    /// and GitHub's, as untrusted as a file's contents: plain text, fenced in the note.
    func fixCheck(_ run: GitHubCheckRun, card: CodeChecksCard) async {
        guard !isClosed, let target = card.ownerAndRepo else { return }
        let context = (try? await actionCards.github().failureContext(owner: target.owner, repo: target.repo, run: run)) ?? ""
        guard !isClosed else { return }
        workspace?.showSenko()
        if chat.vm == nil { await chat.open() }
        guard let vm = chat.vm else { return }
        if vm.isProcessing {
            // The chip stays as the running message sent it; the request goes in the composer for later.
            vm.inputText = Self.fixMessage(Self.checkLabel(run.name))
            return
        }
        // Only the chip and the composer: the person reads it and sends it (the failure text is the repository's).
        prepareFix(check: run.name, context: context)
        vm.inputText = Self.fixMessage(Self.checkLabel(run.name))
    }

    /// Puts the check on the chip, its failure text kept for the note, and gives the message to send.
    @discardableResult
    func prepareFix(check name: String, context: String) -> String {
        let label = Self.checkLabel(name)
        setChip(CodeContextChip(kind: .check, path: nil, range: nil, text: context, label: label))
        return EditorChatSend.outgoingText(Self.fixMessage(label), chip: state.chip)
    }

    /// A check's name as one line of plain text: hidden characters escaped, no line breaks, at most 80 characters.
    static func checkLabel(_ name: String) -> String {
        let line = CodeVisibleText.plain(name).components(separatedBy: .newlines).joined(separator: " ")
        return line.count > 80 ? String(line.prefix(80)) + "…" : line
    }

    static func fixMessage(_ label: String) -> String { AppLocalized("Fix the failing check \(label).") }

    /// Problems' "Ask Senko to fix": the diagnostic goes on the panel's chip (its message reaches the next request's note
    /// only, fenced as the language server's data) and Senko comes into view. Nothing is sent. While a message runs the
    /// chip stays as it was sent.
    func askToFix(_ diagnostic: CodeDiagnostic) {
        guard let workspace else { return }
        if chat.vm?.isProcessing != true {
            let line = Int(diagnostic.start.line) + 1
            setChip(CodeContextChip(kind: .diagnostic, path: diagnostic.path, range: line...line, text: diagnostic.message,
                                    label: Self.diagnosticLabel(diagnostic.severity, line: line),
                                    column: Int(diagnostic.start.col) + 1, severity: diagnostic.severity.rawValue))
        }
        workspace.showSenko()
    }

    /// The first, worst diagnostic on 1-based `line` of `path` (the workspace's `CodeDiagnosticsSource`), on the chip.
    func askToFix(path: String, line: Int) {
        guard let source: CodeDiagnosticsSource = workspace?.diagnostics, let diagnostic = source.diagnostic(at: path, line: line) else { return }
        askToFix(diagnostic)
    }

    /// The chip's label: Senko's own words and a line number, never the server's text.
    static func diagnosticLabel(_ severity: CodeDiagnostic.Severity, line: Int) -> String {
        switch severity {
        case .error: AppLocalized("Error on line \(line)")
        case .warning: AppLocalized("Warning on line \(line)")
        case .info, .hint: AppLocalized("Note on line \(line)")
        }
    }

    /// Puts `chip` on the panel's chip (nil clears it).
    func setChip(_ chip: CodeContextChip?) {
        self.chip = chip
        let shown = chip.map { EditorPanelChip(label: $0.label) }
        if state.chip != shown { state.chip = shown }
    }

    /// The line under the panel's title: "<file name> · line <n>", or the project's name with no file open.
    func refreshContextLine() {
        let line: String
        if let tab = workspace?.active {
            let number = Int(tab.selections.first?.head.line ?? 0) + 1
            line = AppLocalized("\(tab.name) · line \(number)")
        } else {
            line = project.title
        }
        if state.contextLine != line { state.contextLine = line }
    }
}
