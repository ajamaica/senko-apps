import Foundation

struct XAITokenStorage: Codable, Sendable, RefreshableOAuthToken {
    let accessToken: String
    let refreshToken: String?
    let idToken: String?
    let expireDate: Date?
    let lastRefresh: Date?
    let tokenEndpoint: String?
    let email: String?
    let displayName: String?
    let accountId: String?
    var isExpired: Bool { expireDate.map { $0 < Date() } ?? false }
}
