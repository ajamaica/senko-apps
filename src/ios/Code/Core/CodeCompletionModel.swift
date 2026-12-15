import Foundation

/// A running server's completion list for one tab, and the rules both apps share (src/shared/code/completion-cases.json:
/// filtering and order, what an accept applies, which typing keeps a list showing, the prefix before the caret). Pure:
/// the workspace asks, shows and applies (`CodeIntelligence.swift`). An accept applies only at the revision the list was
/// made for, only through the range and text the engine handed over (its range on the caret's line, holding the caret;
/// else the identifier before the caret), with the item's auto-import edits in the same SE_EDIT (one undo step). The
/// item's command never runs: the engine keeps it. Android twin: code/core/CodeCompletionModel.kt.
struct CodeCompletionModel: Equatable, Sendable {
    private(set) var items: [CodeCompletionItem] = []
    /// The buffer revision the list was made for: only an accept at that revision applies anything.
    private(set) var requestedAt: UInt64 = 0
    /// The identifier before the caret when the list was asked for.
    private(set) var prefix: String = ""

    mutating func update(items: [CodeCompletionItem], requestedAt: UInt64, prefix: String) {
        self.items = items
        self.requestedAt = requestedAt
        self.prefix = prefix
    }

    // MARK: Filter and order

    /// The items `prefix` keeps, in order: by tier (the filter key starts with the prefix as typed; starts with it
    /// ignoring ASCII case; holds its characters in order, ASCII case ignored), then by sortText (else label) in UTF-16
    /// order, then the server's order. The filter key is filterText, else label.
    func filtered(prefix: String) -> [CodeCompletionItem] {
        let typed = Array(prefix.utf16)
        let folded = typed.map(Self.fold)
        var kept: [(tier: Int, key: [UInt16], index: Int)] = []
        for (index, item) in items.enumerated() {
            guard let tier = Self.tier(Array((item.filterText ?? item.label).utf16), typed: typed, folded: folded) else { continue }
            kept.append((tier, Array((item.sortText ?? item.label).utf16), index))
        }
        kept.sort { a, b in
            if a.tier != b.tier { return a.tier < b.tier }
            if a.key != b.key { return a.key.lexicographicallyPrecedes(b.key) }
            return a.index < b.index
        }
        return kept.map { items[$0.index] }
    }

    private static func tier(_ key: [UInt16], typed: [UInt16], folded: [UInt16]) -> Int? {
        if typed.isEmpty { return 0 }
        if key.starts(with: typed) { return 0 }
        let keyFolded = key.map(fold)
        if keyFolded.starts(with: folded) { return 1 }
        var next = 0
        for unit in keyFolded where next < folded.count && unit == folded[next] { next += 1 }
        return next == folded.count ? 2 : nil
    }

    /// ASCII letters fold to lower case; every other code unit compares as it is.
    private static func fold(_ unit: UInt16) -> UInt16 { (0x41...0x5A).contains(unit) ? unit + 0x20 : unit }

    // MARK: Accept

    /// What accepting `item` applies, as one SE_EDIT in the current text's coordinates (sorted by position), or nil when
    /// nothing may be applied: the list was made for another revision (`listRevision`), or the item's range is not on
    /// the caret's line, doesn't hold the caret, or ends past the line (`line`, the caret's line now). With no range the
    /// item replaces the identifier before the caret.
    static func edits(for item: CodeCompletionItem, caret: CodePos, revision: UInt64, listRevision: UInt64, line: String) -> [CodeTextEdit]? {
        guard revision == listRevision else { return nil }
        let length = UInt32(line.utf16.count)
        guard caret.col <= length else { return nil }
        let start: CodePos, end: CodePos
        if let range = item.range {
            guard range.start.line == caret.line, range.end.line == caret.line, range.start.character <= caret.col,
                  caret.col <= range.end.character, range.end.character <= length else { return nil }
            start = range.start.pos
            end = range.end.pos
        } else {
            start = CodePos(line: caret.line, col: prefix(in: line, col: caret.col).start)
            end = caret
        }
        var edits = item.additional.map { CodeTextEdit(start: $0.range.start.pos, end: $0.range.end.pos, text: $0.newText) }
        edits.append(CodeTextEdit(start: start, end: end, text: item.insert))
        edits.sort { ($0.start, $0.end) < ($1.start, $1.end) }
        return edits
    }

    /// Where the selection goes after `edits` (what `edits(for:…)` gave for `item`) applied: the item's `select` range,
    /// counted from where `insert` landed, else a caret at the end of `insert`.
    static func selection(for item: CodeCompletionItem, edits: [CodeTextEdit]) -> CodeSel? {
        let extra = Set(item.additional.map { CodeTextEdit(start: $0.range.start.pos, end: $0.range.end.pos, text: $0.newText) })
        guard let main = edits.first(where: { !extra.contains($0) }) else { return nil }
        let landing = shifted(main.start, by: edits.filter { $0 != main && $0.end <= main.start })
        let units = Array(item.insert.utf16)
        func position(_ offset: Int) -> CodePos { advance(landing, through: units[..<min(max(0, offset), units.count)]) }
        if let select = item.select, select.count == 2 {
            return CodeSel(anchor: position(min(select[0], select[1])), head: position(max(select[0], select[1])))
        }
        return CodeSel(caret: position(units.count))
    }

    /// `pos` (in the text before `edits`, each ending at or before it) in the text after them.
    private static func shifted(_ pos: CodePos, by edits: [CodeTextEdit]) -> CodePos {
        var lineShift = 0
        var shiftLine: UInt32? = nil
        var colShift = 0
        for edit in edits.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            let start = CodePos(line: UInt32(Int(edit.start.line) + lineShift),
                                col: UInt32(Int(edit.start.col) + (edit.start.line == shiftLine ? colShift : 0)))
            let end = advance(start, through: Array(edit.text.utf16)[...])
            lineShift = Int(end.line) - Int(edit.end.line)
            colShift = Int(end.col) - Int(edit.end.col)
            shiftLine = edit.end.line
        }
        return CodePos(line: UInt32(Int(pos.line) + lineShift), col: UInt32(Int(pos.col) + (pos.line == shiftLine ? colShift : 0)))
    }

    /// The position after `units` inserted at `from`: `\n` (or `\r\n`) starts the next line.
    private static func advance(_ from: CodePos, through units: ArraySlice<UInt16>) -> CodePos {
        var line = from.line, col = from.col
        var index = units.startIndex
        while index < units.endIndex {
            let unit = units[index]
            let next = units.index(after: index)
            if unit == 0x0A || (unit == 0x0D && next < units.endIndex && units[next] == 0x0A) {
                if unit == 0x0D { index = next }
                line += 1
                col = 0
            } else {
                col += 1
            }
            index = units.index(after: index)
        }
        return CodePos(line: line, col: col)
    }

    // MARK: Typing

    /// Whether a list still shows (filtered by the longer prefix, never accepted until asked again for the new
    /// revision) after the person typed `text` at the caret: only identifier characters keep it.
    static func keeps(afterTyping text: String) -> Bool { CodeWordSuggestions.isIdentifier(text) }

    /// The identifier (letters, digits, `_`) before UTF-16 column `col` of `line`: where it starts and its text.
    static func prefix(in line: String, col: UInt32) -> (start: UInt32, text: String) {
        let units = Array(line.utf16)
        let end = min(Int(col), units.count)
        var start = end
        while start > 0 {
            // One character back (a surrogate pair is one).
            var from = start - 1
            if from > 0, UTF16.isTrailSurrogate(units[from]), UTF16.isLeadSurrogate(units[from - 1]) { from -= 1 }
            let character = String(decoding: units[from..<start], as: UTF16.self)
            guard CodeWordSuggestions.isIdentifier(character) else { break }
            start = from
        }
        return (UInt32(start), String(decoding: units[start..<end], as: UTF16.self))
    }
}
