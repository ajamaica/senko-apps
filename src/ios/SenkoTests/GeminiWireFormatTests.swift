import XCTest

@testable import Senko

final class GeminiWireFormatTests: XCTestCase {
    func testFrozenNativeWireContracts() throws {
        try ProtocolContractFixtures.assertFrozen(kinds: ["wire"], expectedCount: 47)
    }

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

    private func assertBytes(
        _ actual: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(Array(actual.utf8), Array(expected.utf8), file: file, line: line)
    }

    private func assertObject(
        _ actual: [String: Any], key: String, expected: String, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(Set(actual.keys), Set([key]), file: file, line: line)
        guard let value = actual[key] as? String else {
            XCTFail("Expected a string field", file: file, line: line)
            return
        }
        assertBytes(value, expected, file: file, line: line)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(actual), file: file, line: line)
    }

    func testNonEmptyText_emptyString_becomesSpace() {
        assertBytes(GeminiWireFormat.nonEmptyText(""), " ")
    }
    func testNonEmptyText_nil_becomesSpace() {
        assertBytes(GeminiWireFormat.nonEmptyText(nil), " ")
    }
    func testNonEmptyText_nonEmpty_preserved() {
        for value in specimens where !value.isEmpty {
            assertBytes(GeminiWireFormat.nonEmptyText(value), value)
        }
    }
    func testNonEmptyText_whitespaceOnly_preserved() {
        for value in [" ", "\t", "\n", "\r\n", "\u{00a0}"] {
            assertBytes(GeminiWireFormat.nonEmptyText(value), value)
        }
    }
    func testTextPart_emptyText_neverEmpty() {
        assertObject(GeminiWireFormat.textPart(""), key: "text", expected: " ")
    }
    func testTextPart_nilText_neverEmpty() {
        assertObject(GeminiWireFormat.textPart(nil), key: "text", expected: " ")
    }
    func testTextPart_realText_passesThrough() {
        for value in specimens where !value.isEmpty {
            assertObject(GeminiWireFormat.textPart(value), key: "text", expected: value)
        }
    }
    func testFunctionResponseResult_emptyContent_neverEmpty() {
        assertObject(GeminiWireFormat.functionResponseResult(""), key: "result", expected: " ")
    }
    func testFunctionResponseResult_nilContent_neverEmpty() {
        assertObject(GeminiWireFormat.functionResponseResult(nil), key: "result", expected: " ")
    }
    func testFunctionResponseResult_realContent_passesThrough() {
        for value in specimens where !value.isEmpty {
            assertObject(GeminiWireFormat.functionResponseResult(value), key: "result", expected: value)
        }
    }
    func testInvariant_noEmptyStringEverProduced() {
        for value in [String?.none] + specimens.map(Optional.some) {
            let expected = value.flatMap { $0.isEmpty ? nil : $0 } ?? " "
            let text = GeminiWireFormat.nonEmptyText(value)
            XCTAssertFalse(text.isEmpty)
            assertBytes(text, expected)
            assertObject(GeminiWireFormat.textPart(value), key: "text", expected: expected)
            assertObject(GeminiWireFormat.functionResponseResult(value), key: "result", expected: expected)
        }
    }
}
