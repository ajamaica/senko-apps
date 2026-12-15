import Foundation
import NaturalLanguage

/// Stateless routing; each system tokenizer is confined to its calling thread.
final class TextSegmenter: @unchecked Sendable {
    static let shared = TextSegmenter()
    private init() {}

    func isMajorityChinese(_ text: String) -> Bool {
        let sample = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)
        var han = 0
        var total = 0
        for scalar in sample.unicodeScalars {
            if (0x3040...0x30FF).contains(scalar.value) { return false }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            total += 1
            if (0x4E00...0x9FFF).contains(scalar.value) { han += 1 }
        }
        return total > 0 && han * 2 >= total
    }

    func segment(_ text: String) -> [String] { words(text, search: false) }
    func segmentForSearch(_ text: String) -> [String] { words(text, search: true) }

    func posTag(_ text: String) -> [(token: String, tag: String)] {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, isMajorityChinese(input), SenkoWordDictionary.isAvailable() else { return [] }
        return SenkoWordDictionary.tags(in: input).compactMap { row in
            guard let token = row["token"], let tag = row["tag"] else { return nil }
            return (token, tag)
        }
    }

    private func words(_ text: String, search: Bool) -> [String] {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return [] }
        if isMajorityChinese(input), SenkoWordDictionary.isAvailable() {
            return SenkoWordDictionary.words(in: input, search: search).filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = input
        var result: [String] = []
        tokenizer.enumerateTokens(in: input.startIndex..<input.endIndex) { range, _ in
            let word = String(input[range])
            if !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(word) }
            return true
        }
        return result
    }
}
