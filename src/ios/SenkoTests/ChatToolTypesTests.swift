import XCTest
@testable import Senko

/// The tool text types (view-model PR 2) against the old logic in
/// `LegacyChatTools`, on generated inputs with a fixed seed.
final class ChatToolTypesTests: XCTestCase {
    /// A small deterministic generator, so failures reproduce.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    private var random = Seeded(state: 0x5E1C0)

    private func text(_ alphabet: [String], length: ClosedRange<Int>) -> String {
        (0..<Int.random(in: length, using: &random)).map { _ in alphabet.randomElement(using: &random)! }.joined()
    }

    private let editAlphabet = ["a", "b", " ", " ", "\n", "\t", "\u{201C}", "\u{201D}", "\u{2018}", "\u{2019}", "\"", "'", "é", "e\u{301}", "\r\n", "🙂"]

    func testReadWindowMatchesTheOldReaderEverywhere() {
        let alphabet = ["x", "y", "\n", "\n", "é", "🙂", "\r\n", " "]
        for _ in 0..<3_000 {
            let body = text(alphabet, length: 0...120)
            let offset = Int.random(in: 1...30, using: &random)
            let lines: Int? = Bool.random(using: &random) ? Int.random(in: 1...20, using: &random) : nil
            let maxLength = Int.random(in: 1...140, using: &random)
            let tail = Bool.random(using: &random)
            let window = FileReadWindow.make(body, offset: offset, lineLimit: lines, maxLength: maxLength, fromEnd: tail)
            let new = window.header(path: "/p", bytes: 7) + "\n" + window.text
            let old = LegacyChatTools.read(body, bytes: 7, path: "/p", offset: offset, maxLines: lines, maxLength: maxLength,
                                           direction: tail ? "tail" : "head")
            XCTAssertEqual(new, old, "body=\(body.debugDescription) offset=\(offset) lines=\(String(describing: lines)) max=\(maxLength) tail=\(tail)")
        }
    }

    func testEditMatcherMatchesTheOldMatcherEverywhere() {
        for round in 0..<4_000 {
            let file = text(editAlphabet, length: 0...80)
            let needle: String
            if round % 3 == 0, !file.isEmpty {
                // A slice of the file, retyped the way models do.
                let chars = Array(file)
                let a = Int.random(in: 0..<chars.count, using: &random)
                let b = Int.random(in: a...min(chars.count, a + 25), using: &random)
                needle = String(chars[a..<b])
                    .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{2019}", with: "'")
                    .replacingOccurrences(of: "  ", with: " ")
            } else {
                needle = text(editAlphabet, length: 0...8)
            }
            let old = LegacyChatTools.edit(needle, in: file)
            let new: LegacyChatTools.EditOutcome
            switch FileEditMatcher.locate(needle, in: file) {
            case .exact(let r): new = .ranges(r.map { LegacyChatTools.offsets($0, in: file) }, fuzzy: false)
            case .folded(let r): new = .ranges(r.map { LegacyChatTools.offsets($0, in: file) }, fuzzy: true)
            case .missing(let hint): new = .missing(hint)
            }
            XCTAssertEqual(new, old, "file=\(file.debugDescription) needle=\(needle.debugDescription)")
        }
    }

    func testMemoryListingAndSearchMatchTheOldTool() {
        let words = ["boots", "Coffee", "trail", "map", " ", " ", "\n", "\n", "é"]
        let markers = ["<!-- 2025-01-02 09:00:00 -->\n", "<!-- 2025-01-02 08:00:00 -->\n", "<!-- 2024-12-31 23:59:59 -->\n",
                       "<!-- broken -->\n", "<!-- 2025-02-30 10:00:00 -->\n", ""]
        let names = ["GLOBAL.md", "2025-03-01.md", "2025-01-02.md", "notes.md", "2024-07-04.md"]
        for _ in 0..<600 {
            var files: [(label: String, content: String)] = []
            for name in names.shuffled(using: &random).prefix(Int.random(in: 0...4, using: &random)) {
                let entries = (0..<Int.random(in: 0...6, using: &random)).map { _ in
                    markers.randomElement(using: &random)! + text(words, length: 0...12)
                }
                files.append((name, entries.joined(separator: "\n")))
            }
            let keywordText = text(["boots", "COFFEE", "map", "zebra", " ", "\t"], length: 0...4)
            let typed = files.map { MemoryText.File(name: $0.label, text: $0.content) }
            XCTAssertEqual(MemoryText.listing(typed), LegacyChatTools.memoryListing(files))
            let keywords = MemoryText.keywords(keywordText)
            if !keywords.isEmpty {
                XCTAssertEqual(MemoryText.search(typed, keywords: keywords),
                               LegacyChatTools.memorySearch(files, keywordText: keywordText), "keywords=\(keywordText)")
            }
        }
    }

    func testMemoryCapsMatchTheOldTool() {
        let big = (0..<900).map { "<!-- 2025-01-01 10:\(String(format: "%02d", $0 % 60)):00 -->\nhit \($0) " + String(repeating: "w", count: $0 % 400) }
            .joined(separator: "\n")
        let files = [(label: "2025-01-01.md", content: big), (label: "2025-01-02.md", content: (0..<700).map { "line \($0)" }.joined(separator: "\n"))]
        let typed = files.map { MemoryText.File(name: $0.label, text: $0.content) }
        XCTAssertEqual(MemoryText.listing(typed), LegacyChatTools.memoryListing(files))
        XCTAssertEqual(MemoryText.search(typed, keywords: ["hit"]), LegacyChatTools.memorySearch(files, keywordText: "hit"))
        let small = [(label: "2025-01-01.md", content: (0..<90).map { "<!-- 2025-01-01 10:00:\(String(format: "%02d", $0 % 60)) -->\nhit" }.joined(separator: "\n"))]
        XCTAssertEqual(MemoryText.search(small.map { MemoryText.File(name: $0.label, text: $0.content) }, keywords: ["hit"]),
                       LegacyChatTools.memorySearch(small, keywordText: "hit"))
    }

    func testTerminalOutputMatchesTheOldCleaner() {
        let alphabet = ["a", "b", "\r", "\r", "\n", "\n", "\u{1B}", "[", "0", ";", "3", "m", "]", "\u{07}", "\\", "K", "中", "\r\n"]
        for _ in 0..<5_000 {
            let raw = text(alphabet, length: 0...40)
            XCTAssertEqual(TerminalOutput.cleaned(raw), LegacyChatTools.sanitize(raw))
            let limit = Int.random(in: 2...30, using: &random)
            XCTAssertEqual(TerminalOutput.clipped(raw, limit: limit), LegacyChatTools.truncate(raw, limit: limit))
        }
    }

    func testToolArguments() {
        let args = ToolArguments(json: #"{"path":"//a/./b","offset":3,"ratio":2.5,"append":true,"n":1}"#)
        XCTAssertEqual(args?.path(), GuestPaths.normalize("//a/./b"))
        XCTAssertEqual(args?.int("offset"), 3)
        XCTAssertNil(args?.int("ratio"))
        XCTAssertEqual(args?.bool("append"), true)
        XCTAssertNil(ToolArguments(json: "[1]"))
        XCTAssertNil(ToolArguments(json: "nope"))
    }
}
