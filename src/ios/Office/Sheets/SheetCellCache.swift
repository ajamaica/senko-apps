import CoreText
import Foundation

/// One cell as the grid draws it: a viewport cell with its style resolved.
final class SheetDrawCell {
    let row: Int
    let col: Int
    let text: String
    let kind: SheetViewport.Cell.Kind
    let formula: Bool
    let style: SheetDrawStyle
    /// The number format's colour name; it wins over the font colour.
    let colorName: String?
    let repeatFill: SheetViewport.Cell.RepeatFill?

    init(_ cell: SheetViewport.Cell, style: SheetDrawStyle) {
        (row, col, text, kind, formula) = (cell.row, cell.col, cell.text, cell.kind, cell.formula)
        (self.style, colorName, repeatFill) = (style, cell.color, cell.fill)
    }

    /// The cell shows a value (text spills into empty neighbours only from cells with one).
    var hasValue: Bool { kind != .empty && !text.isEmpty }

    /// Drawn text, cached per zoom and light or dark (the grid redraws a tile many times at one zoom).
    var drawn: (zoom: Double, dark: Bool, string: NSAttributedString)?
    /// R5: the drawn text measured, and typeset once when it is plain one-line text, per zoom and light or
    /// dark (`SheetRenderer.typeset`): scrolling redraws a cell without shaping its text again.
    var typeset: (zoom: Double, dark: Bool, value: SheetTypeset)?
}

/// A cell's text as the grid draws it: its size (for alignment and spill), and for plain one-line text
/// the shaped line and its ascent (the line's top to its baseline).
struct SheetTypeset {
    /// The attributed string measured and shaped (`SheetRenderer.attributed`).
    let source: NSAttributedString
    let size: CGSize
    let line: CTLine?
    let ascent: CGFloat
}

/// The viewport cells of one sheet, fetched in blocks around what the grid shows and kept
/// until an edit makes them stale. Main-actor only; the engine work runs on the Sheets queue.
@MainActor
final class SheetCellCache {
    static let blockRows = 64
    static let blockCols = 16

    struct BlockKey: Hashable {
        let row: Int
        let col: Int
    }

    final class Block {
        let cells: [Int: SheetDrawCell]
        let merges: [SheetRange]
        let generation: Int
        init(cells: [Int: SheetDrawCell], merges: [SheetRange], generation: Int) {
            (self.cells, self.merges, self.generation) = (cells, merges, generation)
        }
    }

    /// Reads a rectangle of cells (`SheetsEngine.viewport`).
    typealias Fetch = @MainActor (SheetViewport.Request) async throws -> SheetViewport

    private(set) var sheet: Int
    private let fetch: Fetch
    private var blocks: [BlockKey: Block] = [:]
    /// The top-left cells of merges that start outside the block that listed them.
    private var anchors: [Int: SheetDrawCell] = [:]
    private(set) var merges: [SheetRange] = []
    private var generation = 0
    private var wanted: [BlockKey] = []
    private var worker: Task<Void, Never>?
    /// Called with the cell rectangle a fetch filled, so the grid redraws what it covers.
    var onLoaded: (SheetRange) -> Void = { _ in }

    init(sheet: Int, fetch: @escaping Fetch) {
        self.sheet = sheet
        self.fetch = fetch
    }

    static func key(_ row: Int, _ col: Int) -> Int { row &* SheetLimits.cols &+ col }

    /// Fetches the blocks covering these regions (the first is the body), nearest the first
    /// region's middle first. Blocks already fresh are skipped; ones no longer wanted leave the queue.
    func want(_ regions: [(rows: SheetSpan, cols: SheetSpan)]) {
        var keys: [BlockKey] = []
        var seen = Set<BlockKey>()
        var middle = (row: 0.0, col: 0.0)
        for (index, region) in regions.enumerated() where !region.rows.isEmpty && !region.cols.isEmpty {
            let r0 = region.rows.first / Self.blockRows, r1 = region.rows.last / Self.blockRows
            let c0 = region.cols.first / Self.blockCols, c1 = region.cols.last / Self.blockCols
            if index == 0 {
                middle = (Double(r0 + r1) / 2, Double(c0 + c1) / 2)
                evict(keeping: r0...r1, c0...c1)
            }
            for r in r0...r1 {
                for c in c0...c1 {
                    let key = BlockKey(row: r, col: c)
                    guard seen.insert(key).inserted else { continue }
                    if let block = blocks[key], block.generation == generation { continue }
                    keys.append(key)
                }
            }
        }
        func distance(_ key: BlockKey) -> Double { abs(Double(key.row) - middle.row) + abs(Double(key.col) - middle.col) }
        keys.sort { distance($0) < distance($1) }
        wanted = keys
        startWorker()
    }

    /// An edit changed the workbook: every block is stale (still drawn until its fresh copy comes).
    func invalidate() {
        generation += 1
    }

    /// Another sheet: drops everything.
    func reset(sheet: Int) {
        self.sheet = sheet
        generation += 1
        blocks = [:]
        anchors = [:]
        merges = []
        wanted = []
    }

    /// Whether every block covering these lines is in (fresh or stale).
    func isLoaded(rows: SheetSpan, cols: SheetSpan) -> Bool {
        guard !rows.isEmpty, !cols.isEmpty else { return true }
        for r in rows.first / Self.blockRows...rows.last / Self.blockRows {
            for c in cols.first / Self.blockCols...cols.last / Self.blockCols where blocks[BlockKey(row: r, col: c)] == nil {
                return false
            }
        }
        return true
    }

    func cell(_ row: Int, _ col: Int) -> SheetDrawCell? {
        let key = Self.key(row, col)
        if let block = blocks[BlockKey(row: row / Self.blockRows, col: col / Self.blockCols)], let cell = block.cells[key] {
            return cell
        }
        return anchors[key]
    }

    /// The merge holding this cell, if any.
    func merge(at row: Int, _ col: Int) -> SheetRange? {
        merges.first { row >= $0.row && row < $0.row + $0.rows && col >= $0.col && col < $0.col + $0.cols }
    }

    /// Merges that meet these lines.
    func merges(rows: SheetSpan, cols: SheetSpan) -> [SheetRange] {
        merges.filter { $0.row <= rows.last && $0.row + $0.rows - 1 >= rows.first && $0.col <= cols.last && $0.col + $0.cols - 1 >= cols.first }
    }

    private func evict(keeping rows: ClosedRange<Int>, _ cols: ClosedRange<Int>) {
        guard blocks.count > 120 else { return }
        let keepRows = (rows.lowerBound - 6)...(rows.upperBound + 6)
        let keepCols = (cols.lowerBound - 3)...(cols.upperBound + 3)
        // Frozen rows and columns (block 0) stay too.
        blocks = blocks.filter { (keepRows.contains($0.key.row) || $0.key.row == 0) && (keepCols.contains($0.key.col) || $0.key.col == 0) }
        rebuildMerges()
    }

    private func rebuildMerges() {
        var seen = Set<SheetRange>()
        merges = blocks.values.flatMap(\.merges).filter { seen.insert($0).inserted }
    }

    private func startWorker() {
        guard worker == nil, !wanted.isEmpty else { return }
        worker = Task { [weak self] in
            while let self, let key = self.nextWanted() {
                await self.load(key)
            }
            self?.worker = nil
            // Something was wanted while the last fetch ran.
            if let self, !self.wanted.isEmpty { self.startWorker() }
        }
    }

    private func nextWanted() -> BlockKey? {
        wanted.isEmpty ? nil : wanted.removeFirst()
    }

    private func load(_ key: BlockKey) async {
        let sheet = self.sheet, generation = self.generation
        let request = SheetViewport.Request(sheet: sheet, row: key.row * Self.blockRows, col: key.col * Self.blockCols,
                                            rows: min(Self.blockRows, SheetLimits.rows - key.row * Self.blockRows),
                                            cols: min(Self.blockCols, SheetLimits.cols - key.col * Self.blockCols))
        let view: SheetViewport
        do {
            view = try await fetch(request)
        } catch {
            // The next scroll asks again (a closed session just stays blank).
            return
        }
        // The sheet changed while this ran: the answer belongs to another one.
        guard sheet == self.sheet else { return }
        let styles = view.styles.map(SheetDrawStyle.init)
        var cells: [Int: SheetDrawCell] = [:]
        for cell in view.cells {
            let style = cell.style.flatMap { styles.indices.contains($0) ? styles[$0] : nil } ?? SheetDrawStyle.plain
            let drawn = SheetDrawCell(cell, style: style)
            let inside = cell.row >= request.row && cell.row < request.row + request.rows
                && cell.col >= request.col && cell.col < request.col + request.cols
            if inside {
                cells[Self.key(cell.row, cell.col)] = drawn
            } else {
                anchors[Self.key(cell.row, cell.col)] = drawn
            }
        }
        blocks[key] = Block(cells: cells, merges: view.merges, generation: generation)
        rebuildMerges()
        var filled = SheetRange(row: request.row, col: request.col, rows: request.rows, cols: request.cols)
        // A merge reaching in from outside redraws whole.
        for merge in view.merges {
            let top = min(filled.row, merge.row), left = min(filled.col, merge.col)
            let bottom = max(filled.row + filled.rows, merge.row + merge.rows)
            let right = max(filled.col + filled.cols, merge.col + merge.cols)
            filled = SheetRange(row: top, col: left, rows: bottom - top, cols: right - left)
        }
        onLoaded(filled)
    }
}
