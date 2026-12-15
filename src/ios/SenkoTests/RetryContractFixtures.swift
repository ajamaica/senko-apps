import CryptoKit
import Foundation
import XCTest

@testable import Senko

enum OwnedRetryObservations {
    private final class Journal: @unchecked Sendable {
        private let lock = NSLock()
        private var attempts = 0
        private var events: [[String: Any]] = []
        func begin() -> Int {
            lock.lock()
            defer { lock.unlock() }
            attempts += 1
            events.append(["event": "operation", "attempt": attempts])
            return attempts
        }
        func gate(_ threshold: Int) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let allowed = attempts < threshold
            events.append(["event": "canRetry", "attempt": attempts, "allowed": allowed])
            return allowed
        }
        func sleep(_ nanoseconds: UInt64) {
            lock.lock()
            defer { lock.unlock() }
            events.append(["event": "sleep", "nanoseconds": nanoseconds])
        }
        func finish(_ outcome: [String: Any]) -> [String: Any] {
            lock.lock()
            defer { lock.unlock() }
            return ["attempts": attempts, "events": events, "outcome": outcome]
        }
    }

    static func observe(_ row: [String: Any]) async -> [String: Any] {
        let retries = row["maxRetries"] as! Int
        let delay = row["delay"] as! Double
        let pattern = row["pattern"] as! [String]
        let gateAfter = row["gateAfter"] as! Int
        let defaults = row["defaults"] as! Bool
        let journal = Journal()
        let operation: () async throws -> String = {
            let attempt = journal.begin()
            await Task.yield()
            switch pattern[min(attempt - 1, pattern.count - 1)] {
            case "success": return "owned-result-\(attempt)"
            case "transient": throw LLMError.transientError(message: "owned transient \(attempt)")
            case "stream-open":
                throw LLMError.transientError(message: "owned stream open failed before emission")
            case "provider": throw LLMError.providerError(message: "owned provider rejection \(attempt)")
            case "network":
                throw LLMError.networkError(
                    underlying: NSError(
                        domain: "OwnedRetryNetwork", code: -1001,
                        userInfo: [NSLocalizedDescriptionKey: "owned timeout"]))
            case "cancellation": throw CancellationError()
            default:
                throw NSError(
                    domain: "OwnedRetryOther", code: 73,
                    userInfo: [NSLocalizedDescriptionKey: "owned unrelated failure"])
            }
        }
        let canRetry = { journal.gate(gateAfter) }
        let sleeper: (UInt64) async -> Void = { nanoseconds in
            journal.sleep(nanoseconds)
            await Task.yield()
        }
        do {
            let result: String
            if defaults {
                result = try await ModelUseOffloadBridge.withTransientRetry(
                    label: "owned retry probe", canRetry: canRetry, sleeper: sleeper, operation: operation)
            } else {
                result = try await ModelUseOffloadBridge.withTransientRetry(
                    label: "owned retry probe", maxRetries: retries, initialDelaySeconds: delay,
                    canRetry: canRetry, sleeper: sleeper, operation: operation)
            }
            return journal.finish(["kind": "success", "value": result])
        } catch LLMError.transientError(let message) {
            return journal.finish(["kind": "transient", "message": message])
        } catch LLMError.providerError(let message) {
            return journal.finish(["kind": "provider", "message": message])
        } catch LLMError.networkError(let underlying) {
            let error = underlying as NSError
            return journal.finish([
                "kind": "network", "domain": error.domain, "code": error.code,
                "message": error.localizedDescription,
            ])
        } catch is CancellationError {
            return journal.finish(["kind": "cancellation"])
        } catch {
            let error = error as NSError
            return journal.finish([
                "kind": "other", "domain": error.domain, "code": error.code,
                "message": error.localizedDescription,
            ])
        }
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
final class FrozenRetryContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String]]

        init() throws {
            guard
                let url = Bundle(for: FrozenRetryContracts.self).url(
                    forResource: "RetryContracts", withExtension: "json")
            else {
                throw NSError(domain: "RetryFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "c838abbd3628255706bc1a575aa4fc6e71c504ba28d03f83d8331659463870f3" else {
                throw NSError(domain: "RetryFixture", code: 2)
            }
            let value = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            rows = value["cases"] as! [[String: Any]]
            index = Dictionary(uniqueKeysWithValues: rows.map { ($0["name"] as! String, $0) })
            expected = value["expected"] as! [String: [String: Any]]
            methods = value["methods"] as! [String: [String]]
        }
    }
    private static let corpus = Result { try Corpus() }

    static func verify(_ method: String?, file: StaticString = #filePath, line: UInt = #line) async {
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
                XCTAssertEqual(names.count, 1606, file: file, line: line)
                print("OWNED_RETRY_REPLAY locale=\(language) cases=\(names.count) preferred=\(preferred)")
            }
            for name in names {
                guard let input = data.index[name], let expected = data.expected[language]?[name] else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let observed = await OwnedRetryObservations.observe(input)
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
