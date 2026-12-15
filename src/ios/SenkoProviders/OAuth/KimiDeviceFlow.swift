import Foundation

enum KimiDeviceFlow {
    static let authHost = "https://auth.kimi.com"
    static let deviceAuthorizationPath = "/api/oauth/device_authorization"
    static let tokenPath = "/api/oauth/token"
    struct DeviceAuthorization: Equatable {
        let deviceCode: String
        let userCode: String
        let verificationURI: String
        let verificationURIComplete: String?
        let expiresIn: TimeInterval
        let interval: TimeInterval
        var openURL: String { verificationURIComplete ?? verificationURI }
    }
    enum PollOutcome: Equatable {
        case success(accessToken: String, refreshToken: String?, expiresIn: TimeInterval?)
        case pending, slowDown
        case denied(String), expired(String), fatal(String)
    }
    static func parseDeviceAuthorization(_ json: [String: Any]) throws -> DeviceAuthorization {
        guard let device = json["device_code"] as? String, let user = json["user_code"] as? String,
              let url = (json["verification_uri"] as? String ?? json["verification_url"] as? String) else {
            throw LLMError.providerError(message: AppLocalized("Kimi returned incomplete device sign-in details."))
        }
        return DeviceAuthorization(deviceCode: device, userCode: user, verificationURI: url,
            verificationURIComplete: (json["verification_uri_complete"] as? String ?? json["verification_url_complete"] as? String),
            expiresIn: json["expires_in"] as? TimeInterval ?? 900, interval: json["interval"] as? TimeInterval ?? 5)
    }
    static func classifyPoll(json: [String: Any], httpOK: Bool) -> PollOutcome {
        if httpOK, let access = json["access_token"] as? String {
            return .success(accessToken: access, refreshToken: json["refresh_token"] as? String, expiresIn: json["expires_in"] as? TimeInterval)
        }
        let code = (json["error"] as? String ?? "unknown_error").lowercased()
        let description = json["error_description"] as? String ?? code
        switch code {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown
        case "access_denied": return .denied(description)
        case "expired_token": return .expired(description)
        default: return .fatal(description)
        }
    }
    static func bumpedInterval(_ current: TimeInterval) -> TimeInterval { current + 5 }
}
