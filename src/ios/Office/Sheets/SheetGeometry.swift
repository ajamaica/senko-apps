import Foundation

/// A cell's place, 0-based.
struct SheetCell: Hashable, Sendable {
    var row: Int
    var col: Int

    /// `A1`.
    var a1: String { SheetCell.columnName(col) + String(row + 1) }

    /// `A`, `Z`, `AA`, … for a 0-based column.
    static func columnName(_ col: Int) -> String {
        var n = col + 1
        var letters: [Character] = []
        while n > 0 {
            let rest = (n - 1) % 26
            letters.append(Character(UnicodeScalar(UInt8(65 + rest))))
            n = (n - 1) / 26
        }
        return String(letters.reversed())
    }
}

/// Excel's grid size: the farthest a sheet reaches.
enum SheetLimits {
    static let rows = 1_048_576
    static let cols = 16_384
}

/// One axis of a sheet (its rows or its columns) in points at 100%: every line is
/// `defaultSize` except the runs `SS_LAYOUT` lists, and a hidden line is 0.
/// `offset(of:)` and `index(at:)` are O(log runs), so a 10,000-run sheet scrolls freely.
struct SheetAxis: Equatable, Sendable {
    let defaultSize: Double
    /// Lines `0 ..< count` exist; the grid grows `count` as the user scrolls on.
    var count: Int
    private let starts: [Int]
    private let ends: [Int]
    private let sizes: [Double]
    /// The extra length (size − default, summed) of every run before run `i`.
    private let before: [Double]

    init(defaultSize: Double, runs: [SheetSizeRun], count: Int) {
        self.defaultSize = defaultSize
        self.count = count
        let sorted = runs.filter { $0.count > 0 }.sorted { $0.start < $1.start }
        var starts: [Int] = [], ends: [Int] = [], sizes: [Double] = [], before: [Double] = []
        var extra = 0.0
        for run in sorted {
            // Runs never overlap in SS_LAYOUT; skip any that would, so offsets stay monotonic.
            if let last = ends.last, run.start < last { continue }
            let size = run.hidden ? 0 : run.size
            starts.append(run.start)
            ends.append(run.start + run.count)
            sizes.append(size)
            before.append(extra)
            extra += (size - defaultSize) * Double(run.count)
        }
        (self.starts, self.ends, self.sizes, self.before) = (starts, ends, sizes, before)
    }

    /// The last run starting at or before `index`, if any.
    private func run(at index: Int) -> Int? {
        var low = 0, high = starts.count - 1, found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if starts[mid] <= index { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return found
    }

    /// Where line `index` starts.
    func offset(of index: Int) -> Double {
        let base = Double(index) * defaultSize
        guard let k = run(at: index) else { return base }
        let inside = min(index, ends[k]) - starts[k]
        return base + before[k] + Double(inside) * (sizes[k] - defaultSize)
    }

    func size(of index: Int) -> Double {
        guard let k = run(at: index), index < ends[k] else { return defaultSize }
        return sizes[k]
    }

    var length: Double { offset(of: count) }

    /// The visible line at `position` (clamped to the axis); hidden lines are skipped.
    func index(at position: Double) -> Int {
        guard position > 0 else { return firstShown(from: 0) }
        var low = 0, high = count
        // The largest index whose offset is <= position.
        while high - low > 1 {
            let mid = (low + high) / 2
            if offset(of: mid) <= position { low = mid } else { high = mid }
        }
        return firstShown(from: min(low, max(count - 1, 0)))
    }

    private func firstShown(from index: Int) -> Int {
        var i = index
        while i < count - 1, size(of: i) == 0 { i += 1 }
        return i
    }
}

/// A rectangle of lines, both ends inclusive.
struct SheetSpan: Equatable {
    var first: Int
    var last: Int
    var isEmpty: Bool { last < first }
}

extension SheetAxis {
    /// The lines that intersect `[from, to)`.
    func span(from: Double, to: Double) -> SheetSpan {
        guard count > 0, to > from else { return SheetSpan(first: 0, last: -1) }
        let first = index(at: from)
        var last = index(at: max(from, to - 0.0001))
        last = min(last, count - 1)
        return SheetSpan(first: first, last: last)
    }
}
