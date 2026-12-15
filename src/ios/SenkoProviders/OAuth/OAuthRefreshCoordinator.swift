import Foundation

protocol RefreshableOAuthToken {
    var accessToken: String { get }
    var refreshToken: String? { get }
    var isExpired: Bool { get }
}

enum OAuthRefreshErrorClassifier {
    private static let marker = "oauth_http_status="
    static func makeErrorMessage(status: Int, body: String) -> String { "\(marker)\(status) \(body)" }

    /// The message a failed token request may show or log: the status, and of
    /// the body only what the refresh classifier reads, the OAuth `error` code,
    /// with `error_description` masked and capped (`ProviderErrorText`). The
    /// raw body is never kept in it; `isTokenInvalid` finds the same status and
    /// code in this text as in the raw one.
    static func displayedErrorMessage(status: Int, body: String) -> String {
        let object = ProviderErrorText.firstJSONValue(in: body) as? [String: Any]
        var safe: [String: String] = [:]
        if let code = object?["error"] as? String { safe["error"] = SecretRedaction.errorText(code, cap: 64) }
        if let description = object?["error_description"] as? String {
            safe["error_description"] = ProviderErrorText.masked(description)
        }
        let json = safe.isEmpty ? "" : (try? JSONSerialization.data(withJSONObject: safe, options: [.sortedKeys, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        return makeErrorMessage(status: status, body: json)
    }

    static func parseStatus(from message: String) -> Int? {
        guard let range = message.range(of: marker) else { return nil }
        let digits = message[range.upperBound...].prefix { $0 >= "0" && $0 <= "9" }
        return Int(digits)
    }
    static func parseErrorCode(fromBody message: String) -> String? {
        let tail: Substring
        if let range = message.range(of: marker) { tail = message[range.upperBound...] }
        else { tail = message[...] }
        guard let start = tail.firstIndex(of: "{"),
              let object = (try? JSONSerialization.jsonObject(with: Data(tail[start...].utf8))) as? [String: Any],
              let code = object["error"] as? String else { return nil }
        return code.lowercased()
    }
    static func containsWholeToken(_ token: String, in message: String) -> Bool {
        guard !token.isEmpty else { return false }
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" }
        var start = message.startIndex
        while let range = message.range(of: token, range: start..<message.endIndex) {
            let left = range.lowerBound == message.startIndex || !isWord(message[message.index(before: range.lowerBound)])
            let right = range.upperBound == message.endIndex || !isWord(message[range.upperBound])
            if left && right { return true }
            start = range.upperBound
        }
        return false
    }
    static func isTokenInvalid(_ error: LLMError, fatalErrorCodes: Set<String>) -> Bool {
        guard case .providerError(let message) = error else { return false }
        if let code = parseErrorCode(fromBody: message), fatalErrorCodes.contains(code) { return true }
        if let status = parseStatus(from: message), [400, 401, 403].contains(status) { return true }
        let lower = message.lowercased()
        return fatalErrorCodes.contains { code in
            !code.isEmpty && !code.allSatisfy(\.isNumber) && containsWholeToken(code, in: lower)
        }
    }
}

/// Persistence belongs to the caller. Re-read it after failure so stale callers
/// can never delete a credential another request has already replaced.
enum OAuthRefreshCoordinator {
    static func resolveAfterRefreshFailure<Token: RefreshableOAuthToken>(
        providerName: String, staleRefreshToken: String, existingStorage: Token, error: Error,
        isFatal: (LLMError) -> Bool, loadCurrent: () -> Token?, deleteCredentials: () -> Void,
        log: (String) -> Void = { _ in }
    ) throws -> Token {
        log("\(providerName): refresh failed (\(diagnostic(error)))")
        let current = loadCurrent()
        if let error = error as? LLMError, isFatal(error) {
            if let current, current.refreshToken != staleRefreshToken {
                log("\(providerName): using the concurrently replaced credential")
                return current
            }
            deleteCredentials()
            log("\(providerName): rejected refresh credential removed")
            throw reconnect(providerName)
        }
        let candidate = current ?? existingStorage
        guard !candidate.isExpired else {
            log("\(providerName): refresh failed and the access token has expired")
            throw reconnect(providerName)
        }
        log("\(providerName): keeping the valid access token after refresh failure")
        return candidate
    }
    /// Log categories/codes only: localized descriptions and response bodies may
    /// contain tokens, URLs or other account data.
    private static func diagnostic(_ error: Error) -> String {
        if let error = error as? LLMError {
            switch error {
            case .networkError(let cause): return "network " + diagnostic(cause)
            case .decodingError: return "response decoding"
            case .providerError(let message):
                let status = OAuthRefreshErrorClassifier.parseStatus(from: message).map { " status=\($0)" } ?? ""
                let code = OAuthRefreshErrorClassifier.parseErrorCode(fromBody: message)
                let known = ["invalid_grant", "invalid_token", "invalid_request", "unauthorized_client", "refresh_token_reused", "server_error", "temporarily_unavailable"]
                let reason = code.flatMap { known.contains($0) ? " reason=" + $0 : nil } ?? ""
                return "provider" + status + reason
            case .cancelled: return "cancelled"
            case .rateLimited: return "rate limited"
            case .invalidAPIKey: return "invalid credential"
            case .transientError: return "transient provider failure"
            case .unknown: return "unknown failure"
            }
        }
        if error is CancellationError { return "cancelled" }
        let value = error as NSError
        if [NSURLErrorDomain, NSCocoaErrorDomain, NSOSStatusErrorDomain].contains(value.domain) {
            return "\(value.domain) code=\(value.code)"
        }
        return "unclassified failure"
    }
    static func reconnect(_ provider: String) -> LLMError {
        .invalidAPIKey(detail: String(format: AppLocalized("%@: Reconnect your account to continue."), provider))
    }
}
