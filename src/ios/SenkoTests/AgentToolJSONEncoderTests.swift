import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class AgentToolJSONEncoderTests: XCTestCase {
    private let formats: [AgentToolJSONEncoder.Format] = [.chatCompletions, .responses, .gemini]
    private func tool(name: String = "run", description: String = "Run a tool",
                      parameters: [String: AgentToolParam] = [:], required: [String] = [],
                      ordering: [String]? = nil) -> AgentToolDefinition {
        .init(name: name, description: description, parameters: parameters, required: required, propertyOrdering: ordering)
    }
    private func definition(_ tool: AgentToolDefinition, _ format: AgentToolJSONEncoder.Format) -> [String: Any] {
        let item = AgentToolJSONEncoder.encode([tool], format: format)[0]
        return format == .chatCompletions ? item["function"] as! [String: Any] : item
    }
    private func schema(_ tool: AgentToolDefinition, _ format: AgentToolJSONEncoder.Format) -> [String: Any] {
        definition(tool, format)["parameters"] as! [String: Any]
    }
    private func properties(_ tool: AgentToolDefinition, _ format: AgentToolJSONEncoder.Format) -> [String: [String: Any]] {
        schema(tool, format)["properties"] as! [String: [String: Any]]
    }
    private func equal(_ actual: [[String: Any]], _ expected: [[String: Any]],
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(NSArray(array: actual), NSArray(array: expected), file: file, line: line)
    }

    func testEmptyToolList() {
        for format in formats { equal(AgentToolJSONEncoder.encode([], format: format), []) }
    }

    func testChatEnvelopeIncludesRequiredEmptySchemaFields() {
        equal(AgentToolJSONEncoder.encode([tool()], format: .chatCompletions), [
            ["type": "function", "function": ["name": "run", "description": "Run a tool",
                "parameters": ["type": "object", "properties": [:], "required": []]]],
        ])
    }

    func testResponsesEnvelopeIsFlat() {
        equal(AgentToolJSONEncoder.encode([tool()], format: .responses), [
            ["type": "function", "name": "run", "description": "Run a tool",
             "parameters": ["type": "object", "properties": [:], "required": []]],
        ])
    }

    func testGeminiEnvelopeHasNoFunctionTypeAndUsesUppercaseObject() {
        equal(AgentToolJSONEncoder.encode([tool()], format: .gemini), [
            ["name": "run", "description": "Run a tool",
             "parameters": ["type": "OBJECT", "properties": [:], "required": []]],
        ])
    }

    func testEveryCanonicalParameterTypeAndDescription() {
        let input = tool(parameters: [
            "s": .init(type: .string, description: "string"),
            "i": .init(type: .integer, description: "integer"),
            "b": .init(type: .boolean, description: "boolean"),
        ])
        for format in formats {
            let props = properties(input, format)
            for (name, value) in [("s", "string"), ("i", "integer"), ("b", "boolean")] {
                XCTAssertEqual(props[name]?["type"] as? String, format == .gemini ? value.uppercased() : value)
                XCTAssertEqual(props[name]?["description"] as? String, value)
                XCTAssertNil(props[name]?["enum"])
            }
        }
    }

    func testOpenAIEnumNilAndEmptyRemainDistinct() {
        let input = tool(parameters: [
            "nil": .init(type: .string, description: "", enumValues: nil),
            "empty": .init(type: .string, description: "", enumValues: []),
        ])
        for format in [AgentToolJSONEncoder.Format.chatCompletions, .responses] {
            let props = properties(input, format)
            XCTAssertNil(props["nil"]?["enum"])
            XCTAssertEqual(props["empty"]?["enum"] as? [String], [])
            XCTAssertEqual(props["empty"]?["description"] as? String, "")
        }
    }

    func testOpenAIEnumKeepsValuesOrderDuplicatesAndEmptyStrings() {
        let values = ["two", "", "one", "two", "é"]
        let input = tool(parameters: ["p": .init(type: .integer, description: "description", enumValues: values)])
        for format in [AgentToolJSONEncoder.Format.chatCompletions, .responses] {
            let prop = properties(input, format)["p"]!
            XCTAssertEqual(prop["enum"] as? [String], values)
            XCTAssertEqual(prop["description"] as? String, "description")
        }
    }

    func testGeminiEnumAppendsExactDescriptionWithoutEnumField() {
        let input = tool(parameters: ["p": .init(type: .boolean, description: "description",
                                               enumValues: ["a, b", "", "(c)", "你好", "a, b"])])
        let prop = properties(input, .gemini)["p"]!
        XCTAssertEqual(prop["description"] as? String, "description (values: a, b, , (c), 你好, a, b)")
        XCTAssertNil(prop["enum"])
    }

    func testGeminiEmptyEnumStillAddsSuffixButNilDoesNot() {
        let input = tool(parameters: [
            "nil": .init(type: .string, description: "", enumValues: nil),
            "empty": .init(type: .string, description: "", enumValues: []),
        ])
        let props = properties(input, .gemini)
        XCTAssertEqual(props["nil"]?["description"] as? String, "")
        XCTAssertEqual(props["empty"]?["description"] as? String, " (values: )")
    }

    func testPropertyOrderingIsGeminiOnlyAndPreservesEmptyAndOpaqueEntries() {
        for ordering in [nil, [], ["missing", "p", "p", ""]] as [[String]?] {
            let input = tool(parameters: ["p": .init(type: .string, description: "")], ordering: ordering)
            XCTAssertEqual(schema(input, .gemini)["propertyOrdering"] as? [String], ordering)
            XCTAssertNil(schema(input, .chatCompletions)["propertyOrdering"])
            XCTAssertNil(schema(input, .responses)["propertyOrdering"])
        }
    }

    func testRequiredNamesAreNeverFilteredSortedOrDeduplicated() {
        let required = ["missing", "b", "a", "b", ""]
        let input = tool(parameters: ["a": .init(type: .string, description: "")], required: required)
        for format in formats { XCTAssertEqual(schema(input, format)["required"] as? [String], required) }
    }

    func testToolOrderAndDuplicateNamesArePreserved() {
        let tools = [tool(name: "same", description: "first"), tool(name: "other", description: "second"),
                     tool(name: "same", description: "third")]
        for format in formats {
            let encoded = AgentToolJSONEncoder.encode(tools, format: format)
            let definitions = encoded.map { format == .chatCompletions ? $0["function"] as! [String: Any] : $0 }
            XCTAssertEqual(definitions.compactMap { $0["name"] as? String }, ["same", "other", "same"])
            XCTAssertEqual(definitions.compactMap { $0["description"] as? String }, ["first", "second", "third"])
        }
    }

    func testEmptyNamesAndDescriptionsAreRetained() {
        let input = tool(name: "", description: "", parameters: ["": .init(type: .string, description: "")], required: [""])
        for format in formats {
            XCTAssertEqual(definition(input, format)["name"] as? String, "")
            XCTAssertEqual(definition(input, format)["description"] as? String, "")
            XCTAssertEqual(properties(input, format)[""]?["description"] as? String, "")
        }
    }

    func testUnicodeIdentityAndDescriptionBytesArePreserved() {
        let name = "e\u{301}", description = "é\u{0}\n\"description\""
        let input = tool(name: name, description: description, parameters: [name: .init(type: .string, description: description)])
        for format in formats {
            XCTAssertEqual(Array((definition(input, format)["name"] as! String).utf8), Array(name.utf8))
            XCTAssertEqual(Array((definition(input, format)["description"] as! String).utf8), Array(description.utf8))
            XCTAssertEqual(Array(properties(input, format).keys.first!.utf8), Array(name.utf8))
        }
    }

    func testSwitchingDialectsDoesNotLeakFieldsOrMutateInput() {
        let input = tool(parameters: ["p": .init(type: .string, description: "base", enumValues: ["a"])], ordering: ["p"])
        for _ in 0..<20 {
            XCTAssertEqual(properties(input, .gemini)["p"]?["description"] as? String, "base (values: a)")
            XCTAssertEqual(properties(input, .responses)["p"]?["description"] as? String, "base")
            XCTAssertEqual(properties(input, .chatCompletions)["p"]?["enum"] as? [String], ["a"])
        }
        XCTAssertEqual(input.parameters["p"]?.description, "base")
        XCTAssertEqual(input.parameters["p"]?.enumValues, ["a"])
    }

    func testLargeParameterSetKeepsEveryPropertyAndRequiredOrder() {
        let names = (0..<1000).map { "p-\($0)" }
        let params = Dictionary(uniqueKeysWithValues: names.map { ($0, AgentToolParam(type: .integer, description: $0)) })
        let input = tool(parameters: params, required: Array(names.reversed()), ordering: names)
        for format in formats {
            let encoded = schema(input, format)
            let props = encoded["properties"] as! [String: [String: Any]]
            XCTAssertEqual(props.count, names.count)
            XCTAssertEqual(encoded["required"] as? [String], Array(names.reversed()))
            for name in names { XCTAssertEqual(props[name]?["description"] as? String, name) }
        }
    }
}
