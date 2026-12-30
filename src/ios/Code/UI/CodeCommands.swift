import SwiftUI

/// Runs a `CodeCommandID` from any of its three places (a key command, a keyboard-bar key, a palette row) through what
/// the workspace already has: editor commands through the text view into SE_COMMAND, Undo and Redo through the view's
/// `EngineUndoManager` (SE_UNDO / SE_REDO), arrows through the view's selection, ⌘S as a save of every dirty tab, ⌘W through the
/// tab close that asks about unsaved edits, and the tab order for next and previous. It also holds which sheet the
/// workspace shows (Go to file, the palette). Marked text is dropped first, as for every change the host makes, so no
/// half-converted composition reaches the engine. Key commands come from the text view while it has the keyboard and
/// from the workspace's `CodeKeyHostView` otherwise (no tab, the Files tab, a binary tab, after Hide keyboard), so the
/// workspace shortcuts always work. Android twin: code/ui/CodeCommands.kt.
@MainActor @Observable
final class CodeCommands {
    let model: CodeWorkspaceModel
    /// Go to file is up.
    var quickOpen = false
    /// The command palette is up.
    var palette = false
    /// The active file's outline is up (Phase 5).
    var outline = false
    /// The language-server sheet is up (the status chip, the palette).
    var languageServer = false
    /// Problems is up as a sheet (phones; wide layouts show it under the editor, `CodeWorkspaceModel.problemsOpen`).
    var problems = false
    /// The outline opens once the language-server sheet has gone (its Outline button).
    @ObservationIgnored var outlineAfterServer = false
    /// In-file find (⌘F, ⌘⌥F, the bar's Find key).
    let find: CodeFindModel
    /// Project search and replace (⌘⇧F, Search in the Files tab).
    let search: CodeSearchModel

    @ObservationIgnored private(set) weak var view: CodeTextView?
    /// The workspace's own key responder, first responder whenever nothing else is.
    @ObservationIgnored weak var keyHost: CodeKeyHostView?
    /// Which keys already ran during the current press (a held key that doesn't repeat runs once).
    @ObservationIgnored private var presses = CodeKeyPresses()
    /// The row chosen in the palette, run once the sheet has gone.
    @ObservationIgnored private var pending: CodeCommandID?
    @ObservationIgnored private var editingBeforePalette = false

    /// `searchBackend` is the workspace's coordinator unless a test gives another.
    init(model: CodeWorkspaceModel, searchBackend: CodeSearchBackend? = nil) {
        self.model = model
        find = CodeFindModel(workspace: model)
        search = CodeSearchModel(host: model, backend: searchBackend ?? model.coordinator)
        find.view = { [weak self] in self?.view }
    }

    /// On phones Search is over the modes, and on wide its replace preview is: a mode chosen anywhere (a card, a tile) takes
    /// its place. Called by the workspace as it appears, not in `init`: SwiftUI makes commands it never keeps, and the model
    /// follows only one.
    func followModes() {
        model.onChoose = { [weak self] in
            guard let self else { return }
            if model.layout == .phone { search.hide() } else { search.cancelPreview() }
        }
    }

    /// The view the bar sits on and the editing key commands come from.
    func connect(_ view: CodeTextView) {
        self.view = view
        view.commandHost = self
        view.keyboardBar = CodeKeyboardBar(commands: self)
    }

    // MARK: Whether a command can run

    /// Off for later phases (`CodeShortcuts.unavailable`), while a close waits for an answer, and where it has nothing
    /// to act on: edits need a text tab shown in the editor (read-only and binary tabs take none; nothing edits from the
    /// Files mode or a Git or Run pane), caret moves a shown editor, tab keys a tab. On wide windows the editor shows
    /// beside Files and Senko (`editorShows`). Never by whether `view` is connected: the bar asks
    /// before the editor connects, and nothing would tell it to ask again.
    func canRun(_ id: CodeCommandID) -> Bool {
        guard CodeShortcuts.isAvailable(id), model.unsaved == nil, model.session != nil else { return false }
        let shown = editorShows && model.showsEditor
        let text = shown && model.active?.kind == .text
        switch id {
        case .quickOpen, .commandPalette, .projectSearch: return true
        case .save: return model.tabs.contains { $0.dirty && $0.kind == .text }
        case .closeTab: return model.activeTab != nil
        case .nextTab, .previousTab: return model.tabs.count > 1
        case .caretLeft, .caretRight, .caretUp, .caretDown, .find:
            return shown
        case .goToDefinition, .findReferences, .codeActions, .rename, .formatDocument, .organizeImports:
            // The person's own, on the file in front of them; with no running server they say so (never a silent no-op).
            return text && model.language != nil
        case .navigateBack:
            return model.navigation.canGoBack
        case .navigateForward:
            return model.navigation.canGoForward
        case .askSenko:
            // The selection in the editor shown, for the project's chat.
            return shown && model.senko != nil
        case .outline:
            return model.language != nil && model.active?.kind == .text && model.active?.buffer != 0
        case .languageServer:
            return model.language != nil && model.active != nil
        case .hover:
            // The card at the caret: a running server's answer, and the diagnostics there.
            return shown && model.language != nil && model.active?.buffer != 0
        case .problems:
            return model.language != nil
        case .replace, .toggleComment, .moveLineUp, .moveLineDown, .duplicateLine, .selectNextMatch, .indent, .outdent, .undo, .redo,
             .tab, .braceOpen, .braceClose, .parenOpen, .parenClose, .bracketOpen, .bracketClose, .quote, .semicolon:
            return text
        }
    }

    // MARK: Running

    /// A hardware key (`input` is the key command's): as `run`, except that a key held down runs a command that
    /// doesn't repeat (⌘W, ⌘S, ⌘/) once. Releasing the key (`keyReleased`) ends the press, so a second press runs.
    func runKey(_ id: CodeCommandID, input: String) {
        guard presses.shouldRun(input, repeats: CodeShortcuts.repeats(id), now: ProcessInfo.processInfo.systemUptime) else { return }
        run(id)
    }

    /// A key went up (the text view's or the key host's `pressesEnded`).
    func keyReleased() { presses.released() }

    /// A Code key command from the editor or the key host: Escape closes find (or Search), the rest run by id.
    func perform(key: UIKeyCommand) {
        switch key.propertyList as? String {
        case CodeKeyCommands.escape:
            // A list, the signature banner or the Info card closes first; then find, where the editor shows it; then Search.
            if model.dismissPopups() { return }
            if find.isOpen, editorShows { find.close() } else if search.shown { search.hide(); reclaimKeys() }
            return
        case CodeKeyCommands.listUp:
            return model.moveSelection(by: -1)
        case CodeKeyCommands.listDown:
            return model.moveSelection(by: 1)
        default:
            break
        }
        guard let id = CodeKeyCommands.command(of: key) else { return }
        runKey(id, input: key.input ?? "")
    }

    /// Runs `id` now (a bar key, a palette row): nothing when it can't run.
    func run(_ id: CodeCommandID) {
        guard canRun(id) else { return }
        // Only the editor's own undo path drops marked text itself; every other change starts from committed text.
        view?.discardMarkedText()
        switch id {
        case .quickOpen:
            palette = false
            quickOpen = true
        case .commandPalette:
            editingBeforePalette = view?.isFirstResponder ?? false
            quickOpen = false
            palette = true
        case .toggleComment: edit(.toggleLineComment)
        case .moveLineUp: edit(.moveLineUp)
        case .moveLineDown: edit(.moveLineDown)
        case .duplicateLine: edit(.duplicateLine)
        case .selectNextMatch: edit(.selectNextMatch)
        case .indent: edit(.indent)
        case .outdent: edit(.outdent)
        case .tab: edit(.insertTab)
        case .braceOpen, .braceClose, .parenOpen, .parenClose, .bracketOpen, .bracketClose, .quote, .semicolon:
            guard let key = CodeKeyboardBarLayout.key(for: id), let text = key.insert else { return }
            edit(key.close.map { .insertPair(open: text, close: $0) } ?? .insert(text))
        case .undo:
            if let undo = view?.undoManager { undo.undo() } else { model.undo() }
        case .redo:
            if let undo = view?.undoManager { undo.redo() } else { model.redo() }
        case .save:
            // Saves every dirty tab now, a failed save included (autosave may have nothing pending).
            Task { try? await model.saveNow() }
        case .closeTab:
            guard let tab = model.activeTab else { return }
            Task { _ = await model.closeTab(tab) }
        case .nextTab, .previousTab:
            guard let active = model.activeTab, let index = model.tabs.firstIndex(where: { $0.id == active }) else { return }
            let step = id == .nextTab ? 1 : model.tabs.count - 1
            model.activate(model.tabs[(index + step) % model.tabs.count].id)
        case .caretLeft: view?.moveCaret(.left)
        case .caretRight: view?.moveCaret(.right)
        case .caretUp: view?.moveCaret(.up)
        case .caretDown: view?.moveCaret(.down)
        case .find: find.open(replace: false)
        case .replace: find.open(replace: true)
        case .projectSearch:
            quickOpen = false
            palette = false
            // On phones Senko's panel would cover it.
            if model.layout == .phone { model.senkoOpen = false }
            search.show()
        case .askSenko:
            // The selection becomes the chip and Senko comes into view (the phone's editor goes with its tab).
            model.senko?.askAboutSelection()
        case .goToDefinition:
            model.goToDefinition()
        case .findReferences:
            model.findReferences()
        case .navigateBack, .navigateForward:
            Task { await model.travel(back: id == .navigateBack) }
        case .rename:
            model.startRename()
        case .codeActions:
            model.startCodeActions()
        case .organizeImports:
            model.startCodeActions(organize: true)
        case .formatDocument:
            model.formatDocument()
        case .outline:
            model.dismissWords()
            outline = true
        case .languageServer:
            model.dismissWords()
            languageServer = true
        case .hover:
            model.showHover()
        case .problems:
            openProblems()
        }
        view?.keyboardBar?.refresh()
    }

    /// Rows that put a sheet up (or may: references, several definitions): the editor doesn't take the keyboard back.
    static func opensASheet(_ id: CodeCommandID) -> Bool {
        switch id {
        case .quickOpen, .commandPalette, .outline, .languageServer, .problems, .findReferences, .codeActions,
             .rename, .organizeImports: true
        default: false
        }
    }

    /// The status line's counts and the palette row: Problems as a sheet on phones, under the editor on wide layouts.
    func openProblems() {
        model.dismissPopups()
        if model.layout == .wide { model.problemsOpen.toggle() } else { problems = true }
    }

    private func edit(_ command: CodeCommand) {
        if let view { view.perform(command) } else { model.perform(command) }
    }

    // MARK: The keys' responder

    /// After the editor lets the keyboard go, a sheet closes, the tab or the phone tab changes, or the workspace
    /// appears: when nothing has the keys, the workspace's key host takes them. Checked on the next turn and again a
    /// moment later, after UIKit has finished moving first responder (a removed editor resigns while it goes).
    func reclaimKeys() {
        for delay in [0.0, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                // Only this window's responders count: with two iPad windows, the other one's editor isn't ours to take.
                guard let host = self?.keyHost, let window = host.window, window.codeFirstResponder == nil else { return }
                _ = host.becomeFirstResponder()
            }
        }
    }

    // MARK: The palette

    /// A palette row: the palette closes, and the command runs once it has gone (`paletteDismissed`).
    func choose(_ id: CodeCommandID) {
        pending = id
        palette = false
    }

    /// The palette's sheet went away: the chosen row runs, and the editor gets its keyboard back if it had it.
    func paletteDismissed() {
        let id = pending
        pending = nil
        if editingBeforePalette, let id, !Self.opensASheet(id) { _ = view?.becomeFirstResponder() }
        editingBeforePalette = false
        if let id { run(id) }
        reclaimKeys()
    }
}

/// Which hardware keys already ran a command during their current press. A command that doesn't repeat runs once
/// while its key stays down; a key going up ends every press (one key at a time is what a person holds). UIKit has no
/// repeat flag on key commands, so if a key-up never arrives, a delivery more than 0.8 s after the last one of the same
/// key counts as a new press (key repeat delivers every 0.1 s or so once it starts).
struct CodeKeyPresses {
    private var running: [String: TimeInterval] = [:]
    static let lostKeyUp: TimeInterval = 0.8

    /// Whether a delivery of `input` at `now` runs: always for a repeating command; for any other, only the first
    /// delivery of a press.
    mutating func shouldRun(_ input: String, repeats: Bool, now: TimeInterval) -> Bool {
        let key = input.lowercased()
        defer { running[key] = now }
        if repeats { return true }
        if let last = running[key], now - last < Self.lostKeyUp { return false }
        return true
    }

    mutating func released() { running.removeAll() }
}

extension UIView {
    /// The first responder among this view and its subviews (a window: everything shown in it, sheets included), if any.
    var codeFirstResponder: UIResponder? {
        if isFirstResponder { return self }
        for view in subviews { if let found = view.codeFirstResponder { return found } }
        return nil
    }
}
