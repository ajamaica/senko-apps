import Foundation
import Observation

/// In-file find and replace (⌘F, ⌘⌥F, the bar's Find key): SE_FIND on the active tab's live buffer, saved or not, 150 ms
/// after the last change to the query or an option; every match is highlighted in the editor, ↑/↓ (Return, Shift+Return)
/// select them in turn. Replace changes the current match through SE_COMMAND (one undo step); Replace all goes through
/// SE_REPLACE_ALL on the open file (one undo step). With Regex on, `$1` and `${name}` expand per match, as the engine
/// does. Android twin: code/ui/CodeFindBar.kt.
@MainActor @Observable
final class CodeFindModel {
    private(set) var isOpen = false
    /// The replace row shows (⌘⌥F, or its toggle).
    var showsReplace = false
    var query = "" { didSet { if query != oldValue { changed() } } }
    var replacement = "" { didSet { if replacement != oldValue, showsReplace, regex { changed() } } }
    var caseSensitive = false { didSet { if caseSensitive != oldValue { changed() } } }
    var wholeWord = false { didSet { if wholeWord != oldValue { changed() } } }
    var regex = false { didSet { if regex != oldValue { changed() } } }
    private(set) var matches: [CodeFindMatch] = []
    private(set) var current: Int?
    private(set) var truncated = false
    /// A pattern the engine refused: shown under the field.
    private(set) var error: String?
    /// Bumped to put the keys in the query field.
    private(set) var focusRequest = 0

    @ObservationIgnored private let workspace: CodeWorkspaceModel
    /// The editor the matches show in (`CodeCommands.view`).
    @ObservationIgnored var view: () -> CodeTextView? = { nil }
    @ObservationIgnored private var debounce: Task<Void, Never>?
    /// The buffer and revision the matches were found in.
    @ObservationIgnored private var foundAt: (buffer: UInt64, revision: UInt64)?
    /// The refresh running now; the next one waits for it.
    @ObservationIgnored private var running: Task<Void, Never>?

    init(workspace: CodeWorkspaceModel) {
        self.workspace = workspace
    }

    /// "2 of 3", "No results", or nothing before a query.
    var countText: String {
        if query.isEmpty { return "" }
        if matches.isEmpty { return AppLocalized("No results") }
        return AppLocalized("\((current ?? 0) + 1) of \(matches.count)")
    }

    /// Replace needs matches found in the tab's current revision: a find that gave up on a moving buffer leaves old
    /// ranges, which are never replaced.
    var canReplace: Bool {
        guard let tab = workspace.active, tab.kind == .text, tab.notice != .recovered, !matches.isEmpty, let foundAt else { return false }
        return foundAt.buffer == tab.buffer && foundAt.revision == tab.revision
    }

    // MARK: Showing

    /// Shows the bar (with the replace row for ⌘⌥F) and puts the keys in its field. A one-line selection becomes the
    /// query.
    func open(replace: Bool) {
        if replace { showsReplace = true }
        if let view = view(), let primary = view.selections.first, !primary.isCaret, primary.start.line == primary.end.line,
           let selected = view.text(in: CodeTextRange(primary.start, primary.end)), !selected.isEmpty {
            query = selected
        }
        isOpen = true
        focusRequest += 1
        Task { await refresh() }
    }

    /// Escape, ✕: the highlights go and the editor gets the keys back.
    func close() {
        debounce?.cancel()
        isOpen = false
        matches = []
        current = nil
        error = nil
        show()
        if let view = view(), view.window != nil { _ = view.becomeFirstResponder() }
    }

    // MARK: Finding

    /// The query or an option changed: find again a moment later and show the current match.
    private func changed(reveal: Bool = true) {
        guard isOpen else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled else { return }
            await self.refresh(reveal: reveal)
        }
    }

    /// The buffer changed (typing, undo, another tab): the matches follow it, the selection stays.
    func bufferChanged() { changed(reveal: false) }

    /// Runs SE_FIND now, off the main thread, and keeps the current match at or after the caret; `reveal` selects it
    /// and scrolls to it. An answer for a revision the tab has moved past (typing meanwhile) is dropped and asked again;
    /// so is one a newer refresh overtook.
    func refresh(reveal: Bool = false) async {
        debounce?.cancel()
        debounce = nil
        // One at a time, in order: the newest one asked lands last.
        let previous = running
        let task = Task { @MainActor [weak self] in
            await previous?.value
            await self?.find(reveal: reveal, tries: 3)
        }
        running = task
        await task.value
        if running == task { running = nil }
    }

    private func find(reveal: Bool, tries: Int) async {
        foundAt = nil
        guard isOpen, !query.isEmpty, let session = workspace.session, let tab = workspace.active, tab.kind != .binary,
              tab.buffer != 0 else {
            matches = []
            current = nil
            error = nil
            show()
            return
        }
        let request = CodeQuery(pattern: query, regex: regex, caseSensitive: caseSensitive, wholeWord: wholeWord)
        let buffer = tab.buffer, replacement = showsReplace ? replacement : nil
        let result = await CodeWorkspaceModel.offMain { try session.find(buffer: buffer, query: request, replacement: replacement) }
        guard let now = workspace.active, now.id == tab.id, now.buffer == buffer else {
            if tries > 0 { await find(reveal: reveal, tries: tries - 1) }
            return
        }
        switch result {
        case .success(let found):
            guard found.revision == now.revision else {
                if tries > 0 { await find(reveal: reveal, tries: tries - 1) }
                return
            }
            matches = found.matches
            foundAt = (buffer, found.revision)
            truncated = found.truncated
            error = nil
        case .failure(let error):
            matches = []
            truncated = false
            self.error = CodeSearchModel.message(for: error, regex: regex)
        }
        let caret = view()?.selections.first?.start ?? tab.selections.first?.start ?? CodePos(line: 0, col: 0)
        current = matches.isEmpty ? nil : (matches.firstIndex { $0.start >= caret } ?? 0)
        show()
        if reveal, let current, let view = view() { view.showFindMatch(matches[current]) }
    }

    func next() { step(1) }

    func previous() { step(-1) }

    private func step(_ by: Int) {
        guard !matches.isEmpty else { return }
        current = ((current ?? -by) + by + matches.count) % matches.count
        show()
        if let current, let view = view() { view.showFindMatch(matches[current]) }
    }

    /// The highlights in the editor.
    private func show() {
        guard let view = view() else { return }
        view.findMatches = isOpen ? matches : []
        view.findCurrent = isOpen ? current : nil
    }

    // MARK: Replacing

    /// A change still waiting for its refresh (the replacement or query just typed), or a buffer that moved on since the
    /// matches were found: find again first, so a replace never uses old ranges or an old expansion.
    private func refreshIfStale() async {
        guard let tab = workspace.active else { return }
        if debounce != nil || foundAt?.buffer != tab.buffer || foundAt?.revision != tab.revision { await refresh() }
    }

    /// Replaces the current match (one undo step), then the next match is current.
    func replaceOne() async {
        await refreshIfStale()
        guard canReplace, let index = current, let view = view() else { return }
        let match = matches[index]
        let text = regex ? (match.replacement ?? replacement) : replacement
        view.discardMarkedText()
        view.selections = [CodeSel(anchor: match.start, head: match.end)]
        view.perform(text.isEmpty ? .deleteBackward : .insert(text))
        await refresh()
        // The next match after the replaced text.
        if !matches.isEmpty, let caret = view.selections.first?.head {
            current = matches.firstIndex { $0.start >= caret } ?? 0
            show()
        }
    }

    /// Replaces every match in the file as one undo step (SE_REPLACE_ALL on the open file).
    func replaceAll() async {
        await refreshIfStale()
        guard canReplace, let tab = workspace.active else { return }
        view()?.discardMarkedText()
        let request = CodeQuery(pattern: query, regex: regex, caseSensitive: caseSensitive, wholeWord: wholeWord)
        do {
            _ = try workspace.replaceOpen(request, with: replacement, files: [tab.path])
        } catch {
            self.error = CodeFailure.message(for: error)
        }
        await refresh()
    }
}
