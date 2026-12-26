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

    /// One model, no fallback: the trail's only line would repeat the final error, so the error stands alone.
    func testASingleFailureThatIsTheFinalErrorIsNotSaidTwice() {
        let final = Senko.LLMError.providerError(message: "A Senko subscription is required to use this model on this device.")
        let alone = FallbackTrail.error(reasons: [("Senko", "Senko", final.fallbackReason)], finalError: final)
        XCTAssertEqual((alone as? LocalizedError)?.errorDescription, final.errorDescription)
        // A different reason is still listed.
        let other = FallbackTrail.error(reasons: [("Senko", "Senko", "Rate limited")], finalError: final)
        XCTAssertEqual((other as? LocalizedError)?.errorDescription,
                       "Provider error: ⚠️ Senko (Senko): Rate limited\n" + (final.errorDescription ?? ""))
    }
}
