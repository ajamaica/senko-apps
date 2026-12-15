import Foundation

/// The engine's lines for one buffer, fetched a page at a time (`SE_LINES`) and kept only near what is on screen. The
/// editor never holds the document: it reads lines from here, and after each command `apply` moves the lines the
/// change didn't touch instead of fetching them again. Used on the main thread only. Android twin:
/// code/core/CodeLineCache.kt.
final class CodeLineCache {
    typealias Fetch = (_ first: UInt32, _ count: UInt32) throws -> [CodeStyledLine]

    /// The buffer's line count (an empty file has one empty line).
    private(set) var lineCount: UInt32
    let page: Int
    private let fetch: Fetch
    private var lines: [UInt32: CodeStyledLine] = [:]
    /// The window `prefetch` last asked for (what is on screen, plus a page each way): kept when lines are dropped.
    private var focus: ClosedRange<UInt32>?

    /// Past this many cached lines, the cache drops lines outside the focus window and the page just read.
    var keepLimit: Int { page * 6 }
    /// `SE_LINES` calls made so far, and lines kept now (tests check both stay bounded).
    private(set) var fetches = 0
    var cachedLines: Int { lines.count }

    /// Lines kept while the engine's parse is still running (`CodeStyledLine.isStyled` false): asked for again until
    /// styled (`CodeTextView` paces that, one call a frame).
    private var unstyled: Set<UInt32> = []
    /// A line's whole text, uncut (copy of a very long line); nil: the cached text is whole.
    private let fullText: ((UInt32) throws -> String)?

    /// `lineCount` is the buffer's (from the open's Info); nil asks the engine. Reads run the engine's minimum parse
    /// work (`CodeParseTurn`); lines left unstyled are asked for again once a frame, with a real slice, by
    /// `CodeTextView`'s style pump.
    init(session: CodeSession, buffer: UInt64, lineCount: UInt32? = nil, page: Int = 200) {
        self.page = max(1, page)
        self.lineCount = lineCount ?? (try? session.info(buffer: buffer).lineCount) ?? 1
        fetch = { first, count in
            try session.lines(buffer: buffer, first: first, count: count, budgetMs: CodeParseTurn.take()).lines
        }
        fullText = { line in
            try session.lines(buffer: buffer, first: line, count: 1, maxCols: nil, budgetMs: 0).lines.first?.text ?? ""
        }
    }

    /// A cache over any line source (tests count the calls).
    init(lineCount: UInt32, page: Int = 200, fetch: @escaping Fetch) {
        self.page = max(1, page)
        self.lineCount = lineCount
        self.fetch = fetch
        fullText = nil
    }

    /// Whether any line of `range` is still waiting for its highlights.
    func hasUnstyled(in range: ClosedRange<UInt32>) -> Bool {
        unstyled.contains { range.contains($0) }
    }

    /// Line `index`'s whole text, uncut: a line cut for drawing is read again whole (copy).
    func wholeText(_ index: UInt32) -> String {
        guard let line = line(index) else { return "" }
        guard line.isCut, let fullText else { return line.text }
        return (try? fullText(index)) ?? line.text
    }

    /// Line `index`, fetching the run of missing lines around it within its page in one call; nil past the end or when
    /// the engine refuses.
    func line(_ index: UInt32) -> CodeStyledLine? {
        guard index < lineCount else { return nil }
        if let cached = lines[index] { return cached }
        let pageStart = index - index % UInt32(page)
        let pageEnd = min(pageStart + UInt32(page), lineCount)
        var first = index
        while first > pageStart, lines[first - 1] == nil { first -= 1 }
        var end = index + 1
        while end < pageEnd, lines[end] == nil { end += 1 }
        load(first..<end)
        let line = lines[index]
        if lines.count > keepLimit { evict(keeping: pageStart..<pageEnd) }
        return line
    }

    /// Fetches the missing lines of `range` plus a page each way, and forgets lines far from it once many are kept.
    func prefetch(_ range: ClosedRange<UInt32>) {
        guard lineCount > 0 else { return }
        let low = range.lowerBound >= UInt32(page) ? range.lowerBound - UInt32(page) : 0
        let high = min(range.upperBound.addingReportingOverflow(UInt32(page)).partialValue, lineCount - 1)
        guard low <= high else { return }
        var index = low
        while index <= high {
            guard lines[index] == nil else { index += 1; continue }
            var end = index + 1
            while end <= high, lines[end] == nil, end - index < UInt32(page) { end += 1 }
            load(index..<end)
            index = end
        }
        focus = low...high
        if lines.count > keepLimit { evict(keeping: nil) }
    }

    /// Drops every line outside the focus window and `page`.
    private func evict(keeping page: Range<UInt32>?) {
        lines = lines.filter { key, _ in
            (focus?.contains(key) ?? false) || (page?.contains(key) ?? false)
        }
        unstyled = unstyled.filter { lines[$0] != nil }
    }

    /// An engine change: lines `first..<first+removed` are now `first..<first+inserted`; the new ones are fetched when
    /// read, every later line moves by the difference.
    func apply(_ change: CodeLineChange) {
        let removedEnd = change.first + change.removed
        let delta = Int64(change.inserted) - Int64(change.removed)
        var moved: [UInt32: CodeStyledLine] = [:]
        moved.reserveCapacity(lines.count)
        for (index, line) in lines {
            if index < change.first { moved[index] = line }
            else if index >= removedEnd { moved[UInt32(Int64(index) + delta)] = line }
        }
        lines = moved
        unstyled = Set(unstyled.compactMap { index in
            index < change.first ? index : index >= removedEnd ? UInt32(Int64(index) + delta) : nil
        })
        focus = nil
        lineCount = UInt32(max(1, Int64(lineCount) + delta))
    }

    /// Fetches `range` again (highlights of lines after an edit can change; undo changes unknown lines). Returns
    /// whether any line differs from what was kept. When one does, lines kept outside `range` are dropped too: an edit
    /// that changes how later lines are highlighted (typing `/*`) would otherwise leave them in their old colours
    /// until evicted.
    @discardableResult
    func refresh(_ range: ClosedRange<UInt32>) -> Bool {
        guard range.lowerBound < lineCount else { return false }
        let end = min(range.upperBound + 1, lineCount)
        let before = (range.lowerBound..<end).map { lines[$0] }
        load(range.lowerBound..<end)
        let changed = (range.lowerBound..<end).map { lines[$0] } != before
        if changed {
            lines = lines.filter { (range.lowerBound..<end).contains($0.key) }
            unstyled = unstyled.filter { lines[$0] != nil }
            focus = nil
        }
        return changed
    }

    /// Forgets every line (undo, redo, a reload): the buffer now has `lineCount` lines.
    func reset(lineCount: UInt32) {
        lines = [:]
        unstyled = []
        self.lineCount = max(1, lineCount)
    }

    /// A fetched line still waiting for highlights keeps the highlighted copy already kept for the same text (drawn as
    /// it was, never cached as final); otherwise it is kept plain until styled.
    private func load(_ range: Range<UInt32>) {
        guard !range.isEmpty else { return }
        fetches += 1
        guard let fetched = try? fetch(range.lowerBound, UInt32(range.count)) else { return }
        for (offset, line) in fetched.enumerated() {
            let index = range.lowerBound + UInt32(offset)
            if line.isStyled {
                lines[index] = line
                unstyled.remove(index)
            } else {
                if let kept = lines[index], kept.text == line.text, kept.isStyled {} else { lines[index] = line }
                unstyled.insert(index)
            }
        }
    }
}

/// How much parsing an `SE_LINES` may do. Lines read for typing, scrolling and layout take only the engine's small
/// fixed minimum (budget 0: small files and most keystrokes are still styled by it); the style pump, once a frame,
/// runs a real slice (`pumping`), so no keystroke waits behind more than one slice.
enum CodeParseTurn {
    nonisolated(unsafe) private static var budget: UInt32 = 0
    /// The pump's slice, in ms.
    static let pumpBudget: UInt32 = 6

    static func take() -> UInt32? { Thread.isMainThread ? budget : nil }

    /// Runs `body` (the pump's refresh) with a full slice.
    static func pumping<T>(_ body: () -> T) -> T {
        budget = pumpBudget
        defer { budget = 0 }
        return body()
    }
}
