import XCTest

@testable import Senko

final class ThinkingLevelTests: XCTestCase {
    func testFrozenNativeThinkingContracts() throws {
        try ProtocolContractFixtures.assertFrozen(
            kinds: ["thinking", "group", "session", "order"], expectedCount: 151)
    }

    private let known: [(String, ThinkingLevel)] = [
        ("off", .off), ("low", .low), ("medium", .medium), ("high", .high),
        ("xhigh", .xhigh), ("max", .max), ("ultra", .ultra),
    ]
    private let specimens: [String] = [
        "",
        " ",
        "\t",
        "\n",
        "\r\n",
        " ",
        "​",
        "\u{0000}",
        "owned response",
        "🦊 Senko",
        "文\n本",
        "á",
        "á",
        "  preserved  ",
        "off",
        "OFF",
        " off",
        "off ",
        "low",
        "LOW",
        " low",
        "low ",
        "medium",
        "MEDIUM",
        " medium",
        "medium ",
        "high",
        "HIGH",
        " high",
        "high ",
        "xhigh",
        "XHIGH",
        " xhigh",
        "xhigh ",
        "max",
        "MAX",
        " max",
        "max ",
        "ultra",
        "ULTRA",
        " ultra",
        "ultra ",
        "future-level",
        "FUTURE-LEVEL",
        " future-level",
        "future-level ",
    ]
    private var unknown: [String] { specimens.filter { raw in !known.contains { $0.0 == raw } } }
    private var groupFields: [String: Any] {
        [
            "id": "owned-protocol-group", "name": "Owned protocol group", "memberEntryIds": [String](),
            "strategy": "fallback", "fallbackStrategy": "limited", "addedMembers": [String: Any](),
            "removedMembers": [String: Any](),
        ]
    }
    private func groupData(_ value: Any?, missing: Bool = false) throws -> Data {
        var fields = groupFields
        if !missing { fields["defaultThinkingLevel"] = value ?? NSNull() }
        return try JSONSerialization.data(withJSONObject: fields)
    }
    private func assertGroup(
        _ value: ModelGroup, level: ThinkingLevel?, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertEqual(value.defaultThinkingLevel, level, file: file, line: line)
        var expected = groupFields
        if let level { expected["defaultThinkingLevel"] = level.rawValue }
        let actual = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary
        XCTAssertEqual(actual, expected as NSDictionary, file: file, line: line)
    }
    private func assertTypeMismatch(
        _ operation: () throws -> Void, field: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try operation(), file: file, line: line) { error in
            guard case DecodingError.typeMismatch(_, let context) = error else {
                XCTFail("Expected a type mismatch", file: file, line: line)
                return
            }
            XCTAssertEqual(context.codingPath.map(\.stringValue), [field], file: file, line: line)
        }
    }

    func testDecodedKnownValues() {
        for (raw, level) in known {
            XCTAssertEqual(ThinkingLevel.decoded(raw), level)
            XCTAssertEqual(level.rawValue, raw)
            XCTAssertEqual(level.isEnabled, raw != "off")
            XCTAssertEqual(
                try JSONDecoder().decode(ThinkingLevel.self, from: JSONEncoder().encode(raw)), level)
            XCTAssertEqual(try JSONEncoder().encode(level), try JSONEncoder().encode(raw))
        }
    }
    func testDecodedUnknownValueFallsBackToXHigh() {
        for raw in unknown {
            XCTAssertEqual(ThinkingLevel.decoded(raw), .xhigh)
            XCTAssertTrue(ThinkingLevel.decoded(raw).isEnabled)
            XCTAssertThrowsError(
                try JSONDecoder().decode(ThinkingLevel.self, from: JSONEncoder().encode(raw))
            ) { error in
                guard case DecodingError.dataCorrupted(let context) = error else {
                    return XCTFail("Expected invalid raw-value decoding to fail")
                }
                XCTAssertTrue(context.codingPath.isEmpty)
            }
        }
    }
    func testComparable() {
        XCTAssertEqual(ThinkingLevel.allCases.map(\.rawValue), known.map { $0.0 })
        for (leftIndex, left) in known.enumerated() {
            for (rightIndex, right) in known.enumerated() {
                XCTAssertEqual(left.1 < right.1, leftIndex < rightIndex, "\(left.0) compared with \(right.0)")
            }
        }
    }
    func testModelGroupDecodeWithUltraThinkingLevel() throws {
        for (raw, level) in known {
            let decoded = try JSONDecoder().decode(ModelGroup.self, from: groupData(raw))
            try assertGroup(decoded, level: level)
        }
    }
    func testModelGroupDecodeWithUnknownThinkingLevel() throws {
        for raw in unknown {
            try assertGroup(JSONDecoder().decode(ModelGroup.self, from: groupData(raw)), level: .xhigh)
        }
        for missing in [false, true] {
            try assertGroup(
                JSONDecoder().decode(ModelGroup.self, from: groupData(nil, missing: missing)), level: nil)
        }
        for malformed: Any in [17, true, [Any](), [String: Any]()] {
            assertTypeMismatch(
                { _ = try JSONDecoder().decode(ModelGroup.self, from: groupData(malformed)) },
                field: "defaultThinkingLevel")
        }
    }
    func testSessionInferenceConfigDecodeWithUnknownLevel() throws {
        for raw in specimens {
            let expected = known.first { $0.0 == raw }?.1 ?? .xhigh
            let data = try JSONSerialization.data(withJSONObject: ["thinkingLevel": raw])
            let value = try JSONDecoder().decode(SessionInferenceConfig.self, from: data)
            XCTAssertEqual(value.thinkingLevel, expected)
            XCTAssertEqual(value.thinkingEnabled, expected != .off)
            XCTAssertEqual(
                try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary,
                ["thinkingLevel": expected.rawValue] as NSDictionary)
        }
        for fields: [String: Any] in [[:], ["thinkingLevel": NSNull()]] {
            let value = try JSONDecoder().decode(
                SessionInferenceConfig.self, from: JSONSerialization.data(withJSONObject: fields))
            XCTAssertEqual(value.thinkingLevel, .off)
            XCTAssertFalse(value.thinkingEnabled)
        }
        for malformed: Any in [17, true, [Any](), [String: Any]()] {
            assertTypeMismatch(
                {
                    _ = try JSONDecoder().decode(
                        SessionInferenceConfig.self,
                        from: JSONSerialization.data(withJSONObject: ["thinkingLevel": malformed]))
                }, field: "thinkingLevel")
        }
    }
}
