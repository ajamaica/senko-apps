import Foundation

/// Why Undo wrote nothing.
enum CodeUndoRefusal: String, Error, Equatable, Codable {
    /// The file changed where Senko edited it (or, for a cut-short diff, at all).
    case changed
    /// The project isn't open, or the file is gone.
    case unavailable
    /// The editor refused the change, or the save failed.
    case failed
}

/// Takes back Senko's edits of one file: a diff card's Undo. While the buffer is exactly as Senko left it (same open
/// buffer, at the card's `revisionAfter`, same text), the engine's own undo. Otherwise each hunk is found by its lines
/// (`before + new + after`) in the text as it is now, and replaced by `before + old + after` in one `.senko` edit, so
/// the person's typing elsewhere stays; a hunk that can't be found (typed into, or gone) refuses, and nothing is written.
/// A cut-short diff has no hunks to find, so it undoes only at `revisionAfter`. Undo writes only the card's own path,
/// which the host recorded from a write it made inside the project. Android twin: code/senko/CodeSenkoUndo.kt.
@MainActor
enum CodeSenkoUndo {
    /// How far from where it was a hunk is looked for when its lines occur more than once.
    static let searchWindow = 200

    static func undo(_ card: CodeDiffCard, toolUseID: String, host: CodeEditorHost) async -> Result<UInt64, CodeUndoRefusal> {
        switch await CodeMessageUndo.run([(toolUseID, card)], host: host) {
        case .success(let revisions): return .success(revisions.first ?? 0)
        case .failure(let refusal): return .failure(refusal)
        }
    }

    /// `text` with `card`'s hunks taken back, or nil when one of them isn't found exactly once (near where it was).
    static func reverted(_ card: CodeDiffCard, in text: String) -> String? {
        guard !card.truncated, !card.hunks.isEmpty else { return nil }
        var lines = text.components(separatedBy: "\n")
        var spots: [(start: Int, count: Int, replacement: [String])] = []
        for hunk in card.hunks {
            let block = hunk.before + hunk.new + hunk.after
            let replacement = hunk.before + hunk.old + hunk.after
            if block.isEmpty {
                // Senko emptied the file: only an empty file takes it back.
                guard lines == [""] else { return nil }
                spots.append((0, 1, replacement))
                continue
            }
            guard let at = locate(block, in: lines, near: hunk.newStart - hunk.before.count) else { return nil }
            spots.append((at, block.count, replacement))
        }
        let sorted = spots.sorted { $0.start < $1.start }
        for (a, b) in zip(sorted, sorted.dropFirst()) where a.start + a.count > b.start { return nil }
        for spot in sorted.reversed() { lines.replaceSubrange(spot.start..<(spot.start + spot.count), with: spot.replacement) }
        return lines.joined(separator: "\n")
    }

    /// Where `block` starts in `lines`: its one occurrence, or, among several, the one within `searchWindow` lines of
    /// `expected` when only one is.
    static func locate(_ block: [String], in lines: [String], near expected: Int) -> Int? {
        guard !block.isEmpty, block.count <= lines.count else { return nil }
        var hits: [Int] = []
        for start in 0...(lines.count - block.count) where lines[start] == block[0] {
            if lines[start..<(start + block.count)].elementsEqual(block) { hits.append(start) }
        }
        if hits.count == 1 { return hits[0] }
        let near = hits.filter { abs($0 - expected) <= searchWindow }
        return near.count == 1 ? near[0] : nil
    }
}

/// The panel's one Undo for a message: every file the message's diff cards changed, all or none. Each file is checked
/// first (and its change worked out off the main thread); then, with no wait in between, each file takes one `.senko`
/// edit (or one engine undo) and is saved. Pending suggestions and what commands changed aren't part of it. Android twin:
/// code/senko/CodeSenkoUndo.kt (CodeMessageUndo).
@MainActor
enum CodeMessageUndo {
    /// The reason the panel's Undo is off when one file can't be taken back.
    static var unavailableReason: String { AppLocalized("You changed a file Senko edited. Undo it file by file.") }

    /// `.available` when every card can be taken back, `.unavailable` when one can't, `.none` when there is nothing to
    /// take back.
    static func check(_ ids: [String], host: CodeEditorHost) async -> EditorPanelUndo {
        let cards = undoable(ids, host: host)
        guard !cards.isEmpty else { return .none }
        let prepared = await prepare(cards, host: host)
        switch prepared {
        case .success(let files):
            files.forEach { $0.release() }
            return .available
        case .failure:
            return .unavailable(unavailableReason)
        }
    }

    /// Takes back every file of `ids`' cards, or none. The cards turn `undone`.
    static func undo(_ ids: [String], host: CodeEditorHost) async -> Result<Void, CodeUndoRefusal> {
        let cards = undoable(ids, host: host)
        guard !cards.isEmpty else { return .failure(.unavailable) }
        return await run(cards, host: host).map { _ in () }
    }

    /// The cards of `ids` that still offer Undo, in order.
    static func undoable(_ ids: [String], host: CodeEditorHost) -> [(String, CodeDiffCard)] {
        ids.compactMap { id in host.cards.record(id)?.diff.flatMap { $0.undoable ? (id, $0) : nil } }
    }

    // MARK: Running

    /// One file, ready to write: the buffer, the revision everything was worked out at, and what to do.
    struct Prepared {
        let path: String
        let buffer: UInt64
        let revision: UInt64
        let action: Action
        let ids: [String]
        let release: () -> Void

        enum Action {
            /// The engine's undo of Senko's last step.
            case engineUndo
            /// These edits at `revision`.
            case edits([CodeTextEdit])
        }
    }

    /// Checks and writes `cards` (all files, or nothing): the new revision of each file, in file order.
    static func run(_ cards: [(String, CodeDiffCard)], host: CodeEditorHost) async -> Result<[UInt64], CodeUndoRefusal> {
        let files: [Prepared]
        switch await prepare(cards, host: host) {
        case .success(let ready): files = ready
        case .failure(let refusal): return .failure(refusal)
        }
        defer { files.forEach { $0.release() } }
        let session = host.session
        // Every file is still at the revision its change was worked out at; from here on nothing waits until all are
        // written, so no keystroke comes in between.
        for file in files {
            guard (try? session.info(buffer: file.buffer).revision) == file.revision else { return .failure(.changed) }
        }
        var results: [(Prepared, CodeCommandResult)] = []
        for file in files {
            do {
                let result: CodeCommandResult
                switch file.action {
                case .engineUndo:
                    result = try session.undo(buffer: file.buffer, revision: file.revision)
                    #if DEBUG
                    host.engineUndosForTests += 1
                    #endif
                case .edits(let edits):
                    result = try session.edit(buffer: file.buffer, revision: file.revision, edits: edits, origin: .senko)
                }
                host.workspace?.engineEdited(buffer: file.buffer, result)
                results.append((file, result))
            } catch {
                // The checks above held, so the engine refusing here is unexpected; a file already written stays
                // undoable with the editor's own undo.
                return .failure(.failed)
            }
        }
        for (file, result) in results {
            for id in file.ids {
                host.cards.setLive(id, nil)
                host.cards.update(id, sessionID: nil) { $0.diff?.state = .undone }
            }
            await host.agentTools.saveAfterUndo(file.buffer, revision: result.revision)
        }
        return .success(results.map(\.1.revision))
    }

    /// Works out each file's change (all must be possible), holding each file's buffer until `release`.
    static func prepare(_ cards: [(String, CodeDiffCard)], host: CodeEditorHost) async -> Result<[Prepared], CodeUndoRefusal> {
        // Files in the order their first card came; cards of a file in order.
        var order: [String] = []
        var byPath: [String: [(String, CodeDiffCard)]] = [:]
        for (id, card) in cards {
            if byPath[card.path] == nil { order.append(card.path) }
            byPath[card.path, default: []].append((id, card))
        }
        var ready: [Prepared] = []
        for path in order {
            switch await prepareFile(path, byPath[path] ?? [], host: host) {
            case .success(let file): ready.append(file)
            case .failure(let refusal):
                ready.forEach { $0.release() }
                return .failure(refusal)
            }
        }
        return .success(ready)
    }

    private static func prepareFile(_ path: String, _ cards: [(String, CodeDiffCard)], host: CodeEditorHost) async
        -> Result<Prepared, CodeUndoRefusal> {
        let session = host.session
        guard session.isOpen, host.agentTools.isWritable(path) else { return .failure(.unavailable) }
        let opened: CodeBufferInfo
        switch await CodeWorkspaceModel.offMain({ try session.openForAgent(path: path) }) {
        case .success(let info): opened = info
        case .failure: return .failure(.unavailable)
        }
        let release = { session.releaseAgent(buffer: opened.buffer) }
        guard let info = try? session.info(buffer: opened.buffer), info.kind == .text,
              let text = try? session.wholeText(buffer: opened.buffer) else {
            release()
            return .failure(.unavailable)
        }
        let ids = cards.map(\.0)
        // Exactly as Senko left it, in the very buffer it edited: the engine's own undo.
        if cards.count == 1, let (id, card) = cards.first, let live = host.cards.live[id],
           live.session == ObjectIdentifier(session), live.buffer == opened.buffer, card.revisionAfter == info.revision,
           live.afterDigest == CodeAgentTools.digest(text) {
            return .success(Prepared(path: path, buffer: opened.buffer, revision: info.revision, action: .engineUndo,
                                     ids: ids, release: release))
        }
        // Otherwise by the hunks, newest card first.
        var target = text
        for (_, card) in cards.reversed() {
            guard let back = CodeSenkoUndo.reverted(card, in: target) else {
                release()
                return .failure(.changed)
            }
            target = back
        }
        let edits = await CodeTextEdits.edits(from: text, to: target, session: session)
        return .success(Prepared(path: path, buffer: opened.buffer, revision: info.revision, action: .edits(edits),
                                 ids: ids, release: release))
    }
}

/// The edits that turn one buffer text into another: one per changed run of lines (the engine's line diff, worked out off
/// the main thread), so a change elsewhere in the file is left alone; one edit of the whole changed span when the line
/// edits wouldn't give exactly `new`.
enum CodeTextEdits {
    static func edits(from old: String, to new: String, session: CodeSession) async -> [CodeTextEdit] {
        guard old != new else { return [] }
        let diff = await Task.detached(priority: .userInitiated) { try? session.textDiff(old: old, new: new, context: 0) }.value
        if let diff, !diff.truncated, !diff.hunks.isEmpty {
            let lines = old.components(separatedBy: "\n")
            let edits = diff.hunks.compactMap { edit(lines: lines, start: $0.oldStart, count: $0.old.count, with: $0.new) }
            if edits.count == diff.hunks.count, apply(edits, to: old) == new { return edits }
        }
        return [span(from: old, to: new)]
    }

    /// Lines `start..<start+count` of `lines` replaced by `replacement`, as an edit of the text they join to.
    static func edit(lines: [String], start: Int, count: Int, with replacement: [String]) -> CodeTextEdit? {
        guard start >= 0, start + count <= lines.count, !lines.isEmpty else { return nil }
        func pos(_ line: Int, _ col: Int) -> CodePos { CodePos(line: UInt32(line), col: UInt32(col)) }
        func end(_ line: Int) -> CodePos { pos(line, lines[line].utf16.count) }
        let joined = replacement.joined(separator: "\n")
        if count > 0, !replacement.isEmpty {
            return CodeTextEdit(start: pos(start, 0), end: end(start + count - 1), text: joined)
        }
        if count == 0 {
            if start < lines.count { return CodeTextEdit(start: pos(start, 0), end: pos(start, 0), text: joined + "\n") }
            return CodeTextEdit(start: end(lines.count - 1), end: end(lines.count - 1), text: "\n" + joined)
        }
        // Lines deleted.
        if start + count < lines.count { return CodeTextEdit(start: pos(start, 0), end: pos(start + count, 0), text: "") }
        if start > 0 { return CodeTextEdit(start: end(start - 1), end: end(start + count - 1), text: "") }
        return CodeTextEdit(start: pos(0, 0), end: end(lines.count - 1), text: "")
    }

    /// One edit from the first to the last character that differ.
    static func span(from old: String, to new: String) -> CodeTextEdit {
        let a = Array(old.utf16), b = Array(new.utf16)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        // Not inside a surrogate pair.
        if prefix > 0, prefix < a.count, UTF16.isTrailSurrogate(a[prefix]) { prefix -= 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        if suffix > 0, a.count - suffix < a.count, UTF16.isTrailSurrogate(a[a.count - suffix]) { suffix -= 1 }
        let positions = CodeTextPositions(old)
        let start = positions.position(utf16: prefix), end = positions.position(utf16: a.count - suffix)
        let text = String(decoding: b[prefix..<(b.count - suffix)], as: UTF16.self)
        return CodeTextEdit(start: start, end: end, text: text)
    }

    /// `edits` (ordered, not overlapping) applied to `text`.
    static func apply(_ edits: [CodeTextEdit], to text: String) -> String {
        let positions = CodeTextPositions(text)
        let result = NSMutableString(string: text)
        for edit in edits.sorted(by: { ($0.start.line, $0.start.col) > ($1.start.line, $1.start.col) }) {
            let start = positions.offset(edit.start), end = positions.offset(edit.end)
            guard start <= end, end <= result.length else { continue }
            result.replaceCharacters(in: NSRange(location: start, length: end - start), with: edit.text)
        }
        return result as String
    }
}
