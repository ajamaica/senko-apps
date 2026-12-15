import XCTest
@testable import Senko

final class ProviderStoreGroupCodingTests: XCTestCase {
    func testGroupRequiredFieldsStrictStrategiesAndOptionalDefaults() throws {
        let minimal: [String: Any] = ["id": "g", "name": "Group", "memberEntryIds": ["legacy:entry"], "strategy": "fallback"]
        func decode(_ json: [String: Any]) throws -> ModelGroup {
            try JSONDecoder().decode(ModelGroup.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let group = try decode(minimal)
        XCTAssertEqual(group.memberEntryIds, ["legacy:entry"])
        XCTAssertEqual(group.fallbackStrategy, .limited)
        XCTAssertTrue(group.addedMembers.isEmpty); XCTAssertTrue(group.removedMembers.isEmpty)
        XCTAssertNil(group.defaultThinkingLevel); XCTAssertNil(group.contextLimitTokens)
        XCTAssertNil(group.lastContextLimitTokens)
        for key in ["id", "name", "memberEntryIds", "strategy"] {
            var json = minimal; json[key] = nil
            XCTAssertThrowsError(try decode(json), key)
        }
        for key in ["strategy", "fallbackStrategy"] {
            var json = minimal; json[key] = "future"
            XCTAssertThrowsError(try decode(json), key)
        }
        var future = minimal; future["defaultThinkingLevel"] = "future"
        XCTAssertEqual(try decode(future).defaultThinkingLevel, .xhigh)
    }
}
