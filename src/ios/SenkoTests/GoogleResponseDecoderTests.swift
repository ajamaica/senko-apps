import Foundation
import XCTest
@testable import Senko

final class GoogleResponseDecoderTests: XCTestCase {
    private let profiles: [GoogleResponseDecoder.Profile] = [.gemini, .geminiCloudCode, .antigravity]

    private func payload(_ parts: [[String: Any]], finish: String = "STOP") -> [String: Any] {
        ["candidates": [["content": ["parts": parts], "finishReason": finish]],
         "usageMetadata": ["promptTokenCount": 7, "candidatesTokenCount": 3]]
    }

    private func labels(_ events: [GeminiStreamEvent]) -> [String] {
        events.map {
            switch $0 {
            case .textDelta(let text): return "text:\(text)"
            case .thinkingDelta(let text): return "thinking:\(text)"
            case .functionCall(let name, let args, let signature):
                let data = try! JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])
                return "call:\(name):\(String(data: data, encoding: .utf8)!):\(signature ?? "nil")"
            case .finishReason(let reason): return "finish:\(reason)"
            case .usage(let usage): return "usage:\(usage.inputTokens):\(usage.outputTokens)"
            case .done: return "done"
            }
        }
    }

    func testDirectGeminiIgnoresConflictingResponseEnvelope() {
        var json = payload([["text": "outer"]])
        json["response"] = payload([["text": "inner"]])
        XCTAssertEqual(GoogleResponseDecoder.decode(json, profile: .gemini).response.text, "outer")
    }

    func testWrappedProfilesPreferInnerContentAndUsage() {
        var json = payload([["text": "outer"]])
        var inner = payload([["text": "inner"]])
        inner["usageMetadata"] = ["promptTokenCount": 99]
        json["response"] = inner
        for profile in [GoogleResponseDecoder.Profile.geminiCloudCode, .antigravity] {
            let decoded = GoogleResponseDecoder.decode(json, profile: profile)
            XCTAssertEqual(decoded.response.text, "inner")
            XCTAssertEqual(decoded.usage?.inputTokens, 99)
            XCTAssertEqual(decoded.usage?.outputTokens, 0)
        }
    }

    func testEnvelopeUnwrapsOnlyOneDictionaryLevel() {
        var inner = payload([["text": "inner"]])
        inner["response"] = payload([["text": "deep"]])
        for profile in [GoogleResponseDecoder.Profile.geminiCloudCode, .antigravity] {
            XCTAssertEqual(GoogleResponseDecoder.decode(["response": inner], profile: profile).text, "inner")
        }
    }

    func testMalformedEnvelopeFallsBackToOuterForEveryProfile() {
        for value: Any in [NSNull(), "invalid", [1, 2]] {
            var json = payload([["text": "outer"]])
            json["response"] = value
            for profile in profiles {
                XCTAssertEqual(GoogleResponseDecoder.decode(json, profile: profile).text, "outer")
            }
        }
    }

    func testEmptyInnerDictionaryDoesNotFallBackToOuter() {
        var json = payload([["text": "outer"]])
        json["response"] = [String: Any]()
        for profile in [GoogleResponseDecoder.Profile.geminiCloudCode, .antigravity] {
            let decoded = GoogleResponseDecoder.decode(json, profile: profile)
            XCTAssertEqual(decoded.text, "")
            XCTAssertNil(decoded.usage)
            XCTAssertTrue(decoded.toolEvents.isEmpty)
        }
    }

    func testInvalidFirstCandidateDoesNotSelectSecond() {
        var json = payload([])
        json["candidates"] = [["finishReason": "STOP"], ["content": ["parts": [["text": "second"]]]]]
        for profile in profiles {
            let decoded = GoogleResponseDecoder.decode(json, profile: profile)
            XCTAssertEqual(decoded.text, "")
            XCTAssertEqual(labels(decoded.toolEvents), ["usage:7:3"])
        }
    }

    func testMixedCandidateArrayRejectsEvenValidFirstCandidate() {
        var json = payload([["text": "first"]])
        json["candidates"] = [(json["candidates"] as! [[String: Any]])[0], "bad"] as [Any]
        for profile in profiles {
            let decoded = GoogleResponseDecoder.decode(json, profile: profile)
            XCTAssertEqual(decoded.text, "")
            XCTAssertEqual(labels(decoded.toolEvents), ["usage:7:3"])
        }
    }

    func testMixedPartsArrayRejectsAllPartsAndFinish() {
        let json: [String: Any] = ["candidates": [["content": ["parts": [["text": "first"], 42] as [Any]], "finishReason": "STOP"]]]
        for profile in profiles {
            let decoded = GoogleResponseDecoder.decode(json, profile: profile)
            XCTAssertEqual(decoded.text, "")
            XCTAssertTrue(decoded.toolEvents.isEmpty)
        }
    }

    func testOrdinaryResponseConcatenatesThoughtTextAndAlwaysEndsTurn() {
        for profile in profiles {
            let decoded = GoogleResponseDecoder.decode(payload([
                ["text": "thinking", "thought": true], ["text": "answer"], ["text": ""], ["text": 9]
            ], finish: "MAX_TOKENS"), profile: profile)
            XCTAssertEqual(decoded.text, "thinkinganswer")
            XCTAssertEqual(decoded.response.text, "thinkinganswer")
            XCTAssertEqual(decoded.response.stopReason, "end_turn")
            XCTAssertEqual(decoded.response.usage?.inputTokens, 7)
        }
    }

    func testGeminiThoughtAndToolEventsKeepPartOrderAndUsageLast() {
        let json = payload([
            ["text": "plan", "thought": true, "functionCall": ["name": "lookup", "args": ["q": "a"]], "thoughtSignature": "sig"],
            ["text": "answer", "functionCall": ["name": "end"]]
        ])
        for profile in [GoogleResponseDecoder.Profile.gemini, .geminiCloudCode] {
            XCTAssertEqual(labels(GoogleResponseDecoder.decode(json, profile: profile).toolEvents),
                ["thinking:plan", "call:lookup:{\"q\":\"a\"}:sig", "text:answer", "call:end:{}:nil", "finish:end_turn", "usage:7:3"])
        }
    }

    func testAntigravityThoughtsAreOrdinaryToolText() {
        let json = payload([["text": "plan", "thought": true, "functionCall": ["name": "lookup"]]])
        XCTAssertEqual(labels(GoogleResponseDecoder.decode(json, profile: .antigravity).toolEvents),
                       ["text:plan", "call:lookup:{}:nil", "finish:end_turn", "usage:7:3"])
    }

    func testToolCallsRequireStringNameButAllowEmptyNameAndDefaultInvalidArgs() {
        let json = payload([
            ["text": "", "functionCall": ["name": "", "args": "bad"], "thoughtSignature": 9],
            ["functionCall": ["args": ["a": 1]]],
            ["functionCall": ["name": 8]],
            ["functionCall": ["name": "noargs"]],
            ["functionCall": ["name": "array", "args": [1]]]
        ])
        for profile in profiles {
            XCTAssertEqual(labels(GoogleResponseDecoder.decode(json, profile: profile).toolEvents),
                ["call::{}:nil", "call:noargs:{}:nil", "call:array:{}:nil", "finish:end_turn", "usage:7:3"])
        }
    }

    func testRawFunctionCallsPreserveUnnamedDictionaryAndStringSignature() {
        let json = payload([["functionCall": ["args": ["a": 1]], "thoughtSignature": "sig"],
                            ["functionCall": ["name": "ok"], "thoughtSignature": 12],
                            ["functionCall": "invalid"]])
        for profile in profiles {
            let calls = GoogleResponseDecoder.decode(json, profile: profile).functionCalls
            XCTAssertEqual(calls.count, 2)
            XCTAssertNil(calls[0].functionCall["name"])
            XCTAssertEqual(calls[0].thoughtSignature, "sig")
            XCTAssertEqual(calls[1].functionCall["name"] as? String, "ok")
            XCTAssertNil(calls[1].thoughtSignature)
        }
    }

    func testFinishRequiresValidPartsButAcceptsEmptyParts() {
        let candidates: [[String: Any]] = [[:], ["content": [:]], ["content": "bad"], ["content": ["parts": "bad"]]]
        for profile in profiles {
            for var candidate in candidates {
                candidate["finishReason"] = "STOP"
                XCTAssertTrue(GoogleResponseDecoder.decode(["candidates": [candidate]], profile: profile).toolEvents.isEmpty)
            }
            XCTAssertEqual(labels(GoogleResponseDecoder.decode(payload([]), profile: profile).toolEvents),
                           ["finish:end_turn", "usage:7:3"])
            XCTAssertEqual(labels(GoogleResponseDecoder.decode(payload([], finish: "MAX_TOKENS"), profile: profile).toolEvents),
                           ["finish:max_tokens", "usage:7:3"])
        }
    }

    func testUnknownFinishIsIgnored() {
        for profile in profiles {
            XCTAssertEqual(labels(GoogleResponseDecoder.decode(payload([], finish: "SAFETY"), profile: profile).toolEvents), ["usage:7:3"])
        }
    }

    func testUsageOnlyAndMalformedContentStillEmitUsageLast() {
        for profile in profiles {
            for candidates: Any in [[], [[:]], "invalid"] {
                let decoded = GoogleResponseDecoder.decode(["candidates": candidates, "usageMetadata": [:]], profile: profile)
                XCTAssertEqual(labels(decoded.toolEvents), ["usage:0:0"])
                XCTAssertNotNil(decoded.response.usage)
            }
            XCTAssertEqual(labels(GoogleResponseDecoder.decode(["usageMetadata": ["promptTokenCount": 2]], profile: profile).toolEvents), ["usage:2:0"])
        }
    }

    func testUsageCastsMatchFoundationIntAndCachesStayNil() throws {
        let json = try JSONSerialization.jsonObject(with: Data("""
        {"usageMetadata":{"promptTokenCount":4.0,"candidatesTokenCount":2.5,"cachedContentTokenCount":100}}
        """.utf8)) as! [String: Any]
        let raw = json["usageMetadata"] as! [String: Any]
        for profile in profiles {
            let usage = GoogleResponseDecoder.decode(json, profile: profile).usage
            XCTAssertEqual(usage?.inputTokens, raw["promptTokenCount"] as? Int ?? 0)
            XCTAssertEqual(usage?.outputTokens, raw["candidatesTokenCount"] as? Int ?? 0)
            XCTAssertNil(usage?.cacheCreationInputTokens)
            XCTAssertNil(usage?.cacheReadInputTokens)
            let malformed = GoogleResponseDecoder.decode(["usageMetadata": ["promptTokenCount": "7", "candidatesTokenCount": NSNull()]], profile: profile)
            XCTAssertEqual(malformed.usage?.inputTokens, 0)
            XCTAssertEqual(malformed.usage?.outputTokens, 0)
            XCTAssertNil(GoogleResponseDecoder.decode(["usageMetadata": []], profile: profile).usage)
        }
    }

    func testGeminiMediaUsesCaseSensitiveMIMEAndUnknownImageFallback() {
        let mimes = ["image/png", "audio/wav", "video/mp4", "application/octet-stream", "Audio/wav"]
        let json = payload(mimes.map { ["inlineData": ["mimeType": $0, "data": "aGk="]] })
        for profile in [GoogleResponseDecoder.Profile.gemini, .geminiCloudCode] {
            let media = GoogleResponseDecoder.decode(json, profile: profile).response.mediaAttachments
            XCTAssertEqual(media.map(\.type), [.image, .audio, .video, .image, .image])
            XCTAssertEqual(media.map(\.mimeType), mimes)
            XCTAssertTrue(media.allSatisfy { $0.data == Data("hi".utf8) })
        }
    }

    func testMalformedInlineDataIsIgnoredAndEmptyBase64IsAccepted() {
        let json = payload([
            ["inlineData": ["mimeType": "image/png", "data": "!!!"]],
            ["inlineData": ["mimeType": "image/png", "data": "aGk=\n"]],
            ["inlineData": ["data": "aGk="]],
            ["inlineData": ["mimeType": 5, "data": "aGk="]],
            ["inlineData": ["mimeType": "image/png", "data": 2]],
            ["inlineData": ["mimeType": "image/png", "data": ""]]
        ])
        for profile in [GoogleResponseDecoder.Profile.gemini, .geminiCloudCode] {
            let media = GoogleResponseDecoder.decode(json, profile: profile).response.mediaAttachments
            XCTAssertEqual(media.count, 1)
            XCTAssertEqual(media.first?.data, Data())
        }
    }

    func testAntigravityOmitsMedia() {
        let decoded = GoogleResponseDecoder.decode(payload([["inlineData": ["mimeType": "image/png", "data": "aGk="]]]), profile: .antigravity)
        XCTAssertTrue(decoded.response.mediaAttachments.isEmpty)
        XCTAssertEqual(labels(decoded.toolEvents), ["finish:end_turn", "usage:7:3"])
    }
}
