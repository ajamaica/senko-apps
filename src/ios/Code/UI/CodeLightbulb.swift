import SwiftUI

/// The gutter's lightbulb: the caret's line has code actions the person can choose.
struct CodeLightbulb: Equatable {
    let tab: CodeTab.ID
    let revision: UInt64
    let line: UInt32
    /// The line's end when asked: the range asked about is (line, 0)…(line, endCol), for the bulb and its list alike.
    var endCol: UInt32 = 0
    /// The line's diagnostics when asked: the bulb is asked again when they change (final fix wave, ruling 2), never for
    /// a diagnostics update that left this line as it was.
    var marks: [CodeDiagnosticMark] = []

    var range: CodeSel { CodeSel(anchor: CodePos(line: line, col: 0), head: CodePos(line: line, col: endCol)) }
}

/// The lightbulb in the gutter (Phase 5 Task 9b, fix round 1): when the caret settles on a line, a running server is
/// asked once for that line's code actions (debounced, off the main thread, a newer line cancelling the older ask);
/// if any can be chosen, a lightbulb shows beside the line, and tapping it opens the same code-actions list ⌘. opens.
/// Nothing is asked with no running server, while the peek shows, or per keystroke; an answer is used only for the tab,
/// revision and line it was asked for. Android twin: code/ui/CodeLightbulb.kt.
extension CodeWorkspaceModel {
    static let lightbulbDebounce: Duration = .milliseconds(400)

    /// The caret moved, a command ran or the tab changed: the lightbulb follows the caret's line.
    func lightbulbSoon() {
        guard !closed, !peekShown, serverRunning, let tab = active, tab.kind == .text, tab.buffer != 0,
              tab.selections.count == 1, let caret = tab.selections.first?.head, let language, let cache = caches[tab.id] else {
            return clearLightbulb()
        }
        let key = CodeLightbulb(tab: tab.id, revision: tab.revision, line: caret.line,
                                endCol: UInt32(cache.wholeText(caret.line).utf16.count),
                                marks: diagnostics.marks(tab.path).filter { $0.start.line <= caret.line && caret.line <= $0.end.line })
        syncLightbulbView()
        if lightbulb == key || lightbulbAsked == key { return }
        if lightbulb != nil { lightbulb = nil }
        lightbulbTask?.cancel()
        lightbulbAsked = key
        let end = key.range.head
        let buffer = tab.buffer
        lightbulbTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.lightbulbDebounce) } catch { return }
            guard !Task.isCancelled else { return }
            let answer = await language.request(buffer: buffer, revision: key.revision, pos: key.range.anchor,
                                                kind: .codeActions(end: end, only: []))
            var choosable = false
            if case .result(let json, let answered, let stale) = answer, !stale, answered == key.revision {
                choosable = (try? await CodeLanguageService.offMain { (CodeCodeAction.list(json) ?? []).contains(where: \.choosable) }.get()) ?? false
            }
            guard let self, !Task.isCancelled, self.lightbulbAsked == key, let now = self.active, now.id == key.tab,
                  now.revision == key.revision, now.selections.first?.head.line == key.line, !self.peekShown else { return }
            self.lightbulb = choosable ? key : nil
        }
    }

    func clearLightbulb() {
        lightbulbTask?.cancel()
        lightbulbTask = nil
        lightbulbAsked = nil
        if lightbulb != nil { lightbulb = nil }
        syncLightbulbView()
    }

    /// The text view's lane (while a server serves the shown file) and its bulb's line.
    func syncLightbulbView() {
        guard let view else { return }
        let lane = !closed && !peekShown && serverRunning
        if view.showsLightbulbLane != lane { view.showsLightbulbLane = lane }
        let line = lightbulb.flatMap { $0.tab == activeTab ? Int($0.line) : nil }
        if view.lightbulbLine != line { view.lightbulbLine = line }
    }

    /// The lightbulb was tapped: the code-actions list for the caret's line.
    func openLightbulb() {
        guard let shown = lightbulb, shown.tab == activeTab, active?.selections.first?.head.line == shown.line else { return }
        // The very range the bulb's own question used: the list shows what made the bulb show.
        startCodeActions(range: shown.range)
    }
}
