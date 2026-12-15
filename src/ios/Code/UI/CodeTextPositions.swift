import UIKit

/// A position in the editor as UIKit's text input sees it: the engine's `{line, col}`, col in UTF-16 units. While IME
/// text is marked, columns on the caret line after the caret count the marked text too (it is drawn, never sent).
final class CodeTextPosition: UITextPosition {
    let pos: CodePos
    init(_ pos: CodePos) { self.pos = pos }
    convenience init(line: UInt32, col: UInt32) { self.init(CodePos(line: line, col: col)) }

    var line: UInt32 { pos.line }
    var col: UInt32 { pos.col }

    override func isEqual(_ object: Any?) -> Bool { (object as? CodeTextPosition)?.pos == pos }
    override var hash: Int { pos.hashValue }
    override var description: String { "(\(pos.line), \(pos.col))" }

    static func < (lhs: CodeTextPosition, rhs: CodeTextPosition) -> Bool { lhs.pos < rhs.pos }
}

/// A range between two positions, `start <= end`.
final class CodeTextRange: UITextRange {
    let from: CodeTextPosition
    let to: CodeTextPosition

    init(_ a: CodePos, _ b: CodePos) {
        from = CodeTextPosition(min(a, b))
        to = CodeTextPosition(max(a, b))
    }

    override var start: UITextPosition { from }
    override var end: UITextPosition { to }
    override var isEmpty: Bool { from.pos == to.pos }
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? CodeTextRange else { return false }
        return other.from.pos == from.pos && other.to.pos == to.pos
    }
    override var hash: Int { from.pos.hashValue ^ (to.pos.hashValue &* 31) }
}

/// One rectangle of a selection, for `UITextSelectionDisplayInteraction`.
final class CodeSelectionRect: UITextSelectionRect {
    private let box: CGRect
    private let starts: Bool
    private let ends: Bool

    init(rect: CGRect, containsStart: Bool, containsEnd: Bool) {
        box = rect
        starts = containsStart
        ends = containsEnd
    }

    override var rect: CGRect { box }
    override var writingDirection: NSWritingDirection { .natural }
    override var containsStart: Bool { starts }
    override var containsEnd: Bool { ends }
    override var isVertical: Bool { false }
}

/// Offsets between editor positions with one rule both ways, reading at most a window of lines:
/// - Within `window` lines of each other, an offset is the real count: the units of the text between the two positions
///   plus one per line break. `position(from:offset:)` walks the same lines and is its exact inverse; it stops at the
///   document's ends and at the window's edge.
/// - Farther apart, each line counts as `stride` units (`Δline * stride + Δcol`), so an offset from the start of a
///   150,000-line file reads only the two end lines.
///
/// `stride` (2^24) is far above `window + 1` lines of the longest drawn line (10,000 units plus the cut marker), so
/// every far offset is larger than every near one, and offsets grow in document order across the window's edge.
/// Units are UTF-16 code units, as UIKit's tokenizer and keyboard and TextKit's paragraphs count them (the text view
/// snaps a step that ends inside a character to that character's edge).
struct CodeOffsets {
    static let window = 64
    static let stride = 1 << 24

    typealias Position = (line: Int, col: Int)

    /// Lines in the document (0..<lines).
    let lines: Int
    /// A line's drawn UTF-16 length, without its break.
    let length: (Int) -> Int
    /// Units on `line` between two UTF-16 columns, `from <= to`.
    let units: (_ line: Int, _ from: Int, _ to: Int) -> Int
    /// The column `count` units after `col` on `line` (`count` may be negative); the caller keeps it on the line.
    let advance: (_ line: Int, _ col: Int, _ count: Int) -> Int

    /// UTF-16 units: one per code unit.
    static func utf16(lines: Int, length: @escaping (Int) -> Int) -> CodeOffsets {
        CodeOffsets(lines: lines, length: length, units: { _, from, to in to - from }, advance: { _, col, count in col + count })
    }

    func offset(from a: Position, to b: Position) -> Int {
        if (b.line, b.col) < (a.line, a.col) { return -offset(from: b, to: a) }
        let lines = b.line - a.line
        if lines == 0 { return units(a.line, a.col, b.col) }
        if lines > Self.window { return lines * Self.stride + (b.col - a.col) }
        var total = units(a.line, a.col, max(a.col, length(a.line))) + 1
        for line in (a.line + 1)..<b.line { total += units(line, 0, length(line)) + 1 }
        return total + units(b.line, 0, b.col)
    }

    /// The position `offset` units from `start`, or the document's end or start, or the window's edge, when it lies
    /// past them.
    func position(from start: Position, offset: Int) -> Position {
        let last = max(0, lines - 1)
        if abs(offset) >= Self.stride {
            let target = start.line * Self.stride + start.col + offset
            if target < 0 { return (0, 0) }
            let line = target / Self.stride
            if line > last { return (last, length(last)) }
            return (line, min(target % Self.stride, length(line)))
        }
        var line = start.line, col = min(start.col, length(start.line)), remaining = offset
        if remaining >= 0 {
            while true {
                let rest = units(line, col, length(line))
                if remaining <= rest { return (line, advance(line, col, remaining)) }
                guard line < last, line + 1 - start.line <= Self.window else { return (line, length(line)) }
                remaining -= rest + 1
                line += 1
                col = 0
            }
        } else {
            remaining = -remaining
            while true {
                let rest = units(line, 0, col)
                if remaining <= rest { return (line, advance(line, col, -remaining)) }
                guard line > 0, start.line - (line - 1) <= Self.window else { return (line, 0) }
                remaining -= rest + 1
                line -= 1
                col = length(line)
            }
        }
    }
}

extension CodePos: Comparable {
    static func < (lhs: CodePos, rhs: CodePos) -> Bool {
        lhs.line != rhs.line ? lhs.line < rhs.line : lhs.col < rhs.col
    }
}

extension CodeSel {
    var start: CodePos { min(anchor, head) }
    var end: CodePos { max(anchor, head) }
    var isCaret: Bool { anchor == head }
}

/// A location inside `CodeTextContentManager`'s document: line and UTF-16 column of what is drawn.
final class CodeTextLocation: NSObject, NSTextLocation {
    let line: Int
    let col: Int

    init(line: Int, col: Int) {
        self.line = line
        self.col = col
    }

    func compare(_ location: any NSTextLocation) -> ComparisonResult {
        guard let other = location as? CodeTextLocation else { return .orderedSame }
        if line != other.line { return line < other.line ? .orderedAscending : .orderedDescending }
        if col != other.col { return col < other.col ? .orderedAscending : .orderedDescending }
        return .orderedSame
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? CodeTextLocation else { return false }
        return other.line == line && other.col == col
    }

    override var hash: Int { line &* 1_000_003 ^ col }
    override var description: String { "(\(line), \(col))" }
}
