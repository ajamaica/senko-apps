import CryptoKit
import Foundation
import XCTest

@testable import Senko

enum OwnedContextPolicyObservations {
    static func observe(_ row: [String: Any]) -> [String: Any] {
        switch row["kind"] as! String {
        case "policy":
            let window = row["window"] as! Int
            let policy = ContextPolicy(contextWindow: window)
            let checks: [[String: Any]] = (row["estimates"] as! [Int]).map { estimate in
                let decision: String
                switch policy.check(estimatedTokens: estimate) {
                case .ok: decision = "ok"
                case .needsCompact: decision = "needsCompact"
                }
                return [
                    "estimate": estimate, "decision": decision,
                    "offload": policy.shouldOffload(estimatedTokens: estimate),
                ]
            }
            return [
                "offloadThreshold": policy.offloadThreshold, "offloadTarget": policy.offloadTarget,
                "compactThreshold": policy.compactThreshold,
                "reserve": ContextPolicy.reserve(contextWindow: window),
                "outputRoom": ContextPolicy.outputRoom(contextWindow: window),
                "leadBudget": ContextPolicy.leadTokenBudget(contextWindow: window),
                "toolCharacters": ContextPolicy.toolResultCharacters(contextWindow: window), "checks": checks,
            ]
        case "output":
            let window = row["window"] as! Int
            var calls = 0
            let limit = OutputTokenBudget.maxTokens(
                modelCap: row["cap"] as? Int, providerDefault: row["default"] as! Int, window: window
            ) {
                calls += 1
                return row["input"] as! Int
            }
            return [
                "limit": limit, "inputCalls": calls,
                "promptCeiling": OutputTokenBudget.promptCeiling(window: window, output: limit),
                "globalCeiling": OutputTokenBudget.ceiling,
            ]
        case "summary":
            return [
                "limit": CompactionPrompt.maxOutputTokens(
                    window: row["window"] as! Int, transcriptCharacters: row["characters"] as! Int,
                    modelCap: row["cap"] as? Int, depth: row["depth"] as! Int),
                "timeLimit": CompactionMath.timeLimit(transcriptCharacters: row["characters"] as! Int),
            ]
        case "estimate":
            let text = row["text"] as! String
            let tools = (0..<(row["toolCount"] as! Int)).map { index in
                AgentToolDefinition(
                    name: "owned_\(index)", description: "Owned tool schema \(index)",
                    parameters: ["value": AgentToolParam(type: .string, description: "Owned field")],
                    required: ["value"])
            }
            let imageSize = row["imageBytes"] as! Int
            let history = (0..<(row["messageCount"] as! Int)).map { index in
                var parts: [AgentContentPart] = [.text(text)]
                if index == 1 {
                    parts.append(.toolUse(id: "owned-call", name: "owned_0", input: ["value": text]))
                }
                if index == 2 {
                    parts.append(
                        .toolResult(id: "owned-call", name: "owned_0", content: text, isError: false))
                    if imageSize > 0 {
                        parts.append(
                            .imageData(data: Data(repeating: 1, count: imageSize), mimeType: "image/png"))
                    }
                }
                return AgentMessage(
                    role: index % 2 == 0 ? .user : .assistant, parts: parts, dbMessageId: "owned-\(index)")
            }
            var imageCalls: [Int] = []
            let estimate = ContextTokenEstimate.of(history) { data in
                imageCalls.append(data.count)
                return data.count * 17
            }
            let overhead = ContextTokenEstimate.requestOverhead(
                systemPrompt: row["prompt"] as! String, tools: tools)
            let readings: [[String: Any]] = [
                nil, ContextTokenEstimate.Reading(reported: 0, estimated: 0),
                ContextTokenEstimate.Reading(reported: 100, estimated: 50),
                ContextTokenEstimate.Reading(reported: 50, estimated: 100),
            ].map { reading in
                [
                    "measured": ContextTokenEstimate.measured(
                        estimate: estimate.tokens + overhead, reading: reading)
                ]
            }
            return [
                "tokens": estimate.tokens, "characters": estimate.characters,
                "imageTokens": estimate.imageTokens, "perMessage": estimate.perMessage,
                "biggest": estimate.biggest, "overhead": overhead,
                "totalWithOverhead": estimate.tokens + overhead, "imageCalls": imageCalls,
                "readings": readings,
            ]
        default:
            let message = row["message"] as! String
            let underlying = NSError(
                domain: NSURLErrorDomain, code: row["code"] as? Int ?? -1001,
                userInfo: [NSLocalizedDescriptionKey: message])
            let error: Error
            switch row["errorType"] as! String {
            case "transient": error = LLMError.transientError(message: message)
            case "invalidAPIKey": error = LLMError.invalidAPIKey(detail: message)
            case "network": error = LLMError.networkError(underlying: underlying)
            case "decoding": error = LLMError.decodingError(underlying: underlying)
            case "rateLimited": error = LLMError.rateLimited
            case "cancelled": error = LLMError.cancelled
            case "unknown": error = LLMError.unknown(underlying: underlying)
            case "contextTooLarge": error = LLMError.contextTooLarge(message)
            case "NSError": error = underlying
            default: error = LLMError.providerError(message: message)
            }
            var result: [String: Any] = [
                "segmentRetry": CompactionMath.isSegmentRetryable(error),
                "nextModel": CompactionMath.summaryMovesToNextModel(after: error),
            ]
            if let llm = error as? LLMError {
                result["retryable"] = llm.isRetryable
                result["contextTooLarge"] = llm.isContextTooLarge
                result["fallbackable"] = llm.isFallbackable
                result["fallbackReason"] = llm.fallbackReason
            }
            return result
        }
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
final class FrozenContextPolicyContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String]]

        init() throws {
            guard
                let url = Bundle(for: FrozenContextPolicyContracts.self).url(
                    forResource: "ContextPolicyContracts", withExtension: "json")
            else {
                throw NSError(domain: "ContextPolicyFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "cb03e713402dd8348612cc0f7d0f6ba414cbdb001c30997c1981f17f0cc18496" else {
                throw NSError(domain: "ContextPolicyFixture", code: 2)
            }
            let value = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            rows = value["cases"] as! [[String: Any]]
            index = Dictionary(uniqueKeysWithValues: rows.map { ($0["name"] as! String, $0) })
            expected = value["expected"] as! [String: [String: Any]]
            methods = value["methods"] as! [String: [String]]
        }
    }
    private static let corpus = Result { try Corpus() }

    static func verify(_ method: String?, file: StaticString = #filePath, line: UInt = #line) {
        do {
            let data = try corpus.get()
            let preferred = Locale.preferredLanguages.first ?? ""
            let language: String
            if preferred == "en" || preferred.hasPrefix("en-") {
                language = "en"
            } else if preferred == "zh-Hans" || preferred.hasPrefix("zh-Hans-") {
                language = "zh"
            } else {
                XCTFail("Unsupported fixture locale: \(preferred)", file: file, line: line)
                return
            }
            let names: [String]
            if let method {
                guard let assigned = data.methods[method], !assigned.isEmpty else {
                    XCTFail("Missing method assignment: \(method)", file: file, line: line)
                    return
                }
                names = assigned
            } else {
                names = data.rows.map { $0["name"] as! String }
                XCTAssertEqual(names.count, 2384, file: file, line: line)
                print(
                    "OWNED_CONTEXT_POLICY_REPLAY locale=\(language) cases=\(names.count) preferred=\(preferred)"
                )
            }
            for name in names {
                guard let input = data.index[name], let expected = data.expected[language]?[name] else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let observed = OwnedContextPolicyObservations.observe(input)
                let actualBytes = try JSONSerialization.data(withJSONObject: observed, options: [.sortedKeys])
                let expectedBytes = try JSONSerialization.data(
                    withJSONObject: expected, options: [.sortedKeys])
                XCTAssertEqual(
                    actualBytes, expectedBytes, "Frozen loop observation: \(name), locale \(language)",
                    file: file, line: line)
            }
        } catch {
            XCTFail("Loop fixture replay failed: \(error)", file: file, line: line)
        }
    }

}
