import Foundation

/// Shared punctuation boundaries for voice context and correction diffs.
enum SentenceSplitter {
    static let terminators: Set<Character> = Set("。！？；….!?;")

    static func isTerminator(_ character: Character) -> Bool { terminators.contains(character) }

    static func split(_ text: String) -> [String] {
        var result: [String] = []
        var start = text.startIndex
        for index in text.indices where isTerminator(text[index]) {
            let end = text.index(after: index)
            let sentence = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { result.append(sentence) }
            start = end
        }
        let tail = text[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }
}
