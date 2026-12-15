import Foundation

struct ClaudeTokenStorage: Codable, Sendable, RefreshableOAuthToken {
    var accessToken: String
    var refreshToken: String?
    var expireDate: Date?
    var lastRefresh: Date?
    var isExpired: Bool { expireDate.map { $0 < Date() } ?? false }
}

enum ClaudeOAuthRefreshCoordinator {
    static func resolveAfterRefreshFailure(
        staleRefreshToken: String, existingStorage: ClaudeTokenStorage, error: Error,
        isFatal: (LLMError) -> Bool, loadCurrent: () -> ClaudeTokenStorage?, deleteCredentials: () -> Void,
        log: (String) -> Void = { _ in }
    ) throws -> ClaudeTokenStorage {
        try OAuthRefreshCoordinator.resolveAfterRefreshFailure(providerName: "Claude",
            staleRefreshToken: staleRefreshToken, existingStorage: existingStorage, error: error,
            isFatal: isFatal, loadCurrent: loadCurrent, deleteCredentials: deleteCredentials, log: log)
    }
}
