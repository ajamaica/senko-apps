import CryptoKit
import Foundation
import XCTest

@testable import Senko

enum OwnedLoopObservations {
    static func decision(_ value: LoopCheckResult) -> [String: Any] {
        let level: String
        switch value.level {
        case .none: level = "none"
        case .warning: level = "warning"
        case .critical: level = "critical"
        }
        return [
            "level": level, "message": value.message as Any? ?? NSNull(),
            "warningKey": value.warningKey as Any? ?? NSNull(),
        ]
    }

    static func observe(_ row: [String: Any]) -> [String: Any] {
        switch row["kind"] as! String {
        case "fingerprint":
            var parameters = row["params"] as! [String: Any]
            switch row["special"] as? String {
            case "nan": parameters["value"] = Double.nan
            case "positiveInfinity": parameters["value"] = Double.infinity
            case "negativeInfinity": parameters["value"] = -Double.infinity
            case "date": parameters["value"] = Date(timeIntervalSince1970: 123456)
            case "data": parameters["value"] = Data([0, 1, 255])
            case "url": parameters["value"] = URL(string: "https://example.invalid/owned")!
            default: break
            }
            return ["digest": ToolLoopFingerprint.arguments(row["tool"] as! String, parameters)]
        case "outcome":
            return [
                "digest": ToolLoopFingerprint.outcome(
                    row["output"] as? String, error: row["error"] as? String)
            ]
        case "unknown":
            return ["tool": ToolLoopFingerprint.unknownTool(row["error"] as? String) as Any? ?? NSNull()]
        default:
            let configuration: ToolLoopConfig
            if let values = row["config"] as? [Int] {
                configuration = ToolLoopConfig(
                    historySize: values[0], warningThreshold: values[1], unknownToolThreshold: values[2],
                    criticalThreshold: values[3], globalCircuitBreakerThreshold: values[4])
            } else {
                configuration = ToolLoopConfig()
            }
            let detector = ToolLoopDetector(config: configuration)
            var outputs: [[String: Any]] = []
            for operation in row["operations"] as! [[String: Any]] {
                switch operation["op"] as! String {
                case "reset":
                    detector.reset()
                    outputs.append(["reset": true])
                case "check":
                    outputs.append(
                        decision(
                            detector.check(
                                toolName: operation["tool"] as! String,
                                params: operation["params"] as! [String: Any])))
                default:
                    outputs.append(
                        decision(
                            detector.record(
                                toolName: operation["tool"] as! String,
                                params: operation["params"] as! [String: Any],
                                result: operation["output"] as? String,
                                errorMessage: operation["error"] as? String,
                                toolCallId: operation["id"] as? String)))
                }
            }
            return [
                "configuration": [
                    configuration.historySize, configuration.warningThreshold,
                    configuration.unknownToolThreshold, configuration.criticalThreshold,
                    configuration.globalCircuitBreakerThreshold,
                ], "decisions": outputs, "pass": decision(.pass),
            ]
        }
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
final class FrozenLoopContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String]]

        init() throws {
            guard
                let url = Bundle(for: FrozenLoopContracts.self).url(
                    forResource: "LoopContracts", withExtension: "json")
            else {
                throw NSError(domain: "LoopFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "8951ba391a6483b150282c317daac5c2c91ef9867eede7a6417adec0559f4117" else {
                throw NSError(domain: "LoopFixture", code: 2)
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
                XCTAssertEqual(names.count, 352, file: file, line: line)
                print("OWNED_LOOP_REPLAY locale=\(language) cases=\(names.count) preferred=\(preferred)")
            }
            for name in names {
                guard let input = data.index[name], let expected = data.expected[language]?[name] else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let observed = OwnedLoopObservations.observe(input)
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
