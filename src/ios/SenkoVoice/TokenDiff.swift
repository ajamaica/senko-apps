import Foundation

/// Longest-common-subsequence diff over token arrays. Voice spec §10.10.
enum LCSDiff {
    enum Op: Equatable, Sendable {
        case equal([String])
        case replace(old: [String], new: [String])
        case insert([String])
        case delete([String])
    }

    static func diff(_ old: [String], _ new: [String]) -> [Op] {
        if old.isEmpty && new.isEmpty { return [] }
        if old.isEmpty { return [.insert(new)] }
        if new.isEmpty { return [.delete(old)] }
        // The table is (n+1)·(m+1) Ints; past the cap (≈32 MB) fall back to one
        // replace between the shared prefix and suffix instead of allocating it.
        let cells = old.count.multipliedReportingOverflow(by: new.count)
        if cells.overflow || cells.partialValue > maxTableCells {
            return coarseDiff(old, new)
        }

        // suffix[i][j] = LCS length of old[i...] and new[j...].
        let n = old.count, m = new.count
        var suffix = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                suffix[i][j] = old[i] == new[j]
                    ? suffix[i + 1][j + 1] + 1
                    : max(suffix[i + 1][j], suffix[i][j + 1])
            }
        }

        var ops: [Op] = []
        var same: [String] = []
        var removed: [String] = []
        var added: [String] = []

        func flushChange() {
            switch (removed.isEmpty, added.isEmpty) {
            case (false, false): ops.append(.replace(old: removed, new: added))
            case (false, true): ops.append(.delete(removed))
            case (true, false): ops.append(.insert(added))
            case (true, true): break
            }
            removed = []
            added = []
        }

        func flushSame() {
            if !same.isEmpty { ops.append(.equal(same)) }
            same = []
        }

        var i = 0, j = 0
        while i < n && j < m {
            if old[i] == new[j] {
                flushChange()
                same.append(old[i])
                i += 1
                j += 1
            } else {
                flushSame()
                if suffix[i + 1][j] >= suffix[i][j + 1] {
                    removed.append(old[i])
                    i += 1
                } else {
                    added.append(new[j])
                    j += 1
                }
            }
        }
        if i < n || j < m { flushSame() }
        removed.append(contentsOf: old[i...])
        added.append(contentsOf: new[j...])
        flushSame()
        flushChange()
        return ops
    }

    /// Largest LCS table built; bigger inputs use `coarseDiff`.
    static let maxTableCells = 4_000_000

    /// Shared prefix, one changed middle, shared suffix.
    static func coarseDiff(_ old: [String], _ new: [String]) -> [Op] {
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }

        let removed = Array(old[prefix..<(old.count - suffix)])
        let added = Array(new[prefix..<(new.count - suffix)])
        var ops: [Op] = []
        if prefix > 0 { ops.append(.equal(Array(old[..<prefix]))) }
        switch (removed.isEmpty, added.isEmpty) {
        case (false, false): ops.append(.replace(old: removed, new: added))
        case (false, true): ops.append(.delete(removed))
        case (true, false): ops.append(.insert(added))
        case (true, true): break
        }
        if suffix > 0 { ops.append(.equal(Array(old[(old.count - suffix)...]))) }
        return ops
    }
}

/// Diff helpers used by the correction engine and the edit recorder.
enum VoiceCorrectionDiff {
    /// One replaced span: the original wording and its replacement.
    typealias TokenPair = (from: String, to: String)

    /// Longer/shorter length ratio above which a replacement is not a token swap.
    static let maxPairLengthRatio = 8.0

    /// Character edit distance divided by the longer text's length (0 when both are empty).
    static func charChangeRatio(from: String, to: String) -> Double {
        let lhs = Array(from), rhs = Array(to)
        let longest = max(lhs.count, rhs.count)
        guard longest > 0 else { return 0 }
        return Double(PinyinNormalizer.levenshtein(lhs, rhs)) / Double(longest)
    }

    /// Replaced spans between two texts, compared token by token with the shared
    /// segmenter. Inserts and deletes produce no pair, nor do lopsided replacements.
    static func tokenPairs(from: String, to: String) -> [TokenPair] {
        let segmenter = TextSegmenter.shared
        let ops = LCSDiff.diff(segmenter.segment(from), segmenter.segment(to))
        var pairs: [TokenPair] = []
        for op in ops {
            guard case let .replace(old, new) = op else { continue }
            let lhs = joinTokens(old), rhs = joinTokens(new)
            guard !lhs.isEmpty, !rhs.isEmpty, lhs != rhs else { continue }
            let shorter = Double(min(lhs.count, rhs.count))
            let longer = Double(max(lhs.count, rhs.count))
            guard longer / shorter <= maxPairLengthRatio else { continue }
            pairs.append((from: lhs, to: rhs))
        }
        return pairs
    }

    /// Joins tokens back into text, putting a space only between two ASCII
    /// alphanumerics that would otherwise run together.
    static func joinTokens(_ tokens: [String]) -> String {
        var result = ""
        for token in tokens where !token.isEmpty {
            if let last = result.last, let first = token.first,
               VoiceLexicon.isASCIIAlphanumeric(last), VoiceLexicon.isASCIIAlphanumeric(first) {
                result.append(" ")
            }
            result += token
        }
        return result
    }
}
