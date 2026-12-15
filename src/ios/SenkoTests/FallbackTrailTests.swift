import XCTest
@testable import Senko

/// The fallback trail (view-model PR 5).
final class FallbackTrailTests: XCTestCase {
    func testTrailListsEachFailureThenTheFinalError() {
        let final = Senko.LLMError.rateLimited
        let none = FallbackTrail.error(reasons: [], finalError: final)
        XCTAssertEqual((none as? LocalizedError)?.errorDescription, final.errorDescription)
        let trail = FallbackTrail.error(reasons: [("A", "One", "Rate limited"), ("B", "Two", "Empty response")], finalError: final)
        guard case Senko.LLMError.providerError(let message)? = trail as? Senko.LLMError else { return XCTFail("\(trail)") }
        XCTAssertEqual(message, "⚠️ A (One): Rate limited\n⚠️ B (Two): Empty response\n" + (final.errorDescription ?? ""))
    }
}
