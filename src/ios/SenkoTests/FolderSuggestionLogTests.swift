import XCTest
@testable import Senko

/// A failed folder suggestion logs the failure's kind, status and length only.
final class FolderSuggestionLogTests: XCTestCase {
    func testLogLineCarriesNoErrorText() {
        let provider = LLMError.providerError(message: "[429] made-up reply naming the user's private chat titles")
        let line = FolderPickerSheet.failureLogLine(provider)
        XCTAssertFalse(line.contains("private chat titles"), line)
        XCTAssertTrue(line.contains("kind=providerError"), line)
        XCTAssertTrue(line.contains("status=429"), line)
        XCTAssertTrue(line.contains("length="), line)

        let parse = NSError(domain: "TitleGen", code: -2,
                            userInfo: [NSLocalizedDescriptionKey: "Unparseable suggestion: made-up model reply"])
        let other = FolderPickerSheet.failureLogLine(parse)
        XCTAssertFalse(other.contains("made-up model reply"), other)
        XCTAssertTrue(other.contains("TitleGen -2"), other)
    }
}
