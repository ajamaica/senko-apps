import XCTest
@testable import Senko

/// `ToolOutputText` / `ToolTextReveal` (chat-core PR 8): fixed cases, and the
/// rewrite checked against the pre-rewrite helpers (`LegacyToolText`) on a few
/// thousand generated outputs full of escapes, controls and long lines.
final class ToolOutputTextTests: XCTestCase {
    // MARK: Fixed cases

    func testSanitizeStripsEscapesAndControls() {
        XCTAssertEqual(ToolOutputText.sanitize(""), "")
        XCTAssertEqual(ToolOutputText.sanitize("\u{1B}[1;32mok\u{1B}[0m"), "ok")
        XCTAssertEqual(ToolOutputText.sanitize("a\u{1B}]0;title\u{07}b"), "ab")
        XCTAssertEqual(ToolOutputText.sanitize("a\u{1B}]8;;x\u{1B}\\b"), "ab")
        XCTAssertEqual(ToolOutputText.sanitize("a\u{1B}Mb\u{1B}"), "ab")
        XCTAssertEqual(ToolOutputText.sanitize("one\r\ntwo\tthree"), "one\ntwo\tthree")
        XCTAssertEqual(ToolOutputText.sanitize("\u{00}\u{07}\u{7F}\u{85}x"), "\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}x")
        // An unterminated CSI / OSC swallows the rest.
        XCTAssertEqual(ToolOutputText.sanitize("keep\u{1B}[12;3"), "keep")
        XCTAssertEqual(ToolOutputText.sanitize("keep\u{1B}]never ends"), "keep")
    }

    func testSanitizeWrapsLongLinesKeepingTrailingNewline() {
        let long = String(repeating: "x", count: 4500)
        let wrapped = ToolOutputText.sanitize(long + "\nshort\n")
        let lines = wrapped.split(separator: "\n", omittingEmptySubsequences: false)
        // [pinned, unchanged] Wrapping re-joins every line with a newline,
        // the empty one after the final "\n" too: the text gains one blank
        // line at its end (only when something was wrapped).
        XCTAssertEqual(lines.map(\.count), [2000, 2000, 500, 5, 0, 0])
        XCTAssertEqual(ToolOutputText.sanitize("short\n"), "short\n")
        XCTAssertFalse(ToolOutputText.sanitize(long).hasSuffix("\n"))
        // Exactly at the limit is left alone.
        let edge = String(repeating: "y", count: 2000)
        XCTAssertEqual(ToolOutputText.sanitize(edge), edge)
    }

    func testShellLineLinksOnlyExplicitWebURLs() {
        let line = ToolOutputText.shellLine("see https://example.com/a, http://b.org and github.com/x /p/github.com/y")
        let links = line.runs.compactMap { $0.link?.absoluteString }
        XCTAssertEqual(links, ["https://example.com/a", "http://b.org"])
        XCTAssertNil(ToolOutputText.shellLine("no links here").runs.first?.link)
    }

    func testChunksSliceFortyLinesWithFirstLineIds() {
        let text = (1...85).map(String.init).joined(separator: "\n")
        let chunks = ToolOutputText.chunks(text)
        XCTAssertEqual(chunks.map(\.id), [0, 40, 80])
        XCTAssertEqual(chunks.last?.text, "81\n82\n83\n84\n85")
        XCTAssertEqual(ToolOutputText.chunks(""), [ToolTextChunk(id: 0, text: "")])
    }

    func testLiveChunksKeepTheNewestLinesAndGlobalIds() {
        let text = (1...600).map(String.init).joined(separator: "\n")
        let chunks = ToolOutputText.liveChunks(text)
        XCTAssertEqual(chunks.first?.id, 100)
        XCTAssertTrue(chunks.first?.text.hasPrefix("101\n") ?? false)
        XCTAssertEqual(chunks.count, 13)
        XCTAssertEqual(chunks.last?.text, (581...600).map(String.init).joined(separator: "\n"))
    }

    func testDiffChunksPrefixEveryLine() {
        XCTAssertEqual(ToolOutputText.diffChunks("a\nb\n", prefix: "- "), [ToolTextChunk(id: 0, text: "- a\n- b\n- ")])
    }

    func testLabels() {
        XCTAssertEqual(ToolOutputText.byteCount(0), "0 B")
        XCTAssertEqual(ToolOutputText.byteCount(1023), "1023 B")
        XCTAssertEqual(ToolOutputText.byteCount(1536), "1.5 KB")
        XCTAssertEqual(ToolOutputText.byteCount(3 * 1024 * 1024), "3.0 MB")
        XCTAssertEqual(ToolOutputText.duration(0.42), "0.4s")
        XCTAssertEqual(ToolOutputText.duration(59.4), "59s")
        XCTAssertEqual(ToolOutputText.duration(125.9), "2m 5s")
        XCTAssertEqual(ToolOutputText.errorMessage("  Error: old_string not found\n"), "old_string not found")
        XCTAssertEqual(ToolOutputText.errorMessage("Errors: kept"), "Errors: kept")
        XCTAssertEqual(ToolOutputText.parenthesisedDetail("Edited /a (1 replacement, 2 bytes) (x)"), "(1 replacement, 2 bytes)")
        XCTAssertNil(ToolOutputText.parenthesisedDetail(""))
        XCTAssertNil(ToolOutputText.parenthesisedDetail(nil))
        XCTAssertEqual(ToolOutputText.tail("1\n2\n3", lines: 2), "2\n3")
    }

    func testRevealWindow() {
        let small = (0..<8).map { ToolTextChunk(id: $0 * 40, text: "x") }
        XCTAssertEqual(ToolTextReveal.initialCount(small), 5)
        XCTAssertEqual(ToolTextReveal.initialCount([]), 0)
        let heavy = (0..<8).map { ToolTextChunk(id: $0, text: String(repeating: "z", count: 6000)) }
        XCTAssertEqual(ToolTextReveal.initialCount(heavy), 2)
        let huge = [ToolTextChunk(id: 0, text: String(repeating: "z", count: 20_000))]
        XCTAssertEqual(ToolTextReveal.initialCount(huge), 1)
        XCTAssertEqual(ToolTextReveal.grown(5, total: 8), 8)
        XCTAssertEqual(ToolTextReveal.grown(5, total: 25), 10)
        XCTAssertEqual(ToolTextReveal.nextBatchLines(revealed: 5, total: 8), 120)
        XCTAssertEqual(ToolTextReveal.nextBatchLines(revealed: 5, total: 25), 200)
    }

    // MARK: Against the pre-rewrite helpers

    /// Deterministic generator (SplitMix64).
    private struct Generator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    }

    private static let pieces: [String] = [
        "\u{1B}[", "\u{1B}]", "\u{1B}\\", "\u{07}", "\u{1B}", "m", "31;1m", "\r", "\n", "\r\n", "\t", "\u{00}",
        "\u{7F}", "\u{85}", "\u{9F}", "a", "word ", "é", "e\u{301}", "👩‍💻", "中文", " https://x.io/p ", "github.com/a",
        "Error: ", "(1 replacement)", "", "\n\n",
    ]

    private func randomText(_ g: inout Generator) -> String {
        var s = ""
        for _ in 0..<g.below(60) {
            if g.below(40) == 0 {
                s += String(repeating: g.below(2) == 0 ? "x" : "é", count: 1990 + g.below(30))
            } else {
                s += Self.pieces[g.below(Self.pieces.count)]
            }
        }
        if g.below(10) == 0 { s += String(repeating: "line\n", count: 30 + g.below(600)) }
        return s
    }

    private func legacy(_ chunks: [(id: Int, text: String)]) -> [ToolTextChunk] {
        chunks.map { ToolTextChunk(id: $0.id, text: $0.text) }
    }

    func testMatchesThePreRewriteHelpers() {
        var g = Generator(state: 0x5E1C0)
        for round in 0..<2500 {
            let text = randomText(&g)
            XCTAssertEqual(ToolOutputText.sanitize(text), LegacyToolText.sanitizeForDisplay(text), "sanitize #\(round)")
            XCTAssertEqual(ToolOutputText.chunks(text), legacy(LegacyToolText.chunkedLines(text)), "chunks #\(round)")
            XCTAssertEqual(ToolOutputText.liveChunks(text), legacy(LegacyToolText.liveChunkedLines(text)), "live #\(round)")
            XCTAssertEqual(ToolOutputText.diffChunks(text, prefix: "+ "), legacy(LegacyToolText.chunkedDiffLines(text, prefix: "+ ")),
                           "diff #\(round)")
            let size = 1 + g.below(50)
            XCTAssertEqual(ToolOutputText.chunks(text, size: size), legacy(LegacyToolText.chunkedLines(text, chunkSize: size)))
            XCTAssertEqual(ToolOutputText.liveChunks(text, size: size, limit: 1 + g.below(40)).count > 0, true)
            let chunks = ToolOutputText.chunks(text)
            XCTAssertEqual(ToolTextReveal.initialCount(chunks), LegacyToolText.initialRevealCount(chunks.map { ($0.id, $0.text) }))
            XCTAssertEqual(ToolOutputText.errorMessage(text), LegacyToolText.trimmedErrorMessage(text))
            if round % 10 == 0 {
                XCTAssertEqual(ToolOutputText.shellLine(text), LegacyToolText.attributedShellLine(text), "shell line #\(round)")
            }
        }
        for limit in [1, 2, 7, 40, 499, 500, 501] {
            let text = (0..<(limit * 2)).map(String.init).joined(separator: "\n")
            XCTAssertEqual(ToolOutputText.liveChunks(text, size: 7, limit: limit),
                           legacy(LegacyToolText.liveChunkedLines(text, chunkSize: 7, maxLines: limit)))
        }
        for bytes in [0, 1, 1023, 1024, 1025, 99_999, 1_048_575, 1_048_576, 9_999_999] {
            XCTAssertEqual(ToolOutputText.byteCount(bytes), LegacyToolText.formatBytes(bytes))
        }
        for seconds in [0, 0.04, 0.95, 0.999, 1, 1.5, 59.4, 59.6, 60, 61.2, 3599.9, 7322] {
            XCTAssertEqual(ToolOutputText.duration(seconds), LegacyToolText.formatDuration(seconds), "\(seconds)")
        }
    }
}
