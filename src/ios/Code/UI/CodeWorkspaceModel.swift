import SwiftUI
import os

/// What a close is waiting on while unsaved edits are asked about.
enum CodeCloseRequest: Equatable {
    case project
    case tab(CodeTab.ID)
}

/// The workspace's modes (Files, Code, Git, Run), in the tool strip's order. `senko` is no mode: Senko's panel is
/// `CodeWorkspaceModel.senkoOpen`, and the case is what older states saved and the wide middle column's Senko tab. On wide
/// windows Files and Senko have panes of their own and the middle column shows Code, Git or Run (`CodeLayout.middle`).
enum CodePhoneTab: String, CaseIterable {
    case files, code, senko, git, run
}

/// The answer to "unsaved changes" when closing.
enum CodeUnsavedChoice {
    /// Writes the buffer over the file (save with force); a failed save keeps everything open.
    case saveMine
    /// Closes without saving; the file on disk stays as it is.
    case discard
    case cancel
}

/// One open project's editor: its tabs and their buffers, autosave, and what the editor shows (one per project
/// window). It holds the project (`CodeCoordinator.open`) from `load` to `close`, and closes every buffer it opened
/// before letting go, so the coordinator can close the project when nobody needs it, except buffers whose edits
/// couldn't be saved on a close nobody answered (`close`). Typing runs synchronously: `CodeTextView.onCommand` →
/// `SE_COMMAND` on the session → the cache and the view. Opening, saving, rescanning and in-file find run off the main
/// thread (senko_code.h, "Threads"), and their answers are checked against the tab when they come back. Android twin:
/// code/ui/CodeWorkspaceModel.kt.
@MainActor @Observable
final class CodeWorkspaceModel {
    let project: CodeRecent
    var tabSet = CodeTabs()
    var tabs: [CodeTab] { tabSet.open }
    var activeTab: CodeTab.ID? { tabSet.active }
    /// The Files tree (the phone's Files tab).
    let tree = CodeFileTreeModel()
    /// The project's name now: a rename in the Project menu shows at once.
    var title: String
    /// The mode shown, or under Senko's panel; never `.senko` (kept with the project's state). `choose` changes it.
    private(set) var phoneTab: CodePhoneTab = .code
    /// Senko's panel is open: over the mode on phones, and the middle column's Senko tab where wide has no room for its
    /// column (kept with the project's state). A new project opens on it.
    var senkoOpen = true
    /// A mode was chosen (`CodeCommands` leaves the phone's Search for it).
    @ObservationIgnored var onChoose: () -> Void = {}
    /// Senko's chat is running a message (the Ask button's ring while the panel is away).
    private(set) var askWorking = false
    @ObservationIgnored private var askWatch: EditorAskWatch?
    /// Delete or Remove from recents, chosen in the Project menu and done once the project is let go (`finishLeaving`).
    var removal: CodeRemoval?
    /// Counts the names the Project menu's field couldn't give: it shows the real one again.
    var renamesRefused = 0
    /// The Project menu gave the project a name, which its folder takes once it is let go (`finishLeaving`).
    var renamed = false
    /// The project's folder on this device, once it is open.
    private(set) var root: URL?
    /// How many files the project has, for the Project menu's Info (`countFiles`); nil until counted.
    var fileCount: Int?
    @ObservationIgnored var countingFiles = false
    /// New file, New folder, Rename, Move and Delete, as Files asks about them.
    let filePrompts = CodeFilePrompts()
    /// Wide pane widths and Files hidden (kept with the project's state).
    var panes = CodePanes()
    /// The layout the window has now (`CodeWorkspaceView` sets it); not kept.
    var layout: CodeLayoutMode = .phone
    /// Wide, with no room for the Senko column: Senko is a tab of the middle column.
    var senkoInMiddle = false
    /// The current branch (`.git/HEAD`), nil outside a Git repository.
    private(set) var gitBranch: String?
    /// Files the saved tabs had that couldn't be opened again (gone, unreadable, refused by the engine): their tabs were
    /// dropped (shown once, until dismissed).
    var droppedAtRestore: [String] = []
    /// Later phases' panes (Phase 4 Git and Run); empty states for now. Senko's pane is the project chat (`senko`).
    var gitPane = CodePaneSlot.placeholder
    var runPane = CodePaneSlot.placeholder
    /// The project's Senko chat (Phase 3): made when `load` opens the project, attached at once and for as long as the
    /// workspace is open, whichever tab shows. Nil while loading, after a failed load and while `CodeFeature` is off.
    private(set) var senko: CodeEditorHost?
    /// The Git tab's model (Phase 4): made when `load` opens the project, while `CodeFeature` is on.
    private(set) var git: CodeGitModel?
    /// The Run tab's model (Phase 4 Task 9): made with the Git tab's, while `CodeFeature` is on. A run outlives the
    /// tab's view; closing the project stops it.
    private(set) var run: CodeRunController?
    /// The project's language servers and the device's fallback (Phase 5): made with the Git tab's model, while
    /// `CodeFeature` is on. Nothing in it plans or starts a server without the person's tap on a start card.
    private(set) var language: CodeLanguageService?
    /// Word completion's list, while it shows (`wordCompletionAfter`).
    var words: CodeWordSuggestions?
    /// A running server's completion list, while it shows (`CodeIntelligence.swift`).
    var completion: CodeCompletionShown?
    /// A running server's signature help, while it shows.
    var signature: CodeSignatureShown?
    /// The hover card, while it shows (the keyboard bar's Info key, a pointer resting on the text).
    var hover: CodeHoverShown?
    /// The open files' diagnostics (empty with no server running).
    let diagnostics = CodeDiagnosticsModel()
    /// Wide layouts: Problems open under the editor (in the terminal slot).
    var problemsOpen = false
    /// Back and forward through the places definitions took the person, this window's (Phase 5 Task 7b).
    var navigation = CodeNavigationHistory()
    /// The locations panel (several definitions, or references), while it shows.
    var locations: CodeLocationsShown?
    /// A file outside the project, read-only (`CodePeekTab`): never a project tab, never saved, never seen by Senko.
    var peek: CodePeekTab?
    /// The peek's tab is the one shown (the editor's tab stays the active project tab underneath).
    var peekShown = false
    /// A quiet line over the editor: a command that needs a running server, or found nothing (never an error).
    var intelligenceNotice: CodeIntelligenceNotice?
    /// The rename sheet's state, while it shows (Task 8b).
    var renaming: CodeRenameModel?
    /// The code actions sheet's state, while it shows (Task 9b).
    var codeActions: CodeActionsModel?
    /// A format request is under way (one at a time).
    @ObservationIgnored var formatting = false
    /// The gutter's lightbulb for the caret's line, while it shows (`CodeLightbulb.swift`).
    var lightbulb: CodeLightbulb? {
        didSet { if lightbulb != oldValue { syncLightbulbView() } }
    }
    @ObservationIgnored var lightbulbTask: Task<Void, Never>?
    @ObservationIgnored var lightbulbAsked: CodeLightbulb?
    @ObservationIgnored var navigationTask: Task<Void, Never>?
    /// A Back or Forward is opening its file (one at a time).
    @ObservationIgnored var travelling = false
    @ObservationIgnored var peekTask: Task<Void, Never>?
    @ObservationIgnored var completionTask: Task<Void, Never>?
    /// The shown list's refilter for the typing, running off the main thread (one at a time; the newest wins).
    @ObservationIgnored var completionRefilter: Task<Void, Never>?
    /// Numbers each server list shown, so a late refilter never lands on a newer list.
    @ObservationIgnored var completionLists = 0
    @ObservationIgnored var signatureTask: Task<Void, Never>?
    @ObservationIgnored var hoverTask: Task<Void, Never>?
    /// A debounced diagnostics read waiting (`refreshDiagnosticsSoon`).
    @ObservationIgnored var diagnosticsTask: Task<Void, Never>?
    /// Bumped when diagnostics are cleared (no server): a read still running lands on nothing.
    @ObservationIgnored var diagnosticsGeneration = 0
    /// A whole-project diagnostics read runs (one at a time), and whether one more must follow it.
    @ObservationIgnored var diagnosticsReading = false
    @ObservationIgnored var diagnosticsAgain = false
    /// An accepted row waiting for its resolve (`CodePendingAccept`).
    @ObservationIgnored var pendingAccept: CodePendingAccept?
    /// A typed command is being shown: its caret move doesn't close the server's list (the typing decides).
    @ObservationIgnored var showingCommand = false
    private(set) var loading = true
    /// A failure to show in an alert (opening a file, a command the engine refused).
    var error: String?
    /// A close held back because a tab still has unsaved edits after autosave (changed on disk, or its save failed).
    private(set) var unsaved: CodeCloseRequest?
    /// Recently opened files, newest first: quick open lists them first when its field is empty. Observed, so a change
    /// to it alone is saved with the state.
    var recentFiles: [String] = []

    /// The active tab's notice.
    var notice: CodeNotice? { active?.notice }
    var active: CodeTab? { activeTab.flatMap { id in tabs.first { $0.id == id } } }
    /// False for a binary file (an empty state instead) and with no file open.
    var showsEditor: Bool { !peekShown && (active.map { $0.kind != .binary } ?? false) }
    /// The editor pane is on screen: always on wide while the middle column shows Code, on the phone in the Code mode with
    /// Senko's panel closed.
    var editorOnScreen: Bool {
        layout == .wide ? middleTab(senkoInMiddle: senkoInMiddle) == .code : phoneTab == .code && !senkoOpen
    }

    /// Senko's panel is on screen: on wide its column always is, where it fits.
    var senkoOnScreen: Bool { senkoOpen || (layout == .wide && !senkoInMiddle) }

    /// What the wide middle column shows.
    func middleTab(senkoInMiddle: Bool) -> CodePhoneTab {
        CodeLayout.middle(for: senkoInMiddle && senkoOpen ? .senko : phoneTab, senkoInMiddle: senkoInMiddle)
    }

    /// Shows `mode`, which closes Senko's panel. `.senko` (the wide middle column's tab) opens it instead.
    func choose(_ mode: CodePhoneTab) {
        if mode == .senko {
            senkoOpen = true
        } else {
            phoneTab = mode
            senkoOpen = false
        }
        onChoose()
    }

    @ObservationIgnored private(set) var session: CodeSession?
    @ObservationIgnored let coordinator: CodeCoordinator
    @ObservationIgnored var caches: [CodeTab.ID: CodeLineCache] = [:]
    @ObservationIgnored weak var view: CodeTextView?
    /// The editor takes the keyboard when it next connects (Edit on a card, from another tab).
    @ObservationIgnored var focusOnConnect = false
    /// The active file's lines Senko's waiting changes apply to (`refreshPendingOutline`).
    @ObservationIgnored private(set) var pendingOutline: [Range<Int>] = []
    @ObservationIgnored private var outlineTask: Task<Void, Never>?
    /// Word completion's ask in flight (debounced).
    @ObservationIgnored var wordTask: Task<Void, Never>?
    /// The insert of a chosen word: it asks for no words itself.
    @ObservationIgnored var acceptingWord = false
    #if DEBUG
    /// Tests: the language service's engine side (default: the session's).
    @ObservationIgnored var languageBackendForTests: ((CodeSession) -> CodeLspBackend)?
    /// Tests: an engine refusal every save answers instead of its own (the engine's `linkInPath` comes only from a link
    /// made between its check and its write, which a test can't time from here).
    @ObservationIgnored var saveAnswerForTests: Error?
    /// Tests: the build machines the language service sees (default: the app's store).
    @ObservationIgnored var languageMachinesForTests: (@MainActor () -> [BuildMachine])?
    #endif
    #if DEBUG
    /// Tests: whether each outline read ran on the main thread.
    @ObservationIgnored var outlineReadsForTests: [Bool] = []
    #endif
    /// Writes the state on every change (`CodeStateSaver`), once the saved tabs are back.
    @ObservationIgnored private(set) var saver: CodeStateSaver!
    @ObservationIgnored var held = false
    /// `load` runs once (SwiftUI can start a view's task again before the first one returns).
    @ObservationIgnored var started = false
    @ObservationIgnored private(set) var closed = false
    @ObservationIgnored var leftForeground = false
    @ObservationIgnored let log = Logger(subsystem: "com.usesenko.app", category: "code.editor")
    /// Quick open's answers, newest query only (`findFiles`).
    @ObservationIgnored var findGeneration = 0
    /// Saves 2 s after the last command; flushed on background, tab close and project close.
    @ObservationIgnored private(set) var autosave: CodeAutosave!
    /// Files made again, empty, only so their tab can offer recovered edits (Discard moves them back to the trash).
    @ObservationIgnored var recreatedForRecovery: Set<String> = []
    /// Recovered tabs whose edits the engine kept for a file deleted on disk (Keep mine writes the file again).
    @ObservationIgnored var keptForDeletedFile: Set<String> = []
    /// Opens in flight, by tab: a restored tab's file is read on its first activation.
    @ObservationIgnored var opening: [CodeTab.ID: Task<Void, Never>] = [:]
    /// The Senko chat's latest `open()` (the first one, or one after the background closed it).
    @ObservationIgnored private(set) var senkoOpening: Task<Void, Never>?
    /// Where the Senko chat's view model comes from: nil for the app's (`CodeAskLaunch`, the cache); tests set it.
    @ObservationIgnored var senkoLoadVM: ((DocumentRef) async -> AIChatViewModel)?
    #if DEBUG
    /// Tests: runs once `load` has opened the project and restored the tabs, before the state is watched.
    @ObservationIgnored var loadPausedForTests: (@MainActor () async -> Void)?
    /// Tests: `load` fails with this once the project is open and Senko attached (a failure after `attachSenko`).
    @ObservationIgnored var loadFailureForTests: Error?
    /// Tests: runs before each reload a rescan decided on (`absorb`), after the earlier reloads' waits.
    @ObservationIgnored var absorbWillReopenForTests: (@MainActor (CodeTab.ID) async -> Void)?
    /// The perf gate (`CodeGateFixture`) types through the text view itself.
    var gateTextView: CodeTextView? { view }
    #endif

    init(project: CodeRecent, coordinator: CodeCoordinator = .shared, autosaveDelay: Duration = .seconds(2),
         stateDelay: Duration = .milliseconds(500)) {
        self.project = project
        title = project.title
        self.coordinator = coordinator
        autosave = CodeAutosave(delay: autosaveDelay) { [weak self] in try await self?.saveDirty() }
        saver = CodeStateSaver(delay: stateDelay) { [weak self] in self?.snapshot() ?? CodeProjectState() } write: {
            [coordinator, id = project.id] state in try await coordinator.saveState(state, for: id)
        }
    }

    // MARK: Lifecycle

    /// Holds the project and brings back the tabs it had: only the active one's file is read now, the others on their
    /// first activation. Edits recovered from a close that couldn't save them are offered on their tabs.
    func load() async {
        guard !started, !closed else { return }
        started = true
        defer { loading = false }
        error = nil
        // A workspace of this project still closing (an old library's teardown) finishes first: its final flush and state
        // are what this one loads, and its buffer closes can't reach this one's.
        await CodeProjectClosings.wait(project.id)
        do {
            let (session, state) = try await coordinator.open(project.id)
            held = true
            guard !closed else { return await release() }
            self.session = session
            root = await coordinator.root(project.id)
            await attachSenko(session)
            guard !closed else { return }
            if CodeFeature.isEnabled {
                let settings = CodeProjectSettingsStore(root: coordinator.appDataFolder(project.id).deletingLastPathComponent())
                git = CodeGitModel(session: session, workspace: self, settings: settings)
                // The Run tab's runs on this device need the project's folder in the runtime (none for an opened folder).
                let hostRoot = await coordinator.root(project.id)
                let guestRoot = hostRoot.flatMap { CodeAgentTools.runtimeRoot(of: CodeProject(recent: project, hostRoot: $0)) }
                guard !closed else { return }
                #if DEBUG
                await CodeRunFixtures.seedIfAsked(root: hostRoot)
                #endif
                run = CodeRunController(project: project.id, title: project.title, session: session, guestRoot: guestRoot,
                                        settings: settings, save: { [weak self] in try await self?.saveNow() })
                var backend: CodeLspBackend = CodeSessionLspBackend(session: session)
                #if DEBUG
                if let make = languageBackendForTests { backend = make(session) }
                #endif
                // The catalogue only (no network): no machine is asked anything until the person opens a start card.
                var machines: @MainActor () -> [BuildMachine] = { BuildMachineStore.shared.machines }
                #if DEBUG
                if let given = languageMachinesForTests { machines = given }
                #endif
                let language = CodeLanguageService(project: project.id, title: project.title, backend: backend, settings: settings,
                                                   machines: machines)
                self.language = language
                // A diagnostics event, or a server started or stopped: the open files' diagnostics are read again.
                language.onDiagnosticsChanged = { [weak self] in self?.refreshDiagnostics() }
                await language.loadServers()
                guard !closed else { return }
            }
            recentFiles = state.recentFiles
            tree.list = { [weak session] folder in
                guard let session else { throw CodeFailure.notOpen }
                return try session.listDir(folder)
            }
            tree.load(expanded: state.expandedFolders)
            // The tree's folders are recorded now, so the next foreground reports what changed in them.
            let folders = [""] + Array(tree.expanded)
            _ = await Self.offMain { try session.rescan(dirs: folders) }
            let active = state.activeTab.flatMap { state.tabs.indices.contains($0) ? state.tabs[$0].path : nil }
            var restored = Array(state.tabs.prefix(Self.maxRestoredTabs))
            // A saved tab whose file is gone is dropped now, with the notice (its folder listed once, off the main thread);
            // a file that is there is read on the tab's first activation.
            let parents = Set(restored.map { ($0.path as NSString).deletingLastPathComponent })
            let present = await Self.offMain {
                Set(parents.flatMap { folder in ((try? session.listDir(folder)) ?? []).filter { !$0.dir }.map(\.path) })
            }
            // A missing file with a recovery copy comes back through `offerRecoveries`, not as dropped.
            let copies = Set(await coordinator.recoveries(in: project.id).keys)
            if case .success(let present) = present {
                droppedAtRestore += restored.map(\.path).filter { !present.contains($0) && !copies.contains($0) }
                restored.removeAll { !present.contains($0.path) }
            }
            for saved in restored where !tabs.contains(where: { $0.path == saved.path }) {
                let before = tabSet.active
                guard let id = tabSet.open(saved.path, preview: false), let index = tabSet.index(of: id) else { continue }
                tabSet.active = before
                tabSet[index].selections = saved.selections
                tabSet[index].scrollLine = saved.scrollLine
            }
            tabSet.restoreUse(Dictionary(restored.compactMap { tab in tab.lastUsed.map { (tab.path, $0) } },
                                         uniquingKeysWith: { first, _ in first }))
            if let path = active ?? tabs.first?.path, let tab = tabs.first(where: { $0.path == path }) {
                activate(tab.id)
                await opening[tab.id]?.value
            }
            await offerRecoveries()
            phoneTab = CodeStateSaver.phoneTab(state)
            senkoOpen = CodeStateSaver.senkoOpen(state)
            // A chat-list row asked for this project: it opens on Senko.
            if CodeEditorDocuments.takeStartTab(project.id) != nil { senkoOpen = true }
            panes = CodeStateSaver.panes(state)
            #if DEBUG
            await loadPausedForTests?()
            if let failure = loadFailureForTests { throw failure }
            #endif
            gitBranch = await coordinator.gitBranch(project.id)
            // A close that came during the load stopped the saver: it stays stopped.
            guard !closed else { return }
            saver.start(saved: state)
            // Once the workspace is up: one discarded walk of the project at low priority, so the first quick open and
            // search read folders the file system has seen.
            Task.detached(priority: .background) { _ = try? session.findFiles("", limit: 1) }
        } catch {
            self.error = CodeFailure.message(for: error)
            // A load that failed after Senko attached lets the chat go: there is no workspace for it to work in, and the
            // foreground doesn't attach it again.
            senkoOpening?.cancel()
            senko?.workspaceClosed()
            senko = nil
        }
    }

    /// ✕: saves what is pending, then closes, unless a tab is still dirty (a file changed on disk, a save that failed):
    /// then nothing closes and `unsaved` asks. True when the project closed.
    func requestClose() async -> Bool {
        guard !closed else { return true }
        view?.discardMarkedText()
        keepViewState()
        try? await autosave.flush()
        if tabs.contains(where: \.dirty) {
            unsaved = .project
            return false
        }
        await close(answered: true)
        return true
    }

    /// The answer to `unsaved`. True when the held-back close went ahead.
    func resolveUnsaved(_ choice: CodeUnsavedChoice) async -> Bool {
        guard let request = unsaved else { return false }
        unsaved = nil
        switch choice {
        case .cancel:
            removal = nil
            return false
        case .saveMine:
            guard let session else { return false }
            for id in tabs.map(\.id) {
                guard let tab = tabSet.index(of: id).map({ tabs[$0] }), tab.dirty, covers(request, tab) else { continue }
                _ = await save(id, session: session, force: true)
            }
            // A save that failed again keeps everything open, with its banner.
            if tabs.contains(where: { $0.dirty && covers(request, $0) }) {
                removal = nil
                return false
            }
        case .discard:
            // Only the edits the dialog was about: another tab's recovered edits still wait for their own answer.
            for tab in tabs where tab.dirty && covers(request, tab) && tab.notice != .recovered { removeRecovery(tab.path) }
        }
        switch request {
        case .project: await close(answered: true)
        case .tab(let id): await removeTab(id)
        }
        return true
    }

    /// The unsaved-changes dialog went away without an answer (a tap outside its popover): the same as Cancel, so
    /// commands run again and the next ✕ asks again.
    func unsavedDismissed() {
        guard unsaved != nil else { return }
        unsaved = nil
        removal = nil
    }

    func covers(_ request: CodeCloseRequest, _ tab: CodeTab) -> Bool {
        if case .tab(let id) = request { return tab.id == id }
        return true
    }

    /// Records the tabs, closes the buffers and lets the project go. Idempotent. A close nobody answered (the
    /// library's cover torn down: App Lock, Production closed) keeps every buffer whose edits couldn't be saved open in
    /// the engine, so the next workspace of the project takes them back (`load`), and writes a recovery copy of each in
    /// app data for a process that dies first. Through ✕ or the unsaved-changes dialog, the person already chose.
    func close() async { await close(answered: false) }

    func close(answered: Bool) async {
        guard !closed else { return }
        closed = true
        // Nothing more is typed in from here: the view takes no keys while the last saves run.
        view?.readOnly = true
        CodeProjectClosings.begin(project.id)
        defer { CodeProjectClosings.end(project.id) }
        // The Git tab's job stops with the project.
        git?.close()
        // A run on this device stops and a build machine's job is cancelled with the project.
        run?.close()
        // Its language servers stop, and a plan or start under way comes to nothing.
        language?.close()
        dismissPopups()
        diagnosticsTask?.cancel()
        // A peek's text goes with the project; nothing of it is kept.
        closeIntelligence()
        askWatch = nil
        askWorking = false
        // The chat lets go first: a running turn ends as a Stop before the buffers close.
        senkoOpening?.cancel()
        senko?.workspaceClosed()
        view?.discardMarkedText()
        keepViewState()
        for task in opening.values { await task.value }
        try? await autosave.flush()
        if !answered { await writeRecoveries(tabs.filter { $0.dirty && $0.buffer != 0 }) }
        await saver.stop()
        // The cards' last changes (the approvals the close denied included) are written before the project goes.
        await senko?.cards.flush()
        if let session {
            for tab in tabs where tab.buffer != 0 && (answered || !tab.dirty) { try? session.close(buffer: tab.buffer) }
        }
        caches = [:]
        await release()
    }

    /// Makes the project's host and attaches its chat at once (not when the panel first shows), so Senko works
    /// while another tab is on screen. One host per project: one workspace per project (`CodeLiveWorkspaces`).
    func attachSenko(_ session: CodeSession) async {
        guard CodeFeature.isEnabled, senko == nil, let root = await coordinator.root(project.id), !closed else { return }
        let host = CodeEditorHost(project: CodeProject(recent: project, hostRoot: root), session: session, workspace: self,
                                  loadVM: senkoLoadVM, cardsFolder: coordinator.appDataFolder(project.id))
        senko = host
        askWatch = EditorAskWatch(session: host.chat, working: { [weak self] in self?.askWorking = $0 }, closed: {})
        senkoOpening = Task { await host.chat.open() }
    }

    /// The Git tab switched branches (or committed): the title's branch follows.
    func gitBranchChanged(_ branch: String?) {
        if gitBranch != branch { gitBranch = branch }
    }

    func release() async {
        guard held else { return }
        held = false
        try? await coordinator.close(project.id)
    }

    /// The window's scene phase: leaving the foreground flushes autosave, records the tabs and keeps a recovery copy of
    /// every tab whose edits couldn't be saved; coming back checks the open files on disk.
    func scenePhaseChanged(_ phase: ScenePhase) async {
        // Past the limit in the background, the project's language servers stop (the next start needs a new tap).
        // Coming back (`.inactive` comes first on return) checks the time away before anything else.
        language?.scenePhaseChanged(active: phase != .background)
        if phase == .active {
            // The app going to the background closed the chat (EditorChatSession); it attaches again. Meanwhile its rows
            // drew plain tool rows and were measured so: every card's row is measured again.
            if let senko, !closed, !senko.chat.isOpen {
                senkoOpening = Task {
                    await senko.chat.open()
                    if senko.chat.isOpen { senko.remeasureCards() }
                }
            }
            guard leftForeground else { return }
            leftForeground = false
            await foregrounded()
        } else {
            leftForeground = true
            keepViewState()
            try? await flush()
            await writeRecoveries(tabs.filter { $0.dirty && $0.buffer != 0 && Self.cannotSave($0) })
            await saver.flush()
            await senko?.cards.flush()
        }
    }

    /// A tab whose edits wait on the person (changed or deleted on disk) or whose last save failed.
    static func cannotSave(_ tab: CodeTab) -> Bool {
        tab.notice == .diskChanged || tab.notice == .deletedOnDisk || tab.notice == .saveFailed || tab.notice == .linkInPath
    }

    func flush() async throws { try await autosave.flush() }

    /// ⌘S and Try again: saves every dirty text tab now, whether or not autosave has anything pending (a failed save
    /// is tried again).
    func saveNow() async throws { try await autosave.flush(force: true) }

    /// Reads the open files' folders and the tree's folders again (`SE_RESCAN`, off the main thread): a clean tab whose
    /// file changed reloads keeping its caret line; a dirty one asks (`.diskChanged`); a deleted file's clean tab closes
    /// and a dirty one stays (`.deletedOnDisk`). Tree folders that changed list again.
    /// The changes it found come back (Senko's shell reports them).
    @discardableResult
    func foregrounded() async -> [CodeChange] {
        guard let session, !closed else { return [] }
        keepViewState()
        let folders = Array(Set(tabs.filter { $0.kind != .binary }.map(\.folder)).union(tree.expanded).union([""]))
        guard case .success(let changes) = await Self.offMain({ try session.rescan(dirs: folders) }), !closed else { return [] }
        await absorb(changes)
        return changes
    }

    // MARK: Tabs

    static let maxRestoredTabs = 16

    /// Opens `path` in a tab, or shows the tab it already has. A `preview` tab is replaced by the next preview; one
    /// opened otherwise (or opened again so) is pinned. Past `CodeTabs.limit`, the least recently used clean tab other
    /// than the active one closes (its buffer too); when every other tab has unsaved edits, nothing opens and `error`
    /// says why. The file is read off the main thread.
    func open(_ path: String, preview: Bool = false) async {
        if let existing = tabs.first(where: { $0.path == path }) {
            if !preview { tabSet.pin(existing.id) }
            activate(existing.id)
            await opening[existing.id]?.value
            return
        }
        guard let session, !closed else { return }
        let result = await Self.offMain { try session.open(path: path) }
        guard !closed else {
            if case .success(let info) = result, !tabs.contains(where: { $0.buffer == info.buffer }) { try? session.close(buffer: info.buffer) }
            return
        }
        switch result {
        case .failure(let error):
            log.error("open failed: \(String(describing: type(of: error)), privacy: .public)")
            recentFiles.removeAll { $0 == path }
            self.error = CodeFailure.message(for: error)
        case .success(let info):
            // Another open of the same file (a double tap) made its tab meanwhile: show that one.
            if let existing = tabs.first(where: { $0.path == info.path }) {
                if existing.buffer == 0, let index = tabSet.index(of: existing.id) { adopt(info, at: index) }
                activate(existing.id)
                return
            }
            keepViewState()
            let before = tabSet
            guard let id = tabSet.open(info.path, preview: preview) else {
                if !tabs.contains(where: { $0.buffer == info.buffer }) { try? session.close(buffer: info.buffer) }
                self.error = AppLocalized("Up to \(CodeTabs.limit) tabs can be open, and the others have unsaved edits. Save or close one to open another.")
                return
            }
            closeBuffers(droppedSince: before)
            guard let index = tabSet.index(of: id) else { return }
            adopt(info, at: index)
            remember(info.path)
            bindView()
            await rescanFolder(of: info.path, session: session)
        }
    }

    /// A tab takes the buffer the engine opened for it. A buffer that already had unsaved edits (a close that kept
    /// them in the engine) shows them as unsaved, with the notice it needs.
    func adopt(_ info: CodeBufferInfo, at index: Int) {
        guard let session else { return }
        let id = tabs[index].id
        tabSet[index].buffer = info.buffer
        tabSet[index].revision = info.revision
        tabSet[index].kind = info.kind
        tabSet[index].language = info.language
        tabSet[index].dirty = info.dirty
        tabSet[index].notice = Self.notice(for: info)
        caches[id] = info.kind == .binary ? nil : CodeLineCache(session: session, buffer: info.buffer, lineCount: info.lineCount)
        if info.dirty, info.kind == .text {
            tabSet[index].preview = false
            // Gone from disk: Save writes it again. Otherwise autosave tries it (a file changed on disk then asks).
            let folder = tabs[index].folder, path = tabs[index].path
            if let entries = try? session.listDir(folder), !entries.contains(where: { $0.path == path }) {
                tabSet[index].notice = .deletedOnDisk
            } else {
                autosave.touched()
            }
        }
    }

    /// The folder's first rescan records it; a later one (another tab there) reports what changed since. The file
    /// itself was just read or written, so its own change is skipped.
    func rescanFolder(of path: String, session: CodeSession) async {
        let folder = (path as NSString).deletingLastPathComponent
        guard case .success(let changes) = await Self.offMain({ try session.rescan(dirs: [folder]) }), !closed else { return }
        await absorb(changes, saved: path)
    }

    /// A double tap on a tab (or an edit in it) keeps it open when the next preview opens.
    func pin(_ id: CodeTab.ID) {
        tabSet.pin(id)
    }

    /// Closes the engine buffers of tabs that `tabSet` dropped since `before` (a replaced preview, the tab limit, a
    /// deleted file).
    func closeBuffers(droppedSince before: CodeTabs) {
        let open = Set(tabSet.open.map(\.id))
        for tab in before.open where !open.contains(tab.id) {
            caches[tab.id] = nil
            if tab.buffer != 0, let session { try? session.close(buffer: tab.buffer) }
        }
        if before.active != tabSet.active { bindView() }
        // A closed tab's diagnostics leave the counts and Problems at once.
        if diagnostics.openPaths != tabs.map(\.path) { showDiagnosticMarks() }
    }

    /// Shows the tab; a restored tab's file is read now (off the main thread), the editor showing it when it's in.
    func activate(_ id: CodeTab.ID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        keepViewState()
        dismissPopups()
        // A project tab shown: the peek's tab stays open behind it until closed.
        if peekShown { peekShown = false }
        tabSet.activate(id)
        if let index = tabSet.index(of: id), tabs[index].buffer == 0, opening[id] == nil {
            opening[id] = Task { [weak self] in await self?.openRestored(id) }
        }
        bindView()
        lightbulbSoon()
    }

    /// Reads a restored tab's file. One that can't be opened again (gone, unreadable, refused) is dropped, with the
    /// restore notice.
    func openRestored(_ id: CodeTab.ID) async {
        defer { opening[id] = nil }
        guard let session, let path = tabSet.index(of: id).map({ tabs[$0].path }) else { return }
        let result = await Self.offMain { try session.open(path: path) }
        guard !closed, let index = tabSet.index(of: id), tabs[index].buffer == 0 else {
            // Read for nothing (the tab closed, or the workspace did): a clean buffer is closed so it never pins the
            // project; unsaved edits an earlier close kept stay in the engine.
            if case .success(let info) = result, !info.dirty, !tabs.contains(where: { $0.buffer == info.buffer }) {
                try? session.close(buffer: info.buffer)
            }
            return
        }
        switch result {
        case .success(let info):
            adopt(info, at: index)
            if activeTab == id { remember(info.path) }
            bindView()
            await rescanFolder(of: info.path, session: session)
        case .failure(let error):
            log.error("open failed: \(String(describing: type(of: error)), privacy: .public)")
            droppedAtRestore.append(path)
            let before = tabSet
            tabSet.close(id)
            closeBuffers(droppedSince: before)
            if let next = activeTab { activate(next) }
        }
    }

    /// Waits for the tab's file to be read, if it is being read.
    func opened(_ id: CodeTab.ID) async {
        await opening[id]?.value
    }

    /// Closes a tab after saving it; a tab still dirty after autosave isn't closed and `unsaved` asks. True when closed.
    func closeTab(_ id: CodeTab.ID) async -> Bool {
        guard tabs.contains(where: { $0.id == id }) else { return true }
        if activeTab == id { view?.discardMarkedText() }
        try? await autosave.flush()
        if tabs.first(where: { $0.id == id })?.dirty == true {
            unsaved = .tab(id)
            return false
        }
        await removeTab(id)
        return true
    }

    func removeTab(_ id: CodeTab.ID) async {
        await opening[id]?.value
        // The file closes in the editor: Senko's questions wait for no report on it (Phase 5 Task 10).
        if let path = tabs.first(where: { $0.id == id })?.path { language?.fileClosed(path: path) }
        let before = tabSet
        tabSet.close(id)
        closeBuffers(droppedSince: before)
        if let next = activeTab { activate(next) }
    }

    func remember(_ path: String) {
        var files = recentFiles
        files.removeAll { $0 == path }
        files.insert(path, at: 0)
        if files.count > Self.maxRecentFiles { files.removeLast(files.count - Self.maxRecentFiles) }
        if files != recentFiles { recentFiles = files }
    }

    static let maxRecentFiles = 20

    // MARK: The text view

    /// Points `view` at this workspace: its commands run here, and it shows the active tab.
    func connect(_ view: CodeTextView) {
        self.view = view
        if focusOnConnect {
            focusOnConnect = false
            DispatchQueue.main.async { [weak view] in _ = view?.becomeFirstResponder() }
        }
        view.onCommand = { [weak self] command in self?.perform(command) }
        view.onHistory = { [weak self] redo in self?.history(redo: redo) ?? false }
        view.canHistory = { [weak self] _ in self?.active?.kind == .text }
        view.onSelectionChange = { [weak self] selections in self?.selectionsChanged(selections) }
        view.onLightbulb = { [weak self] in self?.openLightbulb() }
        view.scopes = { [weak self] in self?.session?.scopes ?? [] }
        view.onPointer = { [weak self] pos, rested in
            guard let self else { return }
            if rested, let pos { self.showHover(at: pos, pointer: true) } else { self.pointerMoved(to: pos) }
        }
        bindView()
    }

    func bindView() {
        senko?.refreshContextLine()
        guard let view else { return }
        guard !closed, let tab = active, let cache = caches[tab.id] else {
            view.cache = nil
            view.readOnly = true
            return
        }
        // Recovered edits wait for Keep mine or Discard: nothing is typed over them meanwhile.
        view.readOnly = tab.kind != .text || tab.notice == .recovered
        view.cache = cache
        view.selections = tab.selections
        view.accessibilityLabel = tab.name
        view.scroll(toLine: tab.scrollLine)
        refreshPendingOutline()
        showDiagnosticMarks()
        syncLightbulbView()
    }

    /// The text view leaves the screen (a layout switch, a tab switch on the phone): marked text is dropped, never
    /// sent, and its selections and first line stay with the tab.
    func disconnect(_ view: CodeTextView) {
        view.discardMarkedText()
        guard view === self.view else { return }
        keepViewState()
        self.view = nil
    }

    /// The view's selections and first line, kept in the active tab.
    func keepViewState() {
        guard let view, let index = activeIndex, let cache = caches[tabs[index].id], view.cache === cache else { return }
        tabSet[index].selections = view.selections
        tabSet[index].scrollLine = view.firstVisibleLine
    }

    func selectionsChanged(_ selections: [CodeSel]) {
        defer { lightbulbSoon() }
        // The caret left the word being completed: the list closes (a server's too); the signature banner goes when the
        // caret leaves the call's line, the Info card when the caret moves.
        if let shown = words, selections.count != 1 || selections.first?.head != shown.end { dismissWords() }
        if !showingCommand, let pending = pendingAccept, selections != [CodeSel(caret: pending.caret)] { cancelPendingAccept() }
        if !showingCommand, let shown = completion, selections.count != 1 || selections.first?.head != shown.caret {
            completion = nil
            completionTask?.cancel()
            completionRefilter?.cancel()
        }
        if let shown = signature, selections.first?.head.line != shown.line { signature = nil }
        if let shown = hover, !shown.pointer, selections.first?.head != shown.pos { hover = nil }
        guard let index = activeIndex, let view, let cache = caches[tabs[index].id], view.cache === cache,
              tabs[index].selections != selections else { return }
        tabSet[index].selections = selections
        senko?.refreshContextLine()
    }

    var activeIndex: Int? { activeTab.flatMap { id in tabs.firstIndex { $0.id == id } } }

    /// Brings the Senko chat into view: the phone's panel, or the middle column's Senko tab when the wide layout has no
    /// room for its column (where the column shows, it already is in view).
    func showSenko() {
        if layout == .phone || senkoInMiddle { senkoOpen = true }
    }

    /// The lines Senko's waiting changes to the active file would change (0-based), outlined in the editor. Runs on every
    /// keystroke while a suggestion waits: the buffer is read and matched off the main thread, and the answer is used only
    /// if the tab is still at the revision it was read at (a newer keystroke asks again).
    func refreshPendingOutline() {
        outlineTask?.cancel()
        outlineTask = nil
        guard let tab = active, tab.buffer != 0, let senko, let session,
              case let waiting = senko.pending.pending(path: tab.path), !waiting.isEmpty else {
            showPendingOutline([])
            return
        }
        let id = tab.id, buffer = tab.buffer, revision = tab.revision
        outlineTask = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { () -> (lines: [Range<Int>], onMain: Bool) in
                let onMain = Thread.isMainThread
                guard let text = try? session.wholeText(buffer: buffer) else { return ([], onMain) }
                return (waiting.flatMap { CodePendingSuggestions.lines(of: $0, in: text) }, onMain)
            }.value
            guard let self, !Task.isCancelled else { return }
            #if DEBUG
            self.outlineReadsForTests.append(found.onMain)
            #endif
            guard let now = self.active, now.id == id, now.buffer == buffer, now.revision == revision else { return }
            self.showPendingOutline(found.lines)
        }
    }

    private func showPendingOutline(_ lines: [Range<Int>]) {
        if pendingOutline != lines { pendingOutline = lines }
        if view?.pendingLines != lines { view?.pendingLines = lines }
    }

    /// Brings the editor into view (a card's Open in Code); with `focus`, it takes the keyboard too (Edit).
    func showCode(focus: Bool = false) {
        if layout == .phone || senkoInMiddle { choose(.code) }
        guard focus else { return }
        if let view { _ = view.becomeFirstResponder() } else { focusOnConnect = true }
    }

    // MARK: Commands

    /// One committed command, run in the engine now; the view shows the answer before this returns. Nothing runs once
    /// the workspace is closing.
    func perform(_ command: CodeCommand) {
        guard !closed, let session, let index = activeIndex, tabs[index].kind == .text, tabs[index].notice != .recovered, let view,
              let cache = caches[tabs[index].id] else { return }
        // Return and Tab accept the selected row while a completion list shows; with none they do what they always do.
        if popupShowing, Self.acceptsCompletion(command), acceptSelected() { return }
        cancelPendingAccept()
        var tab = tabs[index]
        func request() -> CodeCommandRequest {
            CodeCommandRequest(buffer: tab.buffer, revision: tab.revision, selections: view.selections, command: command)
        }
        let result: CodeCommandResult
        do {
            do {
                result = try session.command(request())
            } catch CodeFailure.stale {
                // Something else changed the buffer (a project replace): take its revision and try once more.
                let info = try session.info(buffer: tab.buffer)
                tab.revision = info.revision
                cache.reset(lineCount: info.lineCount)
                view.documentChanged()
                result = try session.command(request())
            }
        } catch {
            // Nothing changed; say why (a paste over the engine's limit, a refused command).
            log.error("command refused: \(String(describing: type(of: error)), privacy: .public)")
            self.error = CodeFailure.message(for: error)
            return
        }
        tab.revision = result.revision
        tab.selections = result.selections
        if let changed = result.changed {
            cache.apply(changed)
            tab.dirty = true
            // An edit keeps a preview tab open.
            tab.preview = false
            if case .saveFailed = tab.notice { tab.notice = nil }
        }
        tabSet[index] = tab
        showingCommand = true
        view.engineChanged(selections: result.selections, changed: result.changed)
        showingCommand = false
        if result.changed != nil { autosave.touched() }
        senko?.refreshContextLine()
        intelligenceAfter(command)
    }

    /// Return (the keyboard's or a hardware one) and Tab (the hardware key, the bar's Tab key).
    static func acceptsCompletion(_ command: CodeCommand) -> Bool {
        switch command {
        case .newLine, .insertTab: true
        case .insert(let text): text == "\t"
        default: false
        }
    }

    @discardableResult
    func undo() -> Bool { history(redo: false) }

    @discardableResult
    func redo() -> Bool { history(redo: true) }

    /// Engine undo or redo: only the lines the step changed are read again, and the caret goes where the engine says
    /// the step ended.
    func history(redo: Bool) -> Bool {
        guard !closed, let session, let index = activeIndex, tabs[index].kind == .text, tabs[index].notice != .recovered,
              let cache = caches[tabs[index].id] else { return false }
        view?.discardMarkedText()
        dismissPopups()
        let tab = tabs[index]
        do {
            let result = redo ? try session.redo(buffer: tab.buffer, revision: tab.revision, user: true)
                : try session.undo(buffer: tab.buffer, revision: tab.revision, user: true)
            let info = try session.info(buffer: tab.buffer)
            tabSet[index].revision = result.revision
            tabSet[index].dirty = info.dirty
            tabSet[index].selections = result.selections
            if let changed = result.changed { cache.apply(changed) } else { cache.reset(lineCount: info.lineCount) }
            if let view, view.cache === cache {
                view.documentChanged()
                view.engineChanged(selections: result.selections, changed: result.changed)
            }
            autosave.touched()
            if !diagnostics.all.isEmpty { refreshDiagnosticsSoon() }
            return true
        } catch {
            return false
        }
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }

    static func notice(for info: CodeBufferInfo) -> CodeNotice? {
        switch info.kind {
        case .text: nil
        case .readOnly: .readOnly(engineReason: info.readOnlyReason)
        case .binary: .binary
        }
    }

    /// Runs an engine call off the main thread (its slow part runs without the project lock, senko_code.h "Threads").
    nonisolated static func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async -> Result<T, Error> {
        await Task.detached(priority: .userInitiated) { Result { try body() } }.value
    }
}

// MARK: Senko's engine changes

/// What Senko's tools change through the engine reaches the open tabs here, so the editor never shows stale text, a stale
/// revision or a stale dirty mark. Phase 3 Task 7's Undo and Accept come through the same hooks.
extension CodeWorkspaceModel {
    /// An SE_EDIT, undo or redo made outside the editor's own commands (Senko): the tab holding `buffer` takes the new
    /// revision and shows the changed lines, unsaved, and autosave picks it up. The person's selections stay where they
    /// were (clamped to the new text); marked text being composed is dropped first. No tab holds it: nothing to do.
    func engineEdited(buffer: UInt64, _ result: CodeCommandResult) {
        guard !closed, buffer != 0, let index = tabs.firstIndex(where: { $0.buffer == buffer }) else { return }
        let id = tabs[index].id
        if pendingAccept?.tab == id { cancelPendingAccept() }
        let isShown = id == activeTab
        if isShown { view?.discardMarkedText(); keepViewState() }
        tabSet[index].revision = result.revision
        tabSet[index].dirty = true
        tabSet[index].preview = false
        if case .saveFailed = tabSet[index].notice { tabSet[index].notice = nil }
        if let cache = caches[id] {
            if let changed = result.changed { cache.apply(changed) }
            else if let info = try? session?.info(buffer: buffer) { cache.reset(lineCount: info.lineCount) }
            if isShown, let view, view.cache === cache { view.documentChanged() }
        }
        autosave.touched()
        senko?.refreshContextLine()
        if !diagnostics.all.isEmpty { refreshDiagnosticsSoon() }
    }

    /// Senko saved `buffer` itself: the tab's dirty mark follows what the engine says is on disk.
    func engineSaved(buffer: UInt64, _ save: CodeSaveResult) {
        guard !closed, buffer != 0, let index = tabs.firstIndex(where: { $0.buffer == buffer }) else { return }
        if tabs[index].revision == save.revision { tabSet[index].dirty = save.dirty }
        if case .saveFailed = tabSet[index].notice { tabSet[index].notice = nil }
    }

    /// Senko made `path` (a file or a folder) through the engine: the tree shows it where it is listed. No tab opens, so
    /// the person's editor stays where it is.
    func engineCreated(_ path: String) {
        guard !closed else { return }
        let folder = tree.parent(of: path)
        if folder.isEmpty || tree.isExpanded(folder) { tree.refresh([folder]) }
    }
}
