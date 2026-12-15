import UIKit
import XCTest
@testable import Senko

/// Chat spec part C (§C.7, test gaps C.12 16–17; R-C2): large-document
/// pagination thresholds (including the CJK watchdog regression of
/// 2026-08-20, crash 6B7E545B), the segment splitter and the streaming fade.
///
/// Replaces the old standalone CJK pagination script, which embedded the
/// production functions verbatim. These scenarios exercise the app's own
/// entry points instead.
@MainActor
final class ChatPaginationFadeCharacterizationTests: XCTestCase {

    // MARK: - Threshold

    private func chinese(_ n: Int) -> String { String(repeating: "中", count: n) }
    private func latin(_ n: Int) -> String { String(repeating: "a", count: n) }
    /// Chinese prose with the usual Markdown scaffolding, cut to exactly `n` characters.
    private func scaffoldedChinese(_ n: Int) -> String {
        let section = "## 标题\n\n这是一段中文内容，用于测试。\n\n"
        return String(String(repeating: section, count: n / section.count + 1).prefix(n))
    }

    private func threshold(_ text: String) -> Int { PaginatedMarkdownView.effectiveThreshold(for: text) }
    /// The view paginates when the Character count exceeds the effective threshold.
    private func paginates(_ text: String) -> Bool { text.count > threshold(text) }

    func testThresholdIsLowerForCJKHeavyText() {
        XCTAssertEqual(threshold(chinese(25_000)), 20_000)
        XCTAssertEqual(threshold(latin(25_000)), 50_000)
        XCTAssertEqual(threshold(scaffoldedChinese(1_000)), 20_000, "Markdown scaffolding still counts as CJK-heavy")
        XCTAssertEqual(threshold(String(repeating: "あア", count: 50)), 20_000, "kana")
        XCTAssertEqual(threshold(String(repeating: "한글", count: 50)), 20_000, "Hangul")
        XCTAssertEqual(threshold("、。「」（）"), 20_000, "CJK punctuation counts")
        XCTAssertEqual(threshold(latin(900) + chinese(100)), 50_000, "10% Chinese does not trip the lower threshold")
        XCTAssertEqual(threshold(""), 50_000)
    }

    func testCJKRatio() {
        XCTAssertEqual(PaginatedMarkdownView.cjkRatio(of: ""), 0)
        XCTAssertEqual(PaginatedMarkdownView.cjkRatio(of: chinese(100)), 1)
        XCTAssertEqual(PaginatedMarkdownView.cjkRatio(of: latin(100)), 0)
        XCTAssertEqual(PaginatedMarkdownView.cjkRatio(of: "中a"), 0.5)
        XCTAssertEqual(PaginatedMarkdownView.cjkRatio(of: latin(70) + chinese(30)), 0.3, accuracy: 1e-9)
        XCTAssertEqual(threshold(latin(70) + chinese(30)), 50_000, "exactly 30% is not above the trigger")
    }

    func testReportedCrashCaseAndBoundaries() {
        XCTAssertTrue(paginates(chinese(40_000)), "the reported crash: 40K Chinese paginates")
        XCTAssertFalse(paginates(latin(40_000)))

        XCTAssertFalse(paginates(chinese(5_000)))
        XCTAssertFalse(paginates(chinese(19_999)))
        XCTAssertFalse(paginates(chinese(20_000)), "at the threshold stays single-shot")
        XCTAssertTrue(paginates(chinese(20_001)))

        XCTAssertTrue(paginates(latin(50_001)))
        XCTAssertTrue(paginates(latin(60_000)))
        XCTAssertTrue(paginates(chinese(60_000)))
        XCTAssertFalse(paginates(latin(50_000)))

        XCTAssertFalse(paginates(latin(30_000)))
        XCTAssertTrue(paginates(scaffoldedChinese(30_000)))
        XCTAssertFalse(paginates(""))
    }

    func testSegmentTargetSize() {
        XCTAssertEqual(PaginatedMarkdownView.segmentTargetSize, 10_000)
    }

    // MARK: - splitMarkdownIntoSegments

    func testSplitCutsAfterBlankLines() {
        let a = String(repeating: "A", count: 6), b = String(repeating: "B", count: 6)
        XCTAssertEqual(splitMarkdownIntoSegments(a + "\n\n" + b, targetSize: 5), [a, b])
        XCTAssertEqual(splitMarkdownIntoSegments("abc", targetSize: 5), ["abc"])
        XCTAssertEqual(splitMarkdownIntoSegments("abcde", targetSize: 5), ["abcde"], "at the target → [input]")
        XCTAssertEqual(splitMarkdownIntoSegments("  \n\n", targetSize: 5), ["  \n\n"], "short input is returned unchanged")
    }

    func testSplitKeepsAFencedBlockWhole() {
        let fence = "```\n" + (1...5).map { "line \($0)\n\n" }.joined() + "```"
        let md = "intro text\n\n" + fence + "\n\noutro text"
        let segments = splitMarkdownIntoSegments(md, targetSize: 8)
        XCTAssertEqual(segments, ["intro text", fence, "outro text"])
    }

    /// Trailing newlines are trimmed; blank lines after the first cut stay at
    /// the start of the next segment.
    func testSplitTrimsTrailingNewlinesButKeepsLeadingBlankLines() {
        let md = "first para\n\n\n\n   \n\nsecond para\n\n"
        XCTAssertEqual(splitMarkdownIntoSegments(md, targetSize: 4), ["first para", "\n\n   \n\nsecond para"])
    }

    // MARK: - TextFadeAnimator

    private func alphas(_ storage: NSTextStorage) -> [CGFloat] {
        (0..<storage.length).map { i in
            var a: CGFloat = -1
            (storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? UIColor)?.getWhite(nil, alpha: &a)
            return a
        }
    }

    private func colors(_ storage: NSTextStorage) -> [UIColor?] {
        (0..<storage.length).map { storage.attribute(.foregroundColor, at: $0, effectiveRange: nil) as? UIColor }
    }

    private func runLoop(for seconds: TimeInterval) {
        let e = expectation(description: "wait")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { e.fulfill() }
        wait(for: [e], timeout: seconds + 5)
    }

    func testFadeStartsTransparentAndEndsOnTheExactOriginalColour() {
        let original = UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        let storage = NSTextStorage(string: "hello, world", attributes: [.foregroundColor: original])
        var redraws = 0
        let animator = TextFadeAnimator { redraws += 1 }
        animator.scheduleAnimation(for: NSRange(location: 0, length: storage.length), in: storage)

        XCTAssertEqual(alphas(storage), Array(repeating: 0, count: storage.length), "every character starts at alpha 0")
        XCTAssertGreaterThanOrEqual(redraws, 1)

        runLoop(for: 0.75)
        XCTAssertTrue(colors(storage).allSatisfy { $0 == original }, "\(colors(storage))")
        let settled = redraws
        runLoop(for: 0.2)
        XCTAssertEqual(redraws, settled, "the display link stopped once every unit finished")
        withExtendedLifetime(animator) {}
    }

    func testOversizedAppendIsNotAnimated() {
        let text = (0..<200).map { "w\($0)" }.joined(separator: " ")
        let storage = NSTextStorage(string: text, attributes: [.foregroundColor: UIColor.red])
        let animator = TextFadeAnimator {}
        animator.scheduleAnimation(for: NSRange(location: 0, length: storage.length), in: storage)
        XCTAssertTrue(colors(storage).allSatisfy { $0 == UIColor.red })
    }

    func testCancelAllRestoresColoursAtOnce() {
        let storage = NSTextStorage(string: "one two three", attributes: [.foregroundColor: UIColor.blue])
        var redraws = 0
        let animator = TextFadeAnimator { redraws += 1 }
        animator.scheduleAnimation(for: NSRange(location: 4, length: 9), in: storage)
        XCTAssertEqual(alphas(storage).prefix(4), [1, 1, 1, 1], "text outside the range keeps its colour")
        XCTAssertEqual(Array(alphas(storage).suffix(9)), Array(repeating: 0, count: 9))
        animator.cancelAll()
        XCTAssertTrue(colors(storage).allSatisfy { $0 == UIColor.blue })
        let after = redraws
        runLoop(for: 0.2)
        XCTAssertEqual(redraws, after, "no frames after cancelAll")
    }

    func testOutOfBoundsOrEmptyRangesAreIgnored() {
        let storage = NSTextStorage(string: "abc", attributes: [.foregroundColor: UIColor.green])
        var redraws = 0
        let animator = TextFadeAnimator { redraws += 1 }
        animator.scheduleAnimation(for: NSRange(location: 3, length: 2), in: storage)
        animator.scheduleAnimation(for: NSRange(location: 0, length: 0), in: storage)
        XCTAssertEqual(redraws, 0)
        XCTAssertTrue(colors(storage).allSatisfy { $0 == UIColor.green })
        // A range running past the end is clamped.
        animator.scheduleAnimation(for: NSRange(location: 1, length: 99), in: storage)
        XCTAssertEqual(alphas(storage), [1, 0, 0])
        animator.cancelAll()
    }
}
