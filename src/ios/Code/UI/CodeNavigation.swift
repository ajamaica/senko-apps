import SwiftUI

/// A quiet line over the editor: a command that needs a running language server (with the way to the server sheet), a
/// lookup that found nothing, a server that doesn't offer something. Never an error alert, never a silent no-op.
struct CodeIntelligenceNotice: Equatable, Identifiable {
    let id = UUID()
    let title: String
    let message: String
    /// Offers "Language server…" (the server sheet).
    let offersServer: Bool
}

/// Go to definition and find references, the per-window back and forward history, and the read-only peek of a file
/// outside the project (Phase 5 Task 7b). Every lookup is the person's own (a key, the keyboard bar, the edit menu, the
/// palette): nothing here is reachable from Senko's tools or the model, and no result, preview or token reaches Senko,
/// logs or analytics. Requests run off the main thread; an answer is used only for the tab and revision it was asked at
/// (a moved buffer drops it quietly). Nothing here plans, starts, restarts or stops a server: with none running, each
/// command says so and offers the server sheet. Android twin: code/ui/CodeNavigation.kt.
extension CodeWorkspaceModel {
    // MARK: Needs a server

    /// The active text tab and its running server's client, or nil after putting up the notice that says what is
    /// missing (and offers the server sheet).
    func requireServer(_ command: CodeCommandID) -> (tab: CodeTab, language: CodeLanguageService, client: UInt64)? {
        guard !closed, let tab = active, tab.kind == .text, tab.buffer != 0, !peekShown else { return nil }
        guard let language, let client = language.servingClient(language: tab.language) else {
            intelligenceNotice = Self.needsServer(command, language: self.language, tab: tab)
            return nil
        }
        return (tab, language, client)
    }

    /// "This needs a language server…": for a language Code has a server row for, or one it has none for.
    static func needsServer(_ command: CodeCommandID, language: CodeLanguageService?, tab: CodeTab) -> CodeIntelligenceNotice {
        let message: String
        if language?.row(forLanguage: tab.language) == nil {
            message = AppLocalized("Code has no language server for \(CodeStatusLine.languageName(tab.language)) files, so this isn’t available here.")
        } else {
            message = AppLocalized("This needs the language server for this file, and it isn’t running. Start it from Language server.")
        }
        return CodeIntelligenceNotice(title: CodeShortcuts.title(command), message: message, offersServer: true)
    }

    /// A refused or failed request, said plainly (a server that stopped meanwhile is the "needs a server" notice).
    func requestProblem(_ command: CodeCommandID, answer: CodeLspAnswer, tab: CodeTab) -> CodeIntelligenceNotice? {
        switch answer {
        case .refused("noServer"):
            // The server runs but doesn't offer this kind of request, or it stopped meanwhile.
            if let language, language.serving(language: tab.language), let row = language.row(forLanguage: tab.language) {
                return CodeIntelligenceNotice(title: CodeShortcuts.title(command),
                                              message: AppLocalized("Not supported by \(CodeVisibleText.plain(row.displayName))."),
                                              offersServer: false)
            }
            return Self.needsServer(command, language: language, tab: tab)
        case .refused, .failed:
            return CodeIntelligenceNotice(title: CodeShortcuts.title(command),
                                          message: AppLocalized("The language server didn’t answer. Try again."), offersServer: false)
        case .result, .notCurrent:
            return nil
        }
    }

    func dismissIntelligenceNotice() {
        if intelligenceNotice != nil { intelligenceNotice = nil }
    }

    // MARK: Definition and references

    /// F12, the keyboard bar's key, the edit menu, the palette: one location opens it; several show the locations panel.
    func goToDefinition() { lookUp(.definitions) }

    /// ⇧F12, the edit menu, the palette: the locations panel.
    func findReferences() { lookUp(.references) }

    private func lookUp(_ kind: CodeLocationsShown.Kind) {
        let command: CodeCommandID = kind == .definitions ? .goToDefinition : .findReferences
        guard let (tab, language, client) = requireServer(command), let caret = tab.selections.first?.head else { return }
        dismissPopups()
        dismissIntelligenceNotice()
        navigationTask?.cancel()
        let id = tab.id, buffer = tab.buffer, revision = tab.revision
        let request: CodeLspKind = kind == .definitions ? .definition : .references(includeDeclaration: true)
        navigationTask = Task { [weak self] in
            let answer = await language.request(buffer: buffer, revision: revision, pos: caret, kind: request)
            // Read off the main thread (2,000 locations with their previews).
            var read: CodeLocationsAnswer?
            if case .result(let json, let answered, let stale) = answer, !stale, answered == revision {
                read = json.isNull ? CodeLocationsAnswer(locations: [])
                    : try? await CodeLanguageService.offMain { json.decode(CodeLocationsAnswer.self) }.get()
            }
            guard let self, !Task.isCancelled, !self.closed else { return }
            // Only for the tab, revision and caret it was asked at: a moved buffer or caret drops it quietly.
            guard let now = self.active, now.id == id, now.revision == revision, now.selections.first?.head == caret,
                  !self.peekShown else { return }
            switch answer {
            case .notCurrent: return
            case .result(_, let answered, let stale) where stale || answered != revision: return
            case .result:
                guard let read else {
                    self.intelligenceNotice = self.requestProblem(command, answer: .failed, tab: now)
                    return
                }
                self.show(read, kind: kind, client: client)
            case .refused, .failed:
                self.intelligenceNotice = self.requestProblem(command, answer: answer, tab: now)
            }
        }
    }

    /// An answer: nothing found is said quietly; one definition opens; several (and every references answer with more
    /// than nothing) show the panel.
    func show(_ answer: CodeLocationsAnswer, kind: CodeLocationsShown.Kind, client: UInt64?) {
        guard !answer.locations.isEmpty else {
            let title = kind == .definitions ? CodeShortcuts.title(.goToDefinition) : CodeShortcuts.title(.findReferences)
            let message = kind == .definitions ? AppLocalized("No definition found here.") : AppLocalized("No references found.")
            intelligenceNotice = CodeIntelligenceNotice(title: title, message: message, offersServer: false)
            return
        }
        if kind == .definitions, answer.locations.count == 1, !answer.truncated, let only = answer.locations.first {
            Task { await navigate(to: only, client: client) }
            return
        }
        locations = CodeLocationsShown(kind: kind, client: client, answer: answer)
    }

    /// Where the person is now (the active project tab and its caret), for the history.
    func currentStep() -> CodeNavigationStep? {
        keepViewState()
        guard let tab = active, tab.kind != .binary else { return nil }
        return CodeNavigationStep(path: tab.path, selection: tab.selections.first ?? CodeSel(caret: CodePos(line: 0, col: 0)),
                                  scrollLine: tab.scrollLine)
    }

    /// Opens `location`: a project file in a tab with the range selected (a step in this window's history), or a file
    /// outside the project in the read-only peek (the person's tap: it reads the file from the machine).
    func navigate(to location: CodeLocation, client: UInt64?) async {
        // Not while a Back or Forward opens its file (its step would be taken for this jump's).
        guard !closed, !travelling else { return }
        dismissIntelligenceNotice()
        let from = currentStep()
        switch location {
        case .project(let path, let range, _):
            await open(path)
            guard !closed, active?.path == path else { return }
            if let from { navigation.leave(from) }
            peekShown = false
            select(anchor: range.start.pos, head: range.end.pos, scrollLine: nil)
        case .external(let token, let name, let range):
            // The step is recorded once the file was read (a peek that fails adds no Back step).
            openPeek(token: token, name: name, range: range, client: client, from: from)
        }
    }

    /// The active tab's selection set to `anchor`…`head` (clamped into its text), scrolled into view, the editor shown.
    func select(anchor: CodePos, head: CodePos, scrollLine: UInt32?) {
        guard let index = activeIndex, let cache = caches[tabs[index].id] else { return }
        func clamp(_ p: CodePos) -> CodePos {
            let line = min(p.line, max(1, cache.lineCount) - 1)
            return CodePos(line: line, col: min(p.col, UInt32(cache.wholeText(line).utf16.count)))
        }
        let selection = CodeSel(anchor: clamp(anchor), head: clamp(head))
        tabSet[index].selections = [selection]
        tabSet[index].scrollLine = scrollLine ?? (selection.head.line > 3 ? selection.head.line - 3 : 0)
        if let view, view.cache === cache {
            view.selections = [selection]
            view.scroll(toLine: tabSet[index].scrollLine)
        }
        showCode()
    }

    // MARK: Back and forward (this window's)

    /// Back (`back`) or forward through the places definitions took the person.
    /// One at a time (a second press while a step opens does nothing). The step moves to the other list only once its
    /// file opened; a step whose file can't be opened (deleted) is dropped, with the open's own notice, and nothing is
    /// added to the other list.
    func travel(back: Bool) async {
        guard !closed, !travelling else { return }
        guard let step = back ? navigation.back.last : navigation.forward.last else { return }
        travelling = true
        defer { travelling = false }
        let current = currentStep()
        dismissIntelligenceNotice()
        await open(step.path)
        guard !closed else { return }
        guard active?.path == step.path else {
            // Its file is gone (`open` said why): the step goes, so Back and Forward reach the others.
            if (back ? navigation.back.last : navigation.forward.last) == step { navigation.drop(back: back) }
            return
        }
        _ = back ? navigation.goBack(from: current) : navigation.goForward(from: current)
        peekShown = false
        select(anchor: step.selection.anchor, head: step.selection.head, scrollLine: step.scrollLine)
    }

    // MARK: The peek (a file outside the project)

    /// The person tapped a location outside the project: its tab shows at once (reading…), the file is read on the
    /// machine off the main thread (`SE_LSP_PEEK`, by the location's token only), then shown read-only as plain text.
    func openPeek(token: String, name: String, range: CodeLspRange, client: UInt64?, from: CodeNavigationStep? = nil) {
        guard !closed else { return }
        peekTask?.cancel()
        dismissPopups()
        keepViewState()
        let tab = CodePeekTab(name: name, range: range, state: .loading)
        peek = tab
        peekShown = true
        showCode()
        let id = tab.id
        guard let language, let client else {
            peek?.state = .failed(Self.peekProblem("noServer"))
            return
        }
        peekTask = Task { [weak self] in
            let outcome = await language.peek(client: client, token: token)
            let state: CodePeekTab.State
            switch outcome {
            case .closed: return
            case .refused(let code): state = .failed(Self.peekProblem(code))
            case .read(_, let text):
                // Escaped once, off the main thread (up to 1 MiB).
                guard case .success(let shown) = await CodeLanguageService.offMain({ CodePeekTab.shown(text, range: range) }) else { return }
                state = .ready(lines: shown.lines, selection: shown.selection)
            }
            guard let self, !Task.isCancelled, !self.closed, self.peek?.id == id else { return }
            if case .ready = state, let from { self.navigation.leave(from) }
            self.peek?.state = state
        }
    }

    /// Why a file outside the project couldn't be shown.
    static func peekProblem(_ code: String) -> String {
        switch code {
        case "noServer": AppLocalized("The language server that found this file has stopped, so Code can’t read it now.")
        case "limit": AppLocalized("This file is larger than 1 MB, so Code doesn’t show it.")
        case "binary": AppLocalized("This file isn’t text, so Code doesn’t show it.")
        case "notFile": AppLocalized("This isn’t a file Code can show.")
        default: AppLocalized("Code couldn’t read this file from the build machine.")
        }
    }

    /// The peek's tab shown again.
    func showPeek() {
        guard peek != nil, !peekShown else { return }
        keepViewState()
        dismissPopups()
        peekShown = true
    }

    /// The peek's tab closed: its text is gone.
    func closePeek() {
        peekTask?.cancel()
        peekTask = nil
        peek = nil
        if peekShown { peekShown = false }
        bindView()
    }

    /// The project closes: lookups stop, the panel and the peek go.
    func closeIntelligence() {
        clearLightbulb()
        navigationTask?.cancel()
        navigationTask = nil
        locations = nil
        intelligenceNotice = nil
        peekTask?.cancel()
        peekTask = nil
        peek = nil
        peekShown = false
    }
}

/// The notice over the editor: what the command was, why it did nothing, and (with no running server) the way to the
/// server sheet. Every button has its icon and label. `code.notice`.
struct CodeIntelligenceNoticeBar: View {
    let notice: CodeIntelligenceNotice
    let openServer: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: notice.offersServer ? "server.rack" : "info.circle").foregroundStyle(SenkoColor.ember)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: notice.title).senkoType(.footnote, emphasis: true)
                        .foregroundStyle(SenkoColor.ink)
                    Text(verbatim: notice.message).senkoType(.footnote)
                        .foregroundStyle(SenkoColor.ink).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("code.notice.message")
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if notice.offersServer {
                    Button(action: openServer) { Label("Language server…", systemImage: "server.rack") }
                        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false, emberLabel: true))
                        .accessibilityIdentifier("code.notice.server")
                }
                Button(action: close) { Label("Close", systemImage: "xmark") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    .accessibilityIdentifier("code.notice.close")
            }
            .senkoType(.footnote, emphasis: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.raised)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.notice")
    }
}
