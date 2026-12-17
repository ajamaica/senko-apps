import Foundation
import UIKit

/// Token estimates use the bundled cl100k vocabulary; a missing resource stays
/// retryable and yields zero text tokens, matching the established contract.
final class BPETokenizer: @unchecked Sendable {
    static let shared = BPETokenizer()
    private let loading = NSLock()
    private var cachedVocabulary: [Data: Int]?

    // Canonical cl100k pattern from OpenAI tiktoken (MIT).
    // Source and notice: scripts/tests/ios-text-utilities/public-token-pattern.json
    // and tiktoken-MIT-LICENSE.txt. No inherited Senko implementation is used.
    private let pieces = try! NSRegularExpression(pattern: #"'(?i:[sdmt]|ll|ve|re)|[^\r\n\p{L}\p{N}]?+\p{L}++|\p{N}{1,3}+| ?[^\s\p{L}\p{N}]++[\r\n]*+|\s++$|\s*[\r\n]|\s+(?!\S)|\s"#)

    private init() {}

    func countTokens(_ text: String) -> Int {
        guard !text.isEmpty, let ranks = vocabulary() else { return 0 }
        let string = text as NSString
        var count = 0
        pieces.enumerateMatches(in: text, range: NSRange(location: 0, length: string.length)) { match, _, _ in
            guard let match else { return }
            let bytes = Array(string.substring(with: match.range).utf8)
            if ranks[Data(bytes)] != nil { count += 1 }
            else { count += Self.mergedCount(bytes, ranks: ranks) }
        }
        return count
    }

    func countImageTokens(_ data: Data) -> Int {
        guard let image = UIImage(data: data), let pixels = image.cgImage else { return 1000 }
        let width = Double(pixels.width), height = Double(pixels.height)
        let scale = min(1, 2048 / max(width, height))
        let columns = Int(ceil(width * scale / 32))
        let rows = Int(ceil(height * scale / 32))
        return max(85, columns * rows)
    }

    func countPartTokens(_ part: AgentContentPart) -> Int {
        switch part {
        case .text(let text):
            return countTokens(text)
        case .imageData(let data, _, _):
            return countImageTokens(data)
        case .toolUse(_, let name, let input):
            // `data(withJSONObject:)` raises an uncatchable exception for invalid input (a NaN, say), so check first.
            let data = JSONSerialization.isValidJSONObject(input) ? try? JSONSerialization.data(withJSONObject: input) : nil
            let encoded = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return countTokens(name) + countTokens(encoded) + 4
        case .toolResult(_, let name, let content, _, let imageData, _, _, _):
            let image = imageData.map(countImageTokens) ?? 0
            return countTokens(name) + countTokens(content) + image + 4
        }
    }

    private func vocabulary() -> [Data: Int]? {
        loading.lock()
        defer { loading.unlock() }
        if let cachedVocabulary { return cachedVocabulary }
        let source: String
        if let xzURL = Bundle.main.url(forResource: "cl100k_base.tiktoken", withExtension: "xz"),
           let compressed = try? Data(contentsOf: xzURL),
           let data = try? (compressed as NSData).decompressed(using: .lzma) as Data,
           let text = String(data: data, encoding: .utf8) {
            source = text
        } else if let url = Bundle.main.url(forResource: "cl100k_base", withExtension: "tiktoken"),
                  let text = try? String(contentsOf: url, encoding: .utf8) {
            source = text
        } else {
            return nil
        }
        var ranks: [Data: Int] = [:]
        ranks.reserveCapacity(100_256)
        for line in source.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
            guard fields.count == 2, let token = Data(base64Encoded: String(fields[0])),
                  let rank = Int(fields[1]) else { continue }
            ranks[token] = rank
        }
        cachedVocabulary = ranks
        return ranks
    }

    private struct Span {
        let start: Int
        var end: Int
        var previous: Int
        var next: Int
        var generation = 0
        var live = true
    }

    private struct Merge {
        let rank: Int
        let left: Int
        let right: Int
        let leftGeneration: Int
        let rightGeneration: Int

        func precedes(_ other: Merge) -> Bool {
            rank == other.rank ? left < other.left : rank < other.rank
        }
    }

    /// Stale records are discarded when popped. Each merge updates just its two
    /// new neighboring pairs; untouched pairs retain their existing queue records.
    private struct MergeQueue {
        private var values: [Merge] = []

        mutating func insert(_ value: Merge) {
            values.append(value)
            var child = values.count - 1
            while child > 0 {
                let parent = (child - 1) / 2
                guard values[child].precedes(values[parent]) else { break }
                values.swapAt(child, parent)
                child = parent
            }
        }

        mutating func take() -> Merge? {
            guard let first = values.first else { return nil }
            let last = values.removeLast()
            guard !values.isEmpty else { return first }
            values[0] = last
            var parent = 0
            while parent * 2 + 1 < values.count {
                var child = parent * 2 + 1
                if child + 1 < values.count, values[child + 1].precedes(values[child]) { child += 1 }
                guard values[child].precedes(values[parent]) else { break }
                values.swapAt(parent, child)
                parent = child
            }
            return first
        }
    }

    private static func mergedCount(_ bytes: [UInt8], ranks: [Data: Int]) -> Int {
        guard !bytes.isEmpty else { return 0 }
        var spans = bytes.indices.map { Span(start: $0, end: $0 + 1, previous: $0 - 1,
                                             next: $0 + 1 < bytes.count ? $0 + 1 : -1) }
        var queue = MergeQueue()
        func candidate(_ left: Int) -> Merge? {
            guard left >= 0, spans[left].live else { return nil }
            let a = spans[left], right = a.next
            guard right >= 0 else { return nil }
            let b = spans[right]
            guard let rank = ranks[Data(bytes[a.start..<b.end])] else { return nil }
            return Merge(rank: rank, left: left, right: right,
                         leftGeneration: a.generation, rightGeneration: b.generation)
        }
        for index in bytes.indices {
            if let merge = candidate(index) { queue.insert(merge) }
        }
        while let merge = queue.take() {
            let a = merge.left, b = merge.right
            guard spans[a].live, spans[b].live, spans[a].next == b,
                  spans[a].generation == merge.leftGeneration,
                  spans[b].generation == merge.rightGeneration else { continue }
            let after = spans[b].next
            spans[a].end = spans[b].end
            spans[a].next = after
            spans[a].generation += 1
            spans[b].live = false
            spans[b].generation += 1
            if after >= 0 { spans[after].previous = a }
            if let before = candidate(spans[a].previous) { queue.insert(before) }
            if let following = candidate(a) { queue.insert(following) }
        }
        var index = 0
        var count = 0
        while index >= 0 {
            let span = spans[index]
            if ranks[Data(bytes[span.start..<span.end])] != nil { count += 1 }
            index = span.next
        }
        return count
    }
}
