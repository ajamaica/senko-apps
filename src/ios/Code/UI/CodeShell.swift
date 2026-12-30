import SwiftUI

// Code in the studio app shell (docs/design/senko-style.md, "Studio app shell"): what the workspace puts in the shell's bar,
// Project menu and tool strip, and what each slot shows. The phone's slots are in CodePhoneTabs.swift; wide windows keep
// CodeWidePanes as their stage.

extension ShellIDs {
    static let code = ShellIDs(close: "code.workspace.close", title: "code.workspace.title", undo: "code.workspace.undo",
                               redo: "code.workspace.redo", ask: "code.workspace.ask", action: "code.workspace.action",
                               menu: "code.workspace.menu", keyboard: "code.keys")
}

/// What the phone's stage shows: Senko's panel over everything, project search and its replace preview in Files' place, or
/// the mode.
enum CodeStage: Equatable { case senko, replacePreview, search, files, code, git, run }

/// How the Project menu parts with the project: its files go too, or only its place in the recents.
enum CodeRemoval { case delete, forget }

/// What the Project menu asks of the workspace's screen: the first two leave the project.
struct CodeShellActions {
    let delete: () -> Void
    let forget: () -> Void
}

extension EnvironmentValues {
    /// Git's and Run's sheets may show: the Project menu is out of their way (`ShellPanelGate`, which the workspace holds).
    @Entry var codePresents = true
}

extension CodeCommands {
    // MARK: What shows

    var stage: CodeStage {
        if model.senkoOpen { return .senko }
        if search.shown { return search.plan == nil ? .search : .replacePreview }
        return switch model.phoneTab {
        case .files: .files
        case .git: .git
        case .run: .run
        case .code, .senko: .code
        }
    }

    /// The editor is in front of the person, so its commands have something to act on.
    var editorShows: Bool { model.layout == .phone ? stage == .code : model.editorOnScreen }

    /// The status line is on screen: with the editor and a file of the project, and not over a phone's keyboard.
    func showsStatusLine(keyboardUp: Bool) -> Bool {
        editorShows && model.active != nil && !model.peekShown && !(model.layout == .phone && keyboardUp)
    }

    /// Git or Run asks something, and is in front of the person. A question that comes while another mode shows waits for its
    /// own, without holding up what the workspace presents.
    var modeAsks: Bool {
        let mode: CodeStage? = switch model.layout {
        case .phone: stage
        case .wide where search.plan != nil: nil
        case .wide:
            switch model.middleTab(senkoInMiddle: model.senkoInMiddle) {
            case .git: .git
            case .run: .run
            default: nil
            }
        }
        return switch mode {
        case .git: model.git?.isAsking == true
        case .run: model.run?.editing != nil
        default: false
        }
    }

    // MARK: Senko and search

    /// Ask Senko: opens the panel, or puts it away over the mode it was opened on. Where wide shows Senko's column, the panel
    /// is there already: the selection goes on its chip.
    func toggleSenko() {
        if model.layout == .wide, !model.senkoInMiddle { return run(.askSenko) }
        model.senkoOpen.toggle()
    }

    /// The approval banner: Senko's panel, at the request that waits.
    func showApproval() {
        model.senkoOpen = true
        model.senko?.revealApproval()
    }

    func closeSearch() {
        search.hide()
        reclaimKeys()
    }

    // MARK: The bar

    /// Undo and Redo are the editor's: off in the other modes and under Senko's panel.
    func shellCommands(close: @escaping () -> Void) -> ShellCommands {
        ShellCommands(close: close, undo: { [weak self] in self?.run(.undo) }, redo: { [weak self] in self?.run(.redo) },
                      canUndo: canRun(.undo), canRedo: canRun(.redo),
                      canAsk: model.layout == .phone || model.senkoInMiddle || canRun(.askSenko),
                      ask: { [weak self] in self?.toggleSenko() },
                      askWorking: model.askWorking && !model.senkoOnScreen,
                      askOpen: model.layout == .phone && model.senkoOpen, askCovers: true)
    }

    // MARK: The modes

    /// The four modes. None is selected under Senko's panel, and choosing one closes it; off while a replace writes files,
    /// whose report must show.
    var shellTools: [SenkoToolStrip.Item] {
        let stage = stage, free = !search.applying
        func mode(_ mode: CodePhoneTab, _ title: LocalizedStringKey, _ symbol: String, _ shown: Set<CodeStage>) -> SenkoToolStrip.Item {
            SenkoToolStrip.Item(id: "code.tab.\(mode.rawValue)", title: title, symbol: symbol, selected: shown.contains(stage),
                                enabled: free) { [weak self] in self?.model.choose(mode) }
        }
        return [mode(.files, "Files", "folder", [.files, .search, .replacePreview]),
                mode(.code, "Code (app name)", "chevron.left.forwardslash.chevron.right", [.code]),
                mode(.git, "Git", "arrow.triangle.branch", [.git]),
                mode(.run, "Run", "play", [.run])]
    }

    // MARK: The Project menu

    func shellMenu(_ actions: CodeShellActions, keyboardUp: Bool = false) -> ShellMenu {
        var rows = [ShellMenuRow(id: "code.workspace.more.palette", title: "Command palette", symbol: "command",
                                 enabled: canRun(.commandPalette)) { [weak self] in self?.run(.commandPalette) }]
        if !showsStatusLine(keyboardUp: keyboardUp) {
            rows.append(ShellMenuRow(id: "code.workspace.menu.problems", title: "Problems", symbol: "exclamationmark.triangle",
                                     enabled: canRun(.problems)) { [weak self] in self?.showProblems() })
            rows.append(ShellMenuRow(id: "code.workspace.menu.languageServer", title: "Language server", symbol: CodeCommandPalette.symbol(.languageServer),
                                     enabled: canRun(.languageServer)) { [weak self] in self?.run(.languageServer) })
        }
        var delete: (() -> Void)?
        if case .library = model.project.location {
            delete = actions.delete
        } else {
            rows.append(ShellMenuRow(id: "code.workspace.menu.forget", title: "Remove from recents", symbol: "xmark.circle",
                                     action: actions.forget))
        }
        return ShellMenu(rename: { [weak self] name in Task { await self?.model.rename(name) } }, renamesRefused: model.renamesRefused,
                         info: { [weak self] in self?.model.shellInfo ?? [] }, projectRows: rows, delete: delete)
    }

    /// Problems from the menu: on wide they open under the editor, which comes into view for them.
    private func showProblems() {
        guard model.layout == .wide else { return run(.problems) }
        model.choose(.code)
        model.problemsOpen = true
    }

    // MARK: Leaving

    /// Waits for a replace that is writing the project's files. False, with an alert that says so, when it outlasts `limit`.
    func replaceSettled(within limit: Duration = .seconds(5)) async -> Bool {
        let end = ContinuousClock.now + limit
        while search.applying {
            guard ContinuousClock.now < end else {
                model.error = CodeWorkspaceModel.stillWorking
                return false
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }
}

extension CodeWorkspaceModel {
    static var stillWorking: String { AppLocalized("Code is still working. Try again in a moment.") }

    var shellDocument: ShellDocument {
        let state = saveState
        return ShellDocument(app: .code, name: title, detail: gitBranch.map { CodeVisibleText.plain($0) }, state: state.words, stateIsError: state.failed)
    }

    /// Code's words for whether the open files' edits are on disk.
    private var saveState: (words: String, failed: Bool) {
        if loading { return (AppLocalized("Loading…"), false) }
        let files = tabs.filter { $0.kind == .text }
        let unsaved: [CodeNotice] = [.diskChanged, .deletedOnDisk, .saveFailed, .linkInPath]
        if files.contains(where: { tab in tab.notice.map(unsaved.contains) ?? false }) { return (AppLocalized("Not saved"), true) }
        return files.contains(where: \.dirty) ? (AppLocalized("Edited"), false) : (AppLocalized("Saved"), false)
    }

    /// The Project menu's Info. The files are counted while it is open.
    fileprivate var shellInfo: [(label: LocalizedStringKey, value: String)] {
        countFiles()
        var lines: [(label: LocalizedStringKey, value: String)] = [("Folder", folderText)]
        if let gitBranch { lines.append(("Branch (git)", CodeVisibleText.plain(gitBranch))) }
        lines.append(("Files", fileCount.map { $0 < Self.mostCounted ? $0.formatted() : Self.mostCounted.formatted() + "+" } ?? "–"))
        return lines
    }

    /// The project's folder and the one it is in.
    private var folderText: String {
        guard let root else { return title }
        // A library project's folder has the project's name, one that waits for the project to close included.
        let name = if case .library = project.location { title } else { root.lastPathComponent }
        return root.deletingLastPathComponent().lastPathComponent + "/" + name
    }

    /// The most files one engine answer lists.
    private static var mostCounted: Int { 200 }

    /// Counts the files Go to file finds, once at a time, off the main thread.
    private func countFiles() {
        guard !countingFiles, let session else { return }
        countingFiles = true
        let limit = Self.mostCounted
        Task {
            let found = await Self.offMain { try session.findFiles("", limit: limit).count }
            if case .success(let count) = found, count != fileCount { fileCount = count }
            // Reading the count again asks again: not more than this often.
            try? await Task.sleep(for: .seconds(2))
            countingFiles = false
        }
    }

    /// The Project menu's name field. A name that can't be used keeps the old one, and the alert says why.
    func rename(_ name: String) async {
        do {
            try await coordinator.renameOpenProject(project.id, to: name)
            title = name
            renamed = true
        } catch {
            renamesRefused += 1
            self.error = CodeFailure.message(for: error)
        }
    }

    /// What waits until the workspace has closed and the screen that opened it has given back its own hold: the project is
    /// deleted or forgotten, as the Project menu asked, or its folder has taken the name it was given. Throws when it couldn't.
    func finishLeaving() async throws {
        guard let removal else {
            // Only a name given here: a folder renamed in Files has another title than this workspace too.
            guard renamed, let now = await coordinator.title(project.id), now != title else { return }
            throw await coordinator.libraryNames().contains(title) ? CodeFailure.nameTaken : CodeFailure.storage("rename failed")
        }
        self.removal = nil
        switch removal {
        case .delete: try await coordinator.deleteProject(project.id)
        case .forget: try await coordinator.forget(project.id)
        }
    }
}
