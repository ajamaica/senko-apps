import XCTest
@testable import Senko

/// Characterisation tests for read-aloud segmentation: how streamed reply text
/// is cut into speakable units, and where a dynamic TTS batch is cut.
///
/// Written against the view-model implementation before it moved into
/// `SpeechSegmenter`, and unchanged since; the expectations are what that code produced, quirks
/// included (an ordered-list "1." becomes its own unit, a bare URL with a dot
/// splits at the dot).
final class SpeechSegmenterTests: XCTestCase {

    // MARK: Helpers

    private func extract(_ text: String, from offset: Int = 0) -> (sentences: [String], newOffset: Int) {
        SpeechSegmenter.extractSentences(from: text, spokenOffset: offset)
    }

    private func split(_ text: String) -> [String] {
        AIChatViewModel.splitIntoSpeechSegments(text)
    }

    private func cut(_ text: String, minChars: Int, maxChars: Int) -> Int {
        let index = SpeechSegmenter.coherentCutIndex(in: text, minChars: minChars, maxChars: maxChars)
        return text.distance(from: text.startIndex, to: index)
    }

    // MARK: Tuning constants

    func testBoundarySetsAndSoftLimit() {
        XCTAssertEqual(SpeechSegmenter.enders, ["。", "！", "？", ".", "!", "?", "\n", "；", ";"])
        XCTAssertEqual(SpeechSegmenter.pauses, ["，", ",", "、", "：", ":"])
        XCTAssertEqual(SpeechSegmenter.softLimit, 60)
        XCTAssertEqual(SpeechSegmenter.cutEnders, ["。", "！", "？", ".", "!", "?", "；", ";"])
    }

    // MARK: Sentence boundaries

    func testSplitsAtSentenceEnders() {
        let r = extract("Hello world. How are you?")
        XCTAssertEqual(r.sentences, ["Hello world.", "How are you?"])
        XCTAssertEqual(r.newOffset, 25)
    }

    func testEndersWithoutSpacesStillSplit() {
        XCTAssertEqual(extract("Ask?Yes!Ok.").sentences, ["Ask?", "Yes!", "Ok."])
    }

    func testUnterminatedTailIsLeftForTheNextDelta() {
        let r = extract("Hello. Wor")
        XCTAssertEqual(r.sentences, ["Hello."])
        XCTAssertEqual(r.newOffset, 6)
    }

    func testTextWithoutAnyBoundaryYieldsNothing() {
        let r = extract("No terminator here")
        XCTAssertEqual(r.sentences, [])
        XCTAssertEqual(r.newOffset, 0)
    }

    func testCJKEnders() {
        let r = extract("你好。世界！再见")
        XCTAssertEqual(r.sentences, ["你好。", "世界！"])
        XCTAssertEqual(r.newOffset, 6)
    }

    func testSemicolonIsAnEnder() {
        let r = extract("€28,98 total; done")
        XCTAssertEqual(r.sentences, ["€28,98 total;"])
        XCTAssertEqual(r.newOffset, 13)
    }

    // MARK: Offsets

    func testResumesFromSpokenOffset() {
        let r = extract("Hello. World.", from: 7)
        XCTAssertEqual(r.sentences, ["World."])
        XCTAssertEqual(r.newOffset, 13)
    }

    func testOffsetAtOrPastEndReturnsOffsetUnchanged() {
        XCTAssertEqual(extract("Hello.", from: 6).newOffset, 6)
        XCTAssertEqual(extract("Hello.", from: 6).sentences, [])
        XCTAssertEqual(extract("Hello.", from: 10).newOffset, 10)
        XCTAssertEqual(extract("Hello.", from: 10).sentences, [])
    }

    func testStreamingPrefixStopsAfterLastBoundary() {
        let r = extract("One. Two. Thr")
        XCTAssertEqual(r.sentences, ["One.", "Two."])
        XCTAssertEqual(r.newOffset, 9)
    }

    // MARK: Numbers

    func testDecimalPointIsNotABoundary() {
        XCTAssertEqual(extract("Price is 28.98 today.").sentences, ["Price is 28.98 today."])
    }

    func testThousandsSeparatorsAreNotPauses() {
        XCTAssertEqual(extract("1,000,000 people came, wow.").sentences, ["1,000,000 people came, wow."])
    }

    func testSentenceEndAfterANumberStillSplits() {
        XCTAssertEqual(extract("He scored 5. Then left.").sentences, ["He scored 5.", "Then left."])
    }

    func testTrailingSeparatorAfterDigitWaitsForMoreText() {
        XCTAssertEqual(extract("Price 28.").sentences, [])
        XCTAssertEqual(extract("Price 28.").newOffset, 0)
        XCTAssertEqual(extract("Price 28,").newOffset, 0)
        XCTAssertEqual(extract("Ratio 3.14.").sentences, [])
        XCTAssertEqual(extract("Ratio 3.14.").newOffset, 0)
    }

    // MARK: Long runs

    func testLongRunIsForceCutAtLastPause() {
        let a = String(repeating: "a", count: 40)
        let b = String(repeating: "b", count: 30)
        let r = extract(a + ", " + b + ".")
        XCTAssertEqual(r.sentences, [a + ",", b + "."])
        XCTAssertEqual(r.newOffset, 73)
    }

    func testLongRunWithoutPauseIsNotCut() {
        XCTAssertEqual(extract(String(repeating: "a", count: 70)).sentences, [])
    }

    func testShortRunWithPausesIsNotCut() {
        XCTAssertEqual(extract("Step: one, two: three").sentences, [])
    }

    // MARK: Code fences

    func testClosedFenceIsSkipped() {
        let text = "Intro.\n```\ncode.\n```\nAfter."
        let r = extract(text)
        XCTAssertEqual(r.sentences, ["Intro.", "After."])
        XCTAssertEqual(r.newOffset, text.count)
    }

    func testUnclosedFenceStopsBeforeTheFence() {
        let r = extract("Intro. ```code.")
        XCTAssertEqual(r.sentences, ["Intro."])
        XCTAssertEqual(r.newOffset, 6)
        XCTAssertEqual(extract("Before ``` mid").newOffset, 0)
    }

    // MARK: Unit cleanup

    func testMarkdownLeadInsAreStripped() {
        XCTAssertEqual(
            extract("# Title\n- item one\n1. first\n> quote\n").sentences,
            ["Title", "item one", "1.", "first", "quote"]
        )
        XCTAssertEqual(extract("* bullet\n12) twelve things\n").sentences, ["bullet", "twelve things"])
    }

    func testSymbolOnlyAndBareURLUnitsAreDropped() {
        let r = extract("!!!\nhttps://example.com/x\nReal text.")
        XCTAssertEqual(r.sentences, ["com/x", "Real text."])
        XCTAssertEqual(r.newOffset, 36)
        XCTAssertEqual(extract("see https://example\n").sentences, ["see https://example"])
    }

    // MARK: splitIntoSpeechSegments

    func testSplitFallsBackToWholeTextWhenNothingIsExtracted() {
        XCTAssertEqual(split("Hello. Wor"), ["Hello."])
        XCTAssertEqual(split("No terminator"), ["No terminator"])
        XCTAssertEqual(split(""), [""])
    }

    // MARK: Dynamic-window cut

    func testCutSendsEverythingWhenItFits() {
        XCTAssertEqual(cut("short", minChars: 1, maxChars: 10), 5)
    }

    func testCutPrefersParagraphBreak() {
        XCTAssertEqual(cut("aaaa.bbbb\ncccc.dddd", minChars: 1, maxChars: 12), 10)
    }

    func testCutFallsBackToLastSentenceEnder() {
        XCTAssertEqual(cut("aaaa.bbbb.cccc.dddd", minChars: 1, maxChars: 12), 10)
        XCTAssertEqual(cut("aaaaaa.bbbbbbbbbbbbb", minChars: 3, maxChars: 12), 7)
    }

    func testCutHardCapsWithoutBoundary() {
        XCTAssertEqual(cut("aaaaaaaaaaaaaaaaaaaa", minChars: 1, maxChars: 12), 12)
    }

    func testCutIgnoresBoundariesBeforeMinChars() {
        XCTAssertEqual(cut("aa\nbbbbbbbbbbbbbbbbbbbb", minChars: 5, maxChars: 12), 12)
    }
}
