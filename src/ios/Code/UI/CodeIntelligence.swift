import SwiftUI

/// A running server's completion list in the editor.
struct CodeCompletionShown: Equatable {
    let tab: CodeTab.ID
    let buffer: UInt64
    /// The list and the revision it was made for (only an accept at that revision applies).
    var model: CodeCompletionModel
    /// The caret the list stands at now (it follows identifier typing until the list is asked again).
    var caret: CodePos
    /// The rows shown, filtered by the identifier before the caret.
    var shown: [CodeCompletionItem]
    var selected: Int
    var incomplete: Bool
    /// Which list this is (`completionLists`): a refilter lands only on the list it was made from.
    var list = 0
    /// The rows are being refiltered for the typing off the main thread (final fix wave, ruling 4): nothing in it can be
    /// accepted until they land.
    var refiltering = false

    /// Rows on screen at once (the rest scroll).
    static let maxRows = 8
    /// Rows kept at most (a list is up to 2,000 items; nobody scrolls past this).
    static let maxKept = 200
}

/// A server's list read and filtered off the main thread, ready to show.
struct CodePreparedCompletion: Sendable {
    let model: CodeCompletionModel
    let incomplete: Bool
    let shown: [CodeCompletionItem]
}

/// An accepted row waiting for its resolve: bound to the tab, the revision and the caret the list was made for. Any
/// caret move, edit, tab change or dismissal cancels it, and the answer applies only if all three are still the same.
struct CodePendingAccept: Equatable {
    let tab: CodeTab.ID
    let revision: UInt64
    let caret: CodePos
}

/// A running server's signature help, over the caret.
struct CodeSignatureShown: Equatable {
    let tab: CodeTab.ID
    let revision: UInt64
    /// The line the call is on: the banner goes when the caret leaves it.
    let line: UInt32
    let help: CodeSignatureHelp
}

/// The hover card: the server's answer at `pos` (none without a server) and the diagnostics there.
struct CodeHoverShown: Equatable {
    let tab: CodeTab.ID
    let revision: UInt64
    let pos: CodePos
    var hover: CodeHover?
    /// `hover`'s parts as shown, made once when the answer came (`CodeHoverCard.rows`).
    var rows: [CodeHoverCard.Row] = []
    var diagnostics: [CodeDiagnostic]
    var loading: Bool
    /// Shown for a pointer resting on the text (it goes when the pointer moves on), not the Info key.
    var pointer = false
}

/// Completion, signature help, hover and diagnostics in the editor (Phase 5 Tasks 5b and 6a). Every request is made after
/// the typing command has returned its revision, off the main thread (`CodeLanguageService.request`), and only to a server
/// the person's tap started; an answer for another tab or an older revision is dropped. A slow or silent server never
/// holds a keystroke: typing runs in the engine synchronously and the requests run beside it. With no server running,
/// completion is the device's word list, and there is no signature help, no hover from a server and no diagnostics.
/// Everything a server says is shown plain (`CodeServerText`). Nothing here plans, starts, restarts or stops a server.
/// Android twin: code/ui/CodeIntelligence.kt.
extension CodeWorkspaceModel {
    static let completionDebounce: Duration = .milliseconds(150)
    /// After an edit to a file with diagnostics, they are read again this soon (the engine moves them with the text).
    static let diagnosticsDebounce: Duration = .milliseconds(100)

    /// Whether the active tab's language has a running server (the person's tap started it).
    var serverRunning: Bool {
        guard let tab = active, tab.kind == .text, let language else { return false }
        return language.serving(language: tab.language)
    }

    /// A typed command ran (its revision is in the tab): what it asks of the editor's intelligence.
    func intelligenceAfter(_ command: CodeCommand) {
        if hover != nil { hover = nil }
        signatureAfter(command)
        if serverRunning {
            if words != nil || wordTask != nil { dismissWords() }
            completionAfter(command)
        } else {
            closeCompletion()
            wordCompletionAfter(command)
        }
        if !diagnostics.all.isEmpty { refreshDiagnosticsSoon() }
        lightbulbSoon()
    }

    // MARK: Completion

    /// Whether a completion list (a server's or the device's words) shows: Return and Tab accept, arrows move, Esc closes.
    var popupShowing: Bool { completion != nil || words != nil }

    private func closeCompletion() {
        completionTask?.cancel()
        completionTask = nil
        completionRefilter?.cancel()
        completionRefilter = nil
        pendingAccept = nil
        if completion != nil { completion = nil }
    }

    /// A caret move, an edit or a tab change: an accept waiting for its resolve is dropped.
    func cancelPendingAccept() {
        guard pendingAccept != nil else { return }
        pendingAccept = nil
        completionTask?.cancel()
        completionTask = nil
    }

    private func completionAfter(_ command: CodeCommand) {
        completionTask?.cancel()
        completionTask = nil
        guard let tab = active, tab.selections.count == 1, let sel = tab.selections.first, sel.anchor == sel.head,
              let cache = caches[tab.id] else { return closeCompletion() }
        let caret = sel.head
        let (_, prefix) = CodeCompletionModel.prefix(in: cache.wholeText(caret.line), col: caret.col)
        guard case .insert(let typed) = command else { return closeCompletion() }
        if CodeCompletionModel.keeps(afterTyping: typed) {
            // The list follows the typing (filtered by the longer identifier) until the new one comes; it applies nothing
            // meanwhile (its revision is old). A list is asked from the second identifier character.
            // The refilter of up to 2,000 items runs off the main thread (final fix wave, ruling 4: it cost about 22 ms
            // per key on the main thread); the old rows stay on screen meanwhile and can't be accepted.
            if var shown = completion, shown.tab == tab.id {
                shown.caret = caret
                shown.refiltering = true
                completion = shown
                refilterCompletion(shown, prefix: prefix)
            }
            guard completion != nil || prefix.count >= CodeWordSuggestions.minPrefix else { return }
            askCompletion(tab: tab, caret: caret, prefix: prefix, after: Self.completionDebounce)
        } else if Self.triggers(typed) {
            if completion != nil { completion = nil }
            askCompletion(tab: tab, caret: caret, prefix: prefix, after: Self.completionDebounce)
        } else {
            closeCompletion()
        }
    }

    #if DEBUG
    /// Tests: a refilter waits this long before it starts (to land late on purpose).
    nonisolated(unsafe) static var refilterDelayForTests: Duration?
    #endif

    /// Refilters `shown`'s list for `prefix` off the main thread. It lands only on that same list at that same caret (a
    /// newer list, a caret move or a close since: dropped); a newer refilter cancels this one.
    private func refilterCompletion(_ shown: CodeCompletionShown, prefix: String) {
        completionRefilter?.cancel()
        let model = shown.model, list = shown.list, caret = shown.caret
        completionRefilter = Task { [weak self] in
            #if DEBUG
            if let delay = Self.refilterDelayForTests { try? await Task.sleep(for: delay) }
            #endif
            let rows = try? await CodeLanguageService.offMain {
                Array(model.filtered(prefix: prefix).prefix(CodeCompletionShown.maxKept))
            }.get()
            guard let self, !Task.isCancelled, let rows, var now = self.completion, now.list == list, now.caret == caret else { return }
            now.shown = rows
            now.selected = 0
            now.refiltering = false
            self.completion = rows.isEmpty ? nil : now
        }
    }

    /// A server's own trigger characters aren't in the engine's answers; `.` (member access) is the one every catalogue
    /// language uses.
    static func triggers(_ typed: String) -> Bool { typed == "." }

    /// Asks the server for the active tab's list at `caret` after `delay` (a newer ask cancels this one and its request).
    private func askCompletion(tab: CodeTab, caret: CodePos, prefix: String, after delay: Duration) {
        completionTask?.cancel()
        let id = tab.id, buffer = tab.buffer, revision = tab.revision
        completionTask = Task { [weak self] in
            if delay > .zero { do { try await Task.sleep(for: delay) } catch { return } }
            guard let self, !Task.isCancelled, let language = self.language else { return }
            let answer = await language.request(buffer: buffer, revision: revision, pos: caret, kind: .completion)
            guard !Task.isCancelled else { return }
            // Read off the main thread (an answer can be 2 MiB).
            // Read and filtered off the main thread (an answer can be 2 MiB and 2,000 items).
            var prepared: CodePreparedCompletion?
            if case .result(let json, let answered, let stale) = answer, !stale, answered == revision {
                prepared = try? await CodeLanguageService.offMain { () -> CodePreparedCompletion? in
                    guard let list = json.decode(CodeCompletionList.self) else { return nil }
                    var model = CodeCompletionModel()
                    model.update(items: list.items, requestedAt: revision, prefix: prefix)
                    return CodePreparedCompletion(model: model, incomplete: list.incomplete,
                                                  shown: Array(model.filtered(prefix: prefix).prefix(CodeCompletionShown.maxKept)))
                }.get() ?? nil
            }
            guard !Task.isCancelled else { return }
            self.showCompletion(prepared, tab: id, buffer: buffer, revision: revision, caret: caret)
        }
    }

    /// An answer shows only for the tab, revision and caret it was asked for: an older one never replaces a newer list.
    private func showCompletion(_ prepared: CodePreparedCompletion?, tab id: CodeTab.ID, buffer: UInt64, revision: UInt64,
                                caret: CodePos) {
        guard let now = active, now.id == id, now.revision == revision, now.selections.first?.head == caret else { return }
        // A new list: a refilter of the old one never lands on it.
        completionRefilter?.cancel()
        completionRefilter = nil
        guard let prepared else {
            if completion != nil { completion = nil }
            return
        }
        completionLists += 1
        completion = prepared.shown.isEmpty ? nil
            : CodeCompletionShown(tab: id, buffer: buffer, model: prepared.model, caret: caret, shown: prepared.shown,
                                  selected: 0, incomplete: prepared.incomplete, list: completionLists)
    }

    /// The list is asked again for the active tab as it is now (after a dropped accept).
    private func askCompletionAgain() {
        guard serverRunning, let tab = active, tab.selections.count == 1, let caret = tab.selections.first?.head,
              let cache = caches[tab.id] else { return }
        let (_, prefix) = CodeCompletionModel.prefix(in: cache.wholeText(caret.line), col: caret.col)
        askCompletion(tab: tab, caret: caret, prefix: prefix, after: .zero)
    }

    /// Return or Tab while a list shows: the selected row goes in. False when no list shows (the key does what it always
    /// does).
    @discardableResult
    func acceptSelected() -> Bool {
        let tab = active
        if let shown = completion {
            // A list still following the typing (made for an older revision, or being refiltered) can't apply: it closes
            // and the key does what it always does.
            guard !shown.refiltering, tab?.id == shown.tab, tab?.revision == shown.model.requestedAt, tab?.selections.first?.head == shown.caret else {
                closeCompletion()
                return false
            }
            acceptCompletion(shown.selected)
            return true
        }
        if let shown = words, shown.words.indices.contains(shown.selected) {
            guard tab?.id == shown.tab, tab?.revision == shown.revision, tab?.selections.first?.head == shown.end else {
                dismissWords()
                return false
            }
            acceptWord(shown.words[shown.selected])
            return true
        }
        return false
    }

    /// Accepts the server list's row `index`: resolved first when the item has a handle (an evicted handle asks for the
    /// list again), then applied as one SE_EDIT at the list's revision; a moved buffer applies nothing and asks again.
    func acceptCompletion(_ index: Int) {
        guard let shown = completion, !shown.refiltering, shown.shown.indices.contains(index), let tab = active,
              tab.id == shown.tab else {
            return closeCompletion()
        }
        let item = shown.shown[index]
        closeCompletion()
        let bound = CodePendingAccept(tab: shown.tab, revision: shown.model.requestedAt, caret: shown.caret)
        guard bound.revision == tab.revision, tab.selections == [CodeSel(caret: bound.caret)] else { return askCompletionAgain() }
        guard let handle = item.resolve, let language else { return apply(item, bound: bound) }
        pendingAccept = bound
        completionTask = Task { [weak self] in
            let answer = await language.request(buffer: shown.buffer, revision: bound.revision, pos: bound.caret,
                                                kind: .completionResolve(handle))
            // Cancelled (a caret move, an edit, another tab, a dismissal), or another accept since: nothing.
            guard let self, !Task.isCancelled, self.pendingAccept == bound else { return }
            self.pendingAccept = nil
            switch answer {
            case .result(let json, let answered, let stale) where !stale && answered == bound.revision:
                self.apply(json.decode(CodeCompletionItem.self) ?? item, bound: bound)
            case .result, .notCurrent, .refused("badRequest"):
                // A moved buffer, or a handle the engine no longer has (evicted): the list again.
                self.askCompletionAgain()
            case .refused, .failed:
                // The server doesn't resolve items, or didn't in time: the item as it was listed, where it was listed.
                self.apply(item, bound: bound)
            }
        }
    }

    /// Applies `item` as one SE_EDIT (its auto-import edits with it: one undo step) through the engine, only if the tab
    /// is still at `listRevision` and the item's range is where the engine said; else nothing and the list is asked
    /// again.
    private func apply(_ item: CodeCompletionItem, bound: CodePendingAccept) {
        pendingAccept = nil
        // Only where the list was made: the same tab, the same caret (a caret anywhere else drops the accept).
        guard !closed, let session, let index = activeIndex, tabs[index].id == bound.tab, tabs[index].kind == .text,
              tabs[index].notice != .recovered, tabs[index].selections == [CodeSel(caret: bound.caret)],
              let view, let cache = caches[bound.tab], view.cache === cache else { return }
        let tab = tabs[index], caret = bound.caret
        guard let edits = CodeCompletionModel.edits(for: item, caret: caret, revision: tab.revision, listRevision: bound.revision,
                                                    line: cache.wholeText(caret.line)) else { return askCompletionAgain() }
        view.discardMarkedText()
        let result: CodeCommandResult
        do {
            result = try view.hostChange { try session.edit(buffer: tab.buffer, revision: tab.revision, edits: edits, origin: .user) }
        } catch {
            // The buffer moved under it (or the engine refused): nothing changed.
            return askCompletionAgain()
        }
        let selection = CodeCompletionModel.selection(for: item, edits: edits) ?? result.selections.first ?? CodeSel(caret: caret)
        tabSet[index].revision = result.revision
        tabSet[index].dirty = true
        tabSet[index].preview = false
        tabSet[index].selections = [selection]
        if case .saveFailed = tabSet[index].notice { tabSet[index].notice = nil }
        if let changed = result.changed { cache.apply(changed) }
        view.hostChange { view.engineChanged(selections: [selection], changed: result.changed) }
        if result.changed == nil { view.documentChanged() }
        autosave.touched()
        senko?.refreshContextLine()
        if !diagnostics.all.isEmpty { refreshDiagnosticsSoon() }
    }

    /// ↑ / ↓ in the list.
    func moveSelection(by step: Int) {
        if var shown = completion {
            shown.selected = min(max(0, shown.selected + step), shown.shown.count - 1)
            completion = shown
        } else if var shown = words {
            shown.selected = min(max(0, shown.selected + step), shown.words.count - 1)
            words = shown
        }
    }

    /// Esc: the list, the signature banner and the hover card close. True when one was showing.
    @discardableResult
    func dismissPopups() -> Bool {
        let any = popupShowing || signature != nil || hover != nil
        closeCompletion()
        dismissWords()
        signatureTask?.cancel()
        signatureTask = nil
        if signature != nil { signature = nil }
        hoverTask?.cancel()
        hoverTask = nil
        if hover != nil { hover = nil }
        return any
    }

    // MARK: Signature help

    /// `(` and `,` ask for signature help (a running server only); `)` hides it, as do Esc, another tab and the caret
    /// leaving the call's line. Shown only for the tab and revision it was asked for.
    private func signatureAfter(_ command: CodeCommand) {
        let typed: String?
        switch command {
        case .insert(let text): typed = text
        case .insertPair(let open, _): typed = open
        default: typed = nil
        }
        if typed?.contains(")") == true || !serverRunning {
            signatureTask?.cancel()
            if signature != nil { signature = nil }
            return
        }
        guard let tab = active, let caret = tab.selections.first?.head else { return }
        if let shown = signature, shown.tab != tab.id || shown.line != caret.line { signature = nil }
        guard let typed, typed.contains("(") || typed.contains(","), let language else { return }
        signatureTask?.cancel()
        let id = tab.id, buffer = tab.buffer, revision = tab.revision
        signatureTask = Task { [weak self] in
            let answer = await language.request(buffer: buffer, revision: revision, pos: caret, kind: .signatureHelp)
            guard let self, !Task.isCancelled, let now = self.active, now.id == id, now.revision == revision else { return }
            if case .result(let json, let answered, let stale) = answer, !stale, answered == revision,
               let help = json.decode(CodeSignatureHelp.self), help.shown != nil {
                self.signature = CodeSignatureShown(tab: id, revision: revision, line: caret.line, help: help)
            } else if self.signature != nil {
                self.signature = nil
            }
        }
    }

    // MARK: Hover

    /// The keyboard bar's Info key (`pos` nil: at the caret) or a pointer resting on the text (`pointer`): the card with a
    /// running server's answer there, if any, and the diagnostics there.
    func showHover(at pos: CodePos? = nil, pointer: Bool = false) {
        guard let tab = active, tab.kind != .binary, tab.buffer != 0, let at = pos ?? tab.selections.first?.head else { return }
        // A pointer resting on the text while the person types never closes their list.
        if pointer, popupShowing { return }
        closeCompletion()
        dismissWords()
        let running = serverRunning
        hover = CodeHoverShown(tab: tab.id, revision: tab.revision, pos: at, hover: nil,
                               diagnostics: diagnostics.at(path: tab.path, pos: at), loading: running, pointer: pointer)
        hoverTask?.cancel()
        hoverTask = nil
        guard running, let language else { return }
        let id = tab.id, buffer = tab.buffer, revision = tab.revision
        hoverTask = Task { [weak self] in
            let answer = await language.request(buffer: buffer, revision: revision, pos: at, kind: .hover)
            // Read and made plain once, off the main thread (64 KiB of text takes a while to escape).
            var read: (hover: CodeHover, rows: [CodeHoverCard.Row])?
            if case .result(let json, let answered, let stale) = answer, !stale, answered == revision {
                read = try? await CodeLanguageService.offMain { json.decode(CodeHover.self).map { ($0, CodeHoverCard.rows($0)) } }.get()
            }
            guard let self, !Task.isCancelled, var shown = self.hover, shown.tab == id, shown.pos == at,
                  shown.revision == revision, self.active?.revision == revision else { return }
            shown.hover = read?.hover
            shown.rows = read?.rows ?? []
            shown.loading = false
            self.hover = shown
        }
    }

    /// The pointer moved on: a card it showed goes.
    func pointerMoved(to pos: CodePos?) {
        guard let shown = hover, shown.pointer, shown.pos != pos else { return }
        hoverTask?.cancel()
        hover = nil
    }

    // MARK: Diagnostics

    /// The diagnostics changed (an event, a server started or stopped): read them again, off the main thread. One read
    /// at a time (final fix wave, ruling 2): while one runs, another ask only marks that one more read follows it (after
    /// `diagnosticsDebounce`), so a server that keeps publishing never piles whole-project reads up, and every read
    /// that starts lands. With no server running they are simply absent; nothing is asked. The lightbulb follows when a
    /// read lands (it asks again only if the caret line's diagnostics changed: its key says so).
    func refreshDiagnostics() {
        diagnosticsTask?.cancel()
        diagnosticsTask = nil
        diagnostics.openPaths = tabs.map(\.path)
        guard !closed, let language, language.clients.values.contains(where: { $0.state.isRunning }) else {
            // A read still running lands on nothing.
            diagnosticsGeneration += 1
            diagnosticsAgain = false
            diagnostics.set(nil)
            showDiagnosticMarks()
            // A server stopped: the lightbulb's lane and its ask follow.
            return lightbulbSoon()
        }
        if diagnosticsReading {
            diagnosticsAgain = true
            return
        }
        diagnosticsReading = true
        let generation = diagnosticsGeneration
        Task { [weak self] in
            let answer = await language.diagnostics()
            guard let self else { return }
            self.diagnosticsReading = false
            guard !self.closed else { return }
            if generation == self.diagnosticsGeneration {
                self.diagnostics.set(answer)
                self.showDiagnosticMarks()
                self.lightbulbSoon()
            }
            if self.diagnosticsAgain {
                self.diagnosticsAgain = false
                self.refreshDiagnosticsSoon()
            }
        }
    }

    /// After an edit to a file with diagnostics: read them again shortly (the engine has moved them with the text).
    func refreshDiagnosticsSoon() {
        diagnosticsTask?.cancel()
        diagnosticsTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.diagnosticsDebounce) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.refreshDiagnostics()
        }
    }

    /// The active tab's underlines and gutter dots.
    func showDiagnosticMarks() {
        diagnostics.openPaths = tabs.map(\.path)
        let marks = active.map { diagnostics.marks($0.path) } ?? []
        if view?.diagnosticMarks != marks { view?.diagnosticMarks = marks }
    }

    /// Problems: the editor at `diagnostic`, its file opened if needed.
    func jump(to diagnostic: CodeDiagnostic) async {
        if active?.path != diagnostic.path { await open(diagnostic.path) }
        guard active?.path == diagnostic.path else { return }
        jump(to: diagnostic.start)
    }
}

extension CodeTextView {
    /// A change the keyboard didn't make (an accepted completion): announced to the input delegate around `body`.
    @discardableResult
    func hostChange<T>(_ body: () throws -> T) rethrows -> T {
        inputDelegate?.selectionWillChange(self)
        inputDelegate?.textWillChange(self)
        defer {
            inputDelegate?.textDidChange(self)
            inputDelegate?.selectionDidChange(self)
        }
        return try body()
    }
}
