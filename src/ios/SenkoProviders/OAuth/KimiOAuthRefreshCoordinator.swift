import Foundation

struct KimiTokenStorage: Codable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expireDate: Date?
    var deviceId: String
    var lastRefresh: Date?
    var isExpired: Bool { expireDate.map { $0 < Date() } ?? false }
}

enum KimiOAuthRefreshCoordinator {
    static func isRefreshTokenInvalid(_ error: LLMError) -> Bool {
        guard case .providerError(let message) = error else { return false }
        let lower = message.lowercased()
        return ["400", "401", "403", "invalid_grant", "refresh_token_reused", "refresh_token"].contains(where: lower.contains)
    }
    // Keep the public token record's conformance unchanged. This local view
    // lets both specialized coordinators use the same failure-resolution rule.
    private struct TokenView: RefreshableOAuthToken {
        let value: KimiTokenStorage
        var accessToken: String { value.accessToken }
        var refreshToken: String? { value.refreshToken }
        var isExpired: Bool { value.isExpired }
    }
    static func resolveAfterRefreshFailure(
        staleRefreshToken: String, existingStorage: KimiTokenStorage, error: Error,
        isFatal: (LLMError) -> Bool, loadCurrent: () -> KimiTokenStorage?, deleteCredentials: () -> Void,
        log: (String) -> Void = { _ in }
    ) throws -> KimiTokenStorage {
        try OAuthRefreshCoordinator.resolveAfterRefreshFailure(providerName: "Kimi",
            staleRefreshToken: staleRefreshToken, existingStorage: TokenView(value: existingStorage), error: error,
            isFatal: isFatal, loadCurrent: { loadCurrent().map(TokenView.init) },
            deleteCredentials: deleteCredentials, log: log).value
    }
}
