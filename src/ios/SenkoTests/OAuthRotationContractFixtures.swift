import CryptoKit
import Foundation
import XCTest

@testable import Senko

enum OwnedOAuthRotationObservations {
    static func expiry(_ row: [String: Any]) -> Date? {
        switch row["expiry"] as! String {
        case "past": return Date(timeIntervalSince1970: 946_684_800)
        case "future": return Date(timeIntervalSince1970: 2_051_222_400)
        default: return nil
        }
    }
    static func claude(_ row: [String: Any]) -> ClaudeTokenStorage {
        ClaudeTokenStorage(
            accessToken: row["access"] as! String, refreshToken: row["refresh"] as? String,
            expireDate: expiry(row), lastRefresh: Date(timeIntervalSince1970: 946_684_700))
    }
    static func kimi(_ row: [String: Any]) -> KimiTokenStorage {
        KimiTokenStorage(
            accessToken: row["access"] as! String, refreshToken: row["refresh"] as? String,
            expireDate: expiry(row), deviceId: "owned-device",
            lastRefresh: Date(timeIntervalSince1970: 946_684_700))
    }
    static func codex(_ row: [String: Any]) -> CodexTokenStorage {
        CodexTokenStorage(
            accessToken: row["access"] as! String, refreshToken: row["refresh"] as? String,
            idToken: "owned-id", expireDate: expiry(row),
            lastRefresh: Date(timeIntervalSince1970: 946_684_700), accountId: "owned-account",
            planType: "owned-plan")
    }
    static func xai(_ row: [String: Any]) -> XAITokenStorage {
        XAITokenStorage(
            accessToken: row["access"] as! String, refreshToken: row["refresh"] as? String,
            idToken: "owned-id", expireDate: expiry(row),
            lastRefresh: Date(timeIntervalSince1970: 946_684_700),
            tokenEndpoint: "https://owned.example.invalid/token", email: "owned@example.invalid",
            displayName: "Owned", accountId: "owned-account")
    }
    static func encoded<T: Encodable>(_ token: T) throws -> [String: Any] {
        ["kind": "token", "value": try JSONSerialization.jsonObject(with: JSONEncoder().encode(token))]
    }
    static func failure(_ error: Error) -> [String: Any] {
        if case LLMError.providerError(let message) = error {
            return ["kind": "provider", "message": message]
        }
        if case LLMError.transientError(let message) = error {
            return ["kind": "transient", "message": message]
        }
        let value = error as NSError
        return [
            "kind": "other", "domain": value.domain, "code": value.code,
            "message": value.localizedDescription,
        ]
    }
    static func observe(_ row: [String: Any]) -> [String: Any] {
        switch row["kind"] as! String {
        case "classification":
            let message = OAuthRefreshErrorClassifier.makeErrorMessage(
                status: row["status"] as! Int, body: row["body"] as! String)
            let error = LLMError.providerError(message: message)
            return [
                "message": message, "kimiInvalid": KimiOAuthRefreshCoordinator.isRefreshTokenInvalid(error),
                "rotating": OAuthRefreshErrorClassifier.isTokenInvalid(
                    error, fatalErrorCodes: ["invalid_grant", "refresh_token_reused"]),
                "nonRotating": OAuthRefreshErrorClassifier.isTokenInvalid(
                    error, fatalErrorCodes: ["invalid_grant"]),
            ]
        case "device":
            do {
                let value = try KimiDeviceFlow.parseDeviceAuthorization(row["json"] as! [String: Any])
                return [
                    "kind": "authorization", "deviceCode": value.deviceCode, "userCode": value.userCode,
                    "uri": value.verificationURI,
                    "complete": value.verificationURIComplete as Any? ?? NSNull(),
                    "openURL": value.openURL, "expiresIn": value.expiresIn, "interval": value.interval,
                ]
            } catch { return failure(error) }
        case "poll":
            let value = KimiDeviceFlow.classifyPoll(
                json: row["json"] as! [String: Any], httpOK: row["httpOK"] as! Bool)
            var result: [String: Any] = [
                "bumpedInterval": KimiDeviceFlow.bumpedInterval(row["interval"] as! Double)
            ]
            switch value {
            case .success(let access, let refresh, let expiry):
                result.merge([
                    "kind": "success", "access": access, "refresh": refresh as Any? ?? NSNull(),
                    "expiresIn": expiry as Any? ?? NSNull(),
                ]) { _, value in value }
            case .pending: result["kind"] = "pending"
            case .slowDown: result["kind"] = "slowDown"
            case .denied(let message):
                result["kind"] = "denied"
                result["message"] = message
            case .expired(let message):
                result["kind"] = "expired"
                result["message"] = message
            case .fatal(let message):
                result["kind"] = "fatal"
                result["message"] = message
            }
            return result
        default: break
        }
        let provider = row["provider"] as! String
        let existing = row["existing"] as! [String: Any]
        let current = row["current"] as? [String: Any]
        let stale = row["stale"] as! String
        let error: Error
        switch row["error"] as! String {
        case "invalidGrant":
            error = LLMError.providerError(
                message: OAuthRefreshErrorClassifier.makeErrorMessage(
                    status: 400, body: "{\"error\":\"invalid_grant\"}"))
        case "reused":
            error = LLMError.providerError(
                message: OAuthRefreshErrorClassifier.makeErrorMessage(
                    status: 400, body: "{\"error\":\"refresh_token_reused\"}"))
        case "transient": error = LLMError.transientError(message: "owned temporary outage")
        case "network":
            error = LLMError.networkError(
                underlying: NSError(
                    domain: "OwnedRotationNetwork", code: -1001,
                    userInfo: [NSLocalizedDescriptionKey: "owned timeout"]))
        default:
            error = NSError(
                domain: "OwnedRotationOther", code: 73, userInfo: [NSLocalizedDescriptionKey: "owned failure"]
            )
        }
        var events: [[String: Any]] = []
        var deletes = 0
        var loads = 0
        let fatal: (LLMError) -> Bool = { error in
            let answer: Bool
            switch row["fatal"] as! String {
            case "true": answer = true
            case "false": answer = false
            default:
                answer =
                    provider == "kimi"
                    ? KimiOAuthRefreshCoordinator.isRefreshTokenInvalid(error)
                    : OAuthRefreshErrorClassifier.isTokenInvalid(
                        error, fatalErrorCodes: Set(row["codes"] as! [String]))
            }
            events.append(["event": "fatal", "result": answer])
            return answer
        }
        let delete = {
            deletes += 1
            events.append(["event": "delete"])
        }
        let log: (String) -> Void = { events.append(["event": "log", "message": $0]) }
        func loaded<T>(_ value: T?) -> T? {
            loads += 1
            events.append(["event": "load", "present": value != nil])
            return value
        }
        var outcome: [String: Any]
        var expiration: [String: Any] = [:]
        do {
            switch provider {
            case "claude", "claude-generic":
                let old = claude(existing)
                let new = current.map(claude)
                expiration = ["existing": old.isExpired, "current": new.map(\.isExpired) as Any? ?? NSNull()]
                if provider == "claude" {
                    outcome = try encoded(
                        ClaudeOAuthRefreshCoordinator.resolveAfterRefreshFailure(
                            staleRefreshToken: stale, existingStorage: old, error: error, isFatal: fatal,
                            loadCurrent: { loaded(new) }, deleteCredentials: delete, log: log))
                } else {
                    outcome = try encoded(
                        OAuthRefreshCoordinator.resolveAfterRefreshFailure(
                            providerName: "Claude", staleRefreshToken: stale, existingStorage: old,
                            error: error, isFatal: fatal, loadCurrent: { loaded(new) },
                            deleteCredentials: delete, log: log))
                }
            case "codex":
                let old = codex(existing)
                let new = current.map(codex)
                expiration = ["existing": old.isExpired, "current": new.map(\.isExpired) as Any? ?? NSNull()]
                outcome = try encoded(
                    OAuthRefreshCoordinator.resolveAfterRefreshFailure(
                        providerName: "Codex", staleRefreshToken: stale, existingStorage: old, error: error,
                        isFatal: fatal, loadCurrent: { loaded(new) }, deleteCredentials: delete, log: log))
            case "xai":
                let old = xai(existing)
                let new = current.map(xai)
                expiration = ["existing": old.isExpired, "current": new.map(\.isExpired) as Any? ?? NSNull()]
                outcome = try encoded(
                    OAuthRefreshCoordinator.resolveAfterRefreshFailure(
                        providerName: "xAI", staleRefreshToken: stale, existingStorage: old, error: error,
                        isFatal: fatal, loadCurrent: { loaded(new) }, deleteCredentials: delete, log: log))
            default:
                let old = kimi(existing)
                let new = current.map(kimi)
                expiration = ["existing": old.isExpired, "current": new.map(\.isExpired) as Any? ?? NSNull()]
                outcome = try encoded(
                    KimiOAuthRefreshCoordinator.resolveAfterRefreshFailure(
                        staleRefreshToken: stale, existingStorage: old, error: error, isFatal: fatal,
                        loadCurrent: { loaded(new) }, deleteCredentials: delete, log: log))
            }
        } catch { outcome = failure(error) }
        return [
            "outcome": outcome, "events": events, "loads": loads, "deletes": deletes,
            "expiration": expiration,
        ]
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
final class FrozenOAuthRotationContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String: [String]]]
        let counts: [String: Int]

        init() throws {
            guard
                let url = Bundle(for: FrozenOAuthRotationContracts.self).url(
                    forResource: "OAuthRotationContracts", withExtension: "json")
            else {
                throw NSError(domain: "OAuthRotationFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "e24ad2765b4496f9a38514202e92d42196c735ce2c8f4fbdf58dc237d7d45581" else {
                throw NSError(domain: "OAuthRotationFixture", code: 2)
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
                    "OWNED_OAUTH_ROTATION_REPLAY locale=\(language) suite=\(suite) cases=\(names.count) preferred=\(preferred)"
                )
            }
            for name in names {
                guard let input = data.index[name], input["suite"] as? String == suite,
                    let expected = data.expected[language]?[name]
                else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let observed = OwnedOAuthRotationObservations.observe(input)
                let actualBytes = try JSONSerialization.data(withJSONObject: observed, options: [.sortedKeys])
                let expectedBytes = try JSONSerialization.data(
                    withJSONObject: expected, options: [.sortedKeys])
                XCTAssertEqual(
                    actualBytes, expectedBytes, "Frozen OAuth observation: \(name), locale \(language)",
                    file: file, line: line)
            }
        } catch {
            XCTFail("OAuth fixture replay failed: \(error)", file: file, line: line)
        }
    }

}
