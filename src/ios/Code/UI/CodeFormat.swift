import SwiftUI

/// The editor's indent for a file, as the engine indents it (`languages.rs` `Language::indent`): Go uses a tab; the web,
/// data and shell languages two spaces; the rest four. A format request carries these (`tabSize`, `insertSpaces`).
/// Android twin: code/core/CodeIndent.kt.
enum CodeIndent {
    static func settings(forLanguage language: String) -> (tabSize: Int, insertSpaces: Bool) {
        switch language {
        case "go": (4, false)
        case "typescript", "tsx", "javascript", "json", "yaml", "toml", "markdown", "html", "css", "bash", "sql": (2, true)
        default: (4, true)
        }
    }
}

/// Format document (⌥⇧F, the edit menu, the palette), Phase 5 Task 9b: the one server edit applied without a preview
/// sheet, because it touches only the file in front of the person and is one undo step. The request carries the file's
/// own tab size and spaces; the answer goes through the same engine path as every other edit (preview by handle, then
/// apply by the preview's handle), and only if the preview covers exactly this one file, edited in place, with no create,
/// no rename and nothing unlisted; anything else is refused with a notice and nothing changes. Format on save is not built.
/// Android twin: code/ui/CodeFormat.kt.
extension CodeWorkspaceModel {
    func formatDocument() {
        guard !formatting, let (tab, language, _) = requireServer(.formatDocument), let head = tab.selections.first?.head else { return }
        dismissPopups()
        dismissIntelligenceNotice()
        formatting = true
        let indent = CodeIndent.settings(forLanguage: tab.language)
        let id = tab.id, buffer = tab.buffer, revision = tab.revision, path = tab.path
        Task { [weak self] in
            defer { self?.formatting = false }
            let answer = await language.request(buffer: buffer, revision: revision, pos: head,
                                                kind: .format(tabSize: indent.tabSize, insertSpaces: indent.insertSpaces))
            guard let self, !self.closed else { return }
            // Only for the tab and revision it was asked at: a moved buffer drops it quietly.
            guard let now = self.tabs.first(where: { $0.id == id }), now.revision == revision else { return }
            let handle: String
            switch answer {
            case .result(let json, let answered, let stale) where !stale && answered == revision:
                if json.isNull { return self.formatNotice(AppLocalized("Nothing to change: the file is already formatted.")) }
                switch CodeHeldEdit(json) {
                case .edit(let held)?: handle = held
                case .unavailable(let code)?: return self.formatNotice(CodeEditRefusal(code: code).message())
                case nil: return self.formatNotice(CodeEditRefusal(code: "badEdit").message())
                }
            case .result, .notCurrent:
                return
            case .refused, .failed:
                if let notice = self.requestProblem(.formatDocument, answer: answer, tab: now) { self.intelligenceNotice = notice }
                return
            }
            switch await self.previewServerEdit(handle) {
            case .failure(let refusal):
                guard refusal != .closed else { return }
                return self.formatNotice(refusal.message(closedPaths: self.closedPaths(refusal.paths)))
            case .success(let preview):
                // Exactly this file, edited in place, everything listed: anything else is not a format.
                guard preview.isOnlyEdits(of: path) else {
                    return self.formatNotice(AppLocalized("The formatter’s change reaches beyond this file (or is too large to show), so Code didn’t apply it."))
                }
                // Only the file in front of the person: a tab left meanwhile is not reformatted.
                guard self.activeTab == id, !self.peekShown, let still = self.tabs.first(where: { $0.id == id }), still.revision == revision else { return }
                if case .failure(let refusal) = await self.applyServerEdit(preview), refusal != .closed {
                    self.formatNotice(refusal.message(closedPaths: self.closedPaths(refusal.paths)))
                }
            }
        }
    }

    private func formatNotice(_ message: String) {
        intelligenceNotice = CodeIntelligenceNotice(title: CodeShortcuts.title(.formatDocument), message: message, offersServer: false)
    }
}
