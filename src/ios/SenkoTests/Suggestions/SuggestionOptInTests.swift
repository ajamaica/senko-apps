import XCTest
@testable import Senko

final class SuggestionOptInTests: XCTestCase {
    func testShowsCardOnlyWithHistoryAndNoAnswer() {
        XCTAssertTrue(SuggestionOptIn.showsCard(sessionCount: 3, enabled: false, dismissed: false))
        XCTAssertTrue(SuggestionOptIn.showsCard(sessionCount: 40, enabled: false, dismissed: false))
        XCTAssertFalse(SuggestionOptIn.showsCard(sessionCount: 2, enabled: false, dismissed: false))
        XCTAssertFalse(SuggestionOptIn.showsCard(sessionCount: 0, enabled: false, dismissed: false))
        XCTAssertFalse(SuggestionOptIn.showsCard(sessionCount: 3, enabled: true, dismissed: false))
        XCTAssertFalse(SuggestionOptIn.showsCard(sessionCount: 3, enabled: false, dismissed: true))
        XCTAssertFalse(SuggestionOptIn.showsCard(sessionCount: 3, enabled: true, dismissed: true))
    }
}
