import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class OpenAIResultDecoderTests: XCTestCase {
    private func chat(_ message: [String: Any], usage: [String: Any]? = nil) -> LLMResponse {
        var root: [String: Any] = ["choices": [["message": message]]]
        if let usage { root["usage"] = usage }
        return OpenAIResultDecoder.chat(root)
    }
    private func image(_ url: String, type: String = "image_url") -> [String: Any] {
        ["type": type, "image_url": ["url": url]]
    }
    private func assertUsage(_ actual: LLMUsage?, input: Int, output: Int = 0, cached: Int? = nil,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(actual, file: file, line: line)
        XCTAssertEqual(actual?.inputTokens, input, file: file, line: line)
        XCTAssertEqual(actual?.outputTokens, output, file: file, line: line)
        XCTAssertEqual(actual?.cacheReadInputTokens, cached, file: file, line: line)
        XCTAssertNil(actual?.cacheCreationInputTokens, file: file, line: line)
    }
    private func fields(total: Int, cached: Int?, responses: Bool) -> [String: Any] {
        var result: [String: Any] = [responses ? "input_tokens" : "prompt_tokens": total]
        if let cached { result[responses ? "input_tokens_details" : "prompt_tokens_details"] = ["cached_tokens": cached] }
        return result
    }

    func testEmptyResultsHaveNoUsageStopOrAttachments() {
        for value in [OpenAIResultDecoder.chat([:]), OpenAIResultDecoder.responses([:])] {
            XCTAssertEqual(value.text, "")
            XCTAssertNil(value.usage)
            XCTAssertNil(value.stopReason)
            XCTAssertTrue(value.mediaAttachments.isEmpty)
        }
    }

    func testChatUsesOnlyFirstChoiceAndItsStopReason() {
        let result = OpenAIResultDecoder.chat(["choices": [
            ["message": ["content": "first"], "finish_reason": ""],
            ["message": ["content": "second"], "finish_reason": "stop"],
        ]])
        XCTAssertEqual(result.text, "first")
        XCTAssertEqual(result.stopReason, "")
    }

    func testChatMixedChoiceArrayDiscardsAllChoicesButStillReadsRootUsage() {
        let result = OpenAIResultDecoder.chat(["choices": [["message": ["content": "discard"]], NSNull()],
                                              "usage": ["prompt_tokens": 7]])
        XCTAssertEqual(result.text, "")
        XCTAssertNil(result.stopReason)
        assertUsage(result.usage, input: 7)
    }

    func testChatStringContentCanStillHaveSeparateImages() {
        let result = chat(["content": "text", "images": [image("data:image/png;base64,AQ==")]])
        XCTAssertEqual(result.text, "text")
        XCTAssertEqual(result.mediaAttachments.count, 1)
        XCTAssertEqual(result.mediaAttachments.first?.data, Data([1]))
    }

    func testChatTextBlocksConcatenateOnlyMatchingStringFields() {
        let blocks: [[String: Any]] = [
            ["type": "text", "text": "a"], ["type": "text", "text": ""],
            ["type": "other", "text": "discard"], ["text": "discard"],
            ["type": "text", "text": 3], ["type": "text", "text": "b\n"],
        ]
        XCTAssertEqual(chat(["content": blocks]).text, "ab\n")
    }

    func testChatContentImagesPrecedeSeparateImagesWithoutDeduplication() {
        let result = chat(["content": [image("data:image/png;base64,AQ=="), image("data:audio/wav;base64,Ag==")],
                           "images": [image("data:image/png;base64,AQ==", type: "ignored")]])
        XCTAssertEqual(result.mediaAttachments.map(\.data), [Data([1]), Data([2]), Data([1])])
        XCTAssertEqual(result.mediaAttachments.map(\.mimeType), ["image/png", "audio/wav", "image/png"])
        XCTAssertTrue(result.mediaAttachments.allSatisfy { $0.type == .image })
    }

    func testChatMixedContentArrayDropsEntireArrayButKeepsSeparateImages() {
        let result = chat(["content": [["type": "text", "text": "discard"], image("data:image/png;base64,AQ=="), 4],
                           "images": [image("data:image/png;base64,Ag==")]])
        XCTAssertEqual(result.text, "")
        XCTAssertEqual(result.mediaAttachments.map(\.data), [Data([2])])
    }

    func testMalformedImageArrayDoesNotSalvageValidEntries() {
        let result = chat(["images": [image("data:image/png;base64,AQ=="), "wrong"]])
        XCTAssertTrue(result.mediaAttachments.isEmpty)
    }

    func testInvalidAndRemoteImageUrlsAreIgnored() {
        let urls = ["https://example.invalid/image.png", "DATA:image/png;base64,AQ==", "data:image/png,AQ==",
                    "data:image/png;base64", "data:image/png;base64,?", "data:image/png;base64,AQ==\n",
                    "data:image/png;base64,AQ==;"]
        XCTAssertTrue(chat(["images": urls.map { image($0) }]).mediaAttachments.isEmpty)
    }

    func testLegacyDataUrlMarkersAndEmptyPayloadAreStillAccepted() {
        let result = chat(["images": [image("data:;anything,"), image("data:image/png;not-base64,AQ=="),
                                       image("data:image/png;charset=utf8;base64,Ag==")]])
        XCTAssertEqual(result.mediaAttachments.map(\.mimeType), ["", "image/png", "image/png"])
        XCTAssertEqual(result.mediaAttachments.map(\.data), [Data(), Data([1]), Data([2])])
    }

    func testImageFieldRequiresNestedDictionaryAndStringUrl() {
        let result = chat(["images": [["image_url": "data:image/png;base64,AQ=="],
                                     ["image_url": ["url": 1]], ["url": "data:image/png;base64,AQ=="]]])
        XCTAssertTrue(result.mediaAttachments.isEmpty)
    }

    func testResponsesCollectsEveryTextFieldRegardlessOfBlockType() {
        let result = OpenAIResultDecoder.responses(["status": "completed", "output": [
            ["content": [["type": "anything", "text": "one"], ["text": ""]]],
            ["content": [["text": "two"], ["text": 3], ["type": "image_url", "text": "three"]]],
        ]])
        XCTAssertEqual(result.text, "onetwothree")
        XCTAssertEqual(result.stopReason, "completed")
        XCTAssertTrue(result.mediaAttachments.isEmpty)
    }

    func testResponsesMixedContentSkipsThatItemWithoutDroppingOtherItems() {
        let result = OpenAIResultDecoder.responses(["output": [
            ["content": [["text": "discard"], false]],
            ["content": [["text": "keep"]]],
        ]])
        XCTAssertEqual(result.text, "keep")
    }

    func testResponsesMixedOutputArrayDropsAllItems() {
        XCTAssertEqual(OpenAIResultDecoder.responses(["output": [["content": [["text": "discard"]]], 1]]).text, "")
    }

    func testResponsesDoesNotExtractMediaOrChatStopFields() {
        let result = OpenAIResultDecoder.responses(["finish_reason": "ignored",
            "output": [["content": [image("data:image/png;base64,AQ==")]]],
            "images": [image("data:image/png;base64,Ag==")]])
        XCTAssertNil(result.stopReason)
        XCTAssertTrue(result.mediaAttachments.isEmpty)
    }

    func testMissingMalformedAndEmptyUsageRemainDistinct() {
        for invalid in [NSNull(), "wrong", 1, [Any]()] as [Any] {
            XCTAssertNil(OpenAIResultDecoder.chat(["usage": invalid]).usage)
            XCTAssertNil(OpenAIResultDecoder.responses(["usage": invalid]).usage)
        }
        assertUsage(OpenAIResultDecoder.chat(["usage": [:]]).usage, input: 0)
        assertUsage(OpenAIResultDecoder.responses(["usage": [:]]).usage, input: 0)
    }

    func testChatCachePrecedenceIncludesZero() {
        let usage: [String: Any] = ["prompt_tokens": 20, "completion_tokens": 3, "prompt_cache_hit_tokens": 7,
                                   "prompt_tokens_details": ["cached_tokens": 0]]
        assertUsage(OpenAIResultDecoder.usage(usage, format: .chat), input: 20, output: 3, cached: 0)
    }

    func testChatInvalidNestedCacheFallsBackToAlternateField() {
        let usage: [String: Any] = ["prompt_tokens": 20, "prompt_cache_hit_tokens": 7,
                                   "prompt_tokens_details": ["cached_tokens": "invalid"]]
        assertUsage(OpenAIResultDecoder.usage(usage, format: .chat), input: 13, cached: 7)
    }

    func testResponsesIgnoresChatAliasesAndBothIgnoreCacheCreation() {
        let usage: [String: Any] = ["input_tokens": 20, "output_tokens": -3, "prompt_cache_hit_tokens": 7,
            "input_tokens_details": ["cached_tokens": 4, "cache_creation_input_tokens": 9],
            "prompt_tokens_details": ["cache_creation_input_tokens": 8], "cache_creation_input_tokens": 10]
        assertUsage(OpenAIResultDecoder.usage(usage, format: .responses), input: 16, output: -3, cached: 4)
        assertUsage(OpenAIResultDecoder.usage(usage, format: .chat), input: 0, cached: 7)
    }

    func testNegativeSubtractionFallsBackButOtherNegativeValuesRemainCompatible() {
        for responses in [false, true] {
            let format: OpenAIResultDecoder.Format = responses ? .responses : .chat
            for (total, cached, expected) in [(5, 6, 5), (-1, -2, 1), (-4, 1, -4), (5, -3, 8)] {
                assertUsage(OpenAIResultDecoder.usage(fields(total: total, cached: cached, responses: responses), format: format),
                            input: expected, cached: cached)
            }
        }
    }

    func testOverflowFallbackThroughActualJsonDictionaries() throws {
        for responses in [false, true] {
            let format: OpenAIResultDecoder.Format = responses ? .responses : .chat
            for (total, cached) in [(Int.min, 1), (Int.max, -1), (0, Int.min)] {
                let raw = fields(total: total, cached: cached, responses: responses)
                let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: raw)) as? [String: Any])
                assertUsage(OpenAIResultDecoder.usage(decoded, format: format), input: total, cached: cached)
            }
        }
    }

    func testNonoverflowIntegerBoundsAndAbsentCache() {
        for responses in [false, true] {
            let format: OpenAIResultDecoder.Format = responses ? .responses : .chat
            assertUsage(OpenAIResultDecoder.usage(fields(total: Int.max, cached: Int.max, responses: responses), format: format), input: 0, cached: Int.max)
            assertUsage(OpenAIResultDecoder.usage(fields(total: Int.min, cached: nil, responses: responses), format: format), input: Int.min)
            assertUsage(OpenAIResultDecoder.usage(fields(total: 0, cached: 0, responses: responses), format: format), input: 0, cached: 0)
        }
    }

    func testTextEventRequiresExactTypeAndPreservesEmptyString() {
        XCTAssertEqual(OpenAIResultDecoder.responseTextDelta(["type": "response.output_text.delta", "delta": ""]), "")
        XCTAssertEqual(OpenAIResultDecoder.responseTextDelta(["type": "response.output_text.delta", "delta": "text"]), "text")
        for event in [[:], ["type": "response.output_text.delta", "delta": 1],
                                     ["type": "Response.output_text.delta", "delta": "wrong"],
                                     ["type": "response.completed", "delta": "wrong"]] as [[String: Any]] {
            XCTAssertNil(OpenAIResultDecoder.responseTextDelta(event))
        }
    }

    func testUsageEventRequiresCompletionAndNestedUsageObject() {
        for event in [[:], ["type": "response.completed"], ["type": "response.completed", "response": ["usage": NSNull()]],
                                     ["type": "response.incomplete", "response": ["usage": [:]]]] as [[String: Any]] {
            XCTAssertNil(OpenAIResultDecoder.responseUsage(event))
        }
        assertUsage(OpenAIResultDecoder.responseUsage(["type": "response.completed", "response": ["usage": [:]]]), input: 0)
        assertUsage(OpenAIResultDecoder.responseUsage(["type": "response.completed",
            "response": ["usage": ["input_tokens": 8, "output_tokens": 2, "input_tokens_details": ["cached_tokens": 3]]]]),
                    input: 5, output: 2, cached: 3)
    }
}
