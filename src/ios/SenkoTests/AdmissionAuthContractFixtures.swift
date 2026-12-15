import CryptoKit
import Foundation
import XCTest

@testable import Senko

enum OwnedAdmissionAuthObservations {
    private struct ActorDictionary: @unchecked Sendable {
        let value: [String: Any]
    }
    static func definition(_ row: [String: Any]) -> AgentToolDefinition {
        let names = row["fields"] as! [String]
        let types = row["types"] as! [String: String]
        let parameters = Dictionary(
            uniqueKeysWithValues: names.map { name in
                (
                    name,
                    AgentToolParam(
                        type: AgentParamType(rawValue: types[name]!)!, description: "Owned probe field")
                )
            })
        return AgentToolDefinition(
            name: row["tool"] as! String, description: "Owned probe schema", parameters: parameters,
            required: row["required"] as! [String])
    }

    static func observe(_ row: [String: Any]) -> [String: Any] {
        switch row["kind"] as! String {
        case "classification":
            let body = row["body"] as! String
            let formatted = OAuthRefreshErrorClassifier.makeErrorMessage(
                status: row["status"] as! Int, body: body)
            let message = row["form"] as! String == "raw" ? body : formatted
            let underlying = NSError(
                domain: "OwnedRefreshProbe", code: 401, userInfo: [NSLocalizedDescriptionKey: message])
            let error: LLMError
            switch row["errorType"] as! String {
            case "transient": error = .transientError(message: message)
            case "invalidAPIKey": error = .invalidAPIKey(detail: message)
            case "network": error = .networkError(underlying: underlying)
            case "decoding": error = .decodingError(underlying: underlying)
            case "rateLimited": error = .rateLimited
            case "cancelled": error = .cancelled
            case "unknown": error = .unknown(underlying: underlying)
            default: error = .providerError(message: message)
            }
            return [
                "formatted": formatted,
                "status": OAuthRefreshErrorClassifier.parseStatus(from: message) as Any? ?? NSNull(),
                "code": OAuthRefreshErrorClassifier.parseErrorCode(fromBody: message) as Any? ?? NSNull(),
                "fatal": OAuthRefreshErrorClassifier.isTokenInvalid(
                    error, fatalErrorCodes: Set(row["codes"] as! [String])),
            ]
        case "token":
            return [
                "contains": OAuthRefreshErrorClassifier.containsWholeToken(
                    row["token"] as! String, in: row["message"] as! String)
            ]
        case "parse":
            let message = row["message"] as! String
            return [
                "status": OAuthRefreshErrorClassifier.parseStatus(from: message) as Any? ?? NSNull(),
                "code": OAuthRefreshErrorClassifier.parseErrorCode(fromBody: message) as Any? ?? NSNull(),
            ]
        case "admission":
            let tool = row["tool"] as! String
            let definitions = row["known"] as! Bool ? [definition(row)] : []
            return [
                "message": AIChatViewModel.preflightValidateToolCall(
                    name: tool, args: row["args"] as! [String: Any], tools: definitions) as Any? ?? NSNull(),
                "emptyAllowed": AIChatViewModel.preflightEmptyStringAllowed(
                    tool: tool, field: row["field"] as! String),
            ]
        case "repair":
            // Probe and XCTest hosts invoke this synchronous adapter on their main thread.
            let ownedInput = ActorDictionary(value: row)
            return MainActor.assumeIsolated {
                let row = ownedInput.value
                let result = AIChatViewModel.repairToolArgs(
                    name: row["tool"] as! String, args: row["args"] as! [String: Any],
                    rawTail: row["raw"] as? String, tools: [definition(row)])
                return ActorDictionary(value: ["args": result.args, "repairs": result.repairs])
            }.value
        default:
            let raw = row["raw"] as! String
            return [
                "sanitized": ToolArgumentsJSON.sanitized(raw),
                "object": ToolArgumentsJSON.object(raw) as Any? ?? NSNull(),
            ]
        }
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
final class FrozenAdmissionAuthContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String: [String]]]
        let counts: [String: Int]

        init() throws {
            guard
                let url = Bundle(for: FrozenAdmissionAuthContracts.self).url(
                    forResource: "AdmissionAuthContracts", withExtension: "json")
            else {
                throw NSError(domain: "AdmissionAuthFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "ff8145652684b060f4b762494303dc8185648f3e710d7915d15d1a92a30e1fea" else {
                throw NSError(domain: "AdmissionAuthFixture", code: 2)
            }
            let value = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            rows = value["cases"] as! [[String: Any]]
            index = Dictionary(uniqueKeysWithValues: rows.map { ($0["name"] as! String, $0) })
            expected = value["expected"] as! [String: [String: Any]]
            methods = value["methods"] as! [String: [String: [String]]]
            counts = value["counts"] as! [String: Int]
        }
    }
    private static let corpus = Result { try Corpus() }

    static func verify(
        suite: String, testClass: String, method: String?, file: StaticString = #filePath, line: UInt = #line
    ) {
        do {
            guard Thread.isMainThread else {
                XCTFail("Owned admission adapter requires the main XCTest thread", file: file, line: line)
                return
            }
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
                guard let assigned = data.methods[testClass]?[method], !assigned.isEmpty else {
                    XCTFail("Missing method assignment: \(method)", file: file, line: line)
                    return
                }
                names = assigned
            } else {
                names = data.rows.filter { $0["suite"] as? String == suite }.map { $0["name"] as! String }
                XCTAssertEqual(names.count, data.counts[suite], file: file, line: line)
                print(
                    "OWNED_ADMISSION_AUTH_REPLAY locale=\(language) suite=\(suite) cases=\(names.count) preferred=\(preferred)"
                )
            }
            for name in names {
                guard let input = data.index[name], input["suite"] as? String == suite,
                    let expected = data.expected[language]?[name]
                else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let observed = OwnedAdmissionAuthObservations.observe(input)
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
