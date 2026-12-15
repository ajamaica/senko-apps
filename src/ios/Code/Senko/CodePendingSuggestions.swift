import Foundation

/// Code's lock, per file and per edit: Senko never pauses the person's typing. An edit of a file the person is working in
/// (its tab open, and typed in within the last 10 s or holding unsaved changes) isn't written: it waits as a suggestion,
/// shown on its diff card and above the editor, until the person accepts or rejects it. The engine's revision check
/// covers the gap between that check and the write: a keystroke in between makes the edit stale, and it waits too.
/// Accept matches the edit again on the text as it is then (one `.senko` edit and a save) or finds it out of date and
/// writes nothing. The model hears the outcome only with the person's next message. Kept in `cards.json`. Android twin:
/// code/senko/CodePendingSuggestions.kt.
@MainActor
final class CodePendingSuggestions {
    static let typingWindow: Duration = .seconds(10)

    struct Pending: Codable, Equatable {
        let id: String
        let path: String
        /// The card key of the call that made it (`CodeCardStore.mint`).
        let cardID: String
        /// The buffer's revision when the edit was worked out.
        let baseRevision: UInt64
        /// `file_edit`'s match and replacement.
        let oldString: String?
        let newString: String?
        /// `file_write`'s whole new text.
        let wholeText: String?
        let replaceAll: Bool
        /// SHA-256 (hex) of the text the edit was worked out on: a whole-text suggestion applies only to that text.
        let baseDigest: String?
    }

    enum Outcome: Equatable {
        case applied(UInt64)
        case outOfDate
        /// It no longer waits (already accepted or rejected, or being accepted): nothing was done.
        case ignored
    }

    private weak var host: CodeEditorHost?
    /// Now, for the typing window (tests move it).
    var now: () -> ContinuousClock.Instant = { .now }

    init(host: CodeEditorHost) { self.host = host }

    private var store: CodeCardStore? { host?.cards }

    var all: [Pending] { store?.pending ?? [] }

    func pending(path: String) -> [Pending] { all.filter { $0.path == path } }

    /// Whether an edit of `path` waits: the file is open in a tab and the person typed in it within the last 10 s, or it
    /// has unsaved changes.
    func shouldWait(path: String) async -> Bool {
        guard let host, let tab = host.workspace?.tabs.first(where: { $0.path == path }), tab.buffer != 0,
              host.session.editorHolds(buffer: tab.buffer) else { return false }
        if let info = try? host.session.info(buffer: tab.buffer), info.dirty { return true }
        guard let typed = host.session.lastUserCommand(buffer: tab.buffer) else { return false }
        return typed.duration(to: now()) < Self.typingWindow
    }

    /// Keeps `pending`; its id.
    @discardableResult
    func add(_ pending: Pending) -> String {
        guard let store else { return pending.id }
        store.setPending(store.pending.filter { $0.id != pending.id } + [pending])
        return pending.id
    }

    /// Applies the suggestion to the file as it is now: `.applied` with the new revision, or `.outOfDate` (its text isn't
    /// there any more, or a whole-text suggestion's file changed) with nothing written. Either way it no longer waits.
    /// Single-shot: it stops waiting before any wait, so a second Accept (a double tap, or the card's and the editor
    /// bar's) or a Reject meanwhile does nothing (`.ignored`).
    func accept(_ id: String) async -> Outcome {
        guard let host, let pending = all.first(where: { $0.id == id }), host.cards.begin(pending.cardID) else { return .ignored }
        remove(id)
        defer { host.cards.end(pending.cardID) }
        let outcome = await host.agentTools.applySuggestion(pending)
        host.cards.update(pending.cardID, sessionID: nil) { record in
            switch outcome {
            case .applied(let card):
                record.diff = card
            case .outOfDate:
                record.diff?.state = .outOfDate
                record.diff?.pendingID = nil
            }
        }
        switch outcome {
        case .applied(let card): return .applied(card.revisionAfter ?? 0)
        case .outOfDate: return .outOfDate
        }
    }

    /// Drops the suggestion; the file is left as it is. Does nothing once it no longer waits.
    func reject(_ id: String) {
        guard let host, let pending = all.first(where: { $0.id == id }), !host.cards.busy.contains(pending.cardID) else { return }
        remove(id)
        host.cards.update(pending.cardID, sessionID: nil) {
            $0.diff?.state = .rejected
            $0.diff?.pendingID = nil
        }
    }

    private func remove(_ id: String) {
        guard let store else { return }
        store.setPending(store.pending.filter { $0.id != id })
    }

    /// The lines (0-based, of `text`) a suggestion for that text would change: the editor outlines them.
    nonisolated static func lines(of pending: Pending, in text: String) -> [Range<Int>] {
        guard let old = pending.oldString, !old.isEmpty else { return [] }
        let ranges: [Range<String.Index>]
        switch FileEditMatcher.locate(old, in: text) {
        case .exact(let found), .folded(let found): ranges = pending.replaceAll ? found : Array(found.prefix(1))
        case .missing: return []
        }
        let positions = CodeTextPositions(text)
        return ranges.map { range in
            let first = Int(positions.position(range.lowerBound).line)
            let last = Int(positions.position(range.upperBound).line)
            return first..<(last + 1)
        }
    }
}
