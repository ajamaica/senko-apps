import Foundation
import Combine

@MainActor
final class KimiOAuthManager: ObservableObject {
    static let shared = KimiOAuthManager()
    static let officialClientID = "17e5f671-d194-4dfb-9706-5516cb48c098"
    var clientID: String { Bundle.main.object(forInfoDictionaryKey: "KimiOAuthClientID") as? String ?? Self.officialClientID }
    var isLoginAvailable: Bool { !clientID.isEmpty }
    private var refreshes: [String: (generation: UUID, task: Task<KimiTokenStorage, Error>)] = [:]
    private let logger = AppLogger(category: "KimiOAuth")

    struct DeviceLoginPresentation {
        let userCode: String
        let verificationURL: String
    }
    func isAuthenticated(instanceId: String) -> Bool { stored(instanceId) != nil }
    func logout(instanceId: String) {
        refreshes.removeValue(forKey: instanceId)?.task.cancel()
        ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId)
    }
    func login(instanceId: String, present: @escaping (DeviceLoginPresentation) -> Void) async throws {
        guard isLoginAvailable else { throw LLMError.invalidAPIKey() }
        let (json, status) = try await KimiOAuthWire.post(path: KimiDeviceFlow.deviceAuthorizationPath, fields: ["client_id": clientID])
        guard (200..<300).contains(status) else {
            throw KimiOAuthWire.failure("\(status) " + (json["error_description"] as? String ?? json["error"] as? String ?? "unknown"))
        }
        let authorization = try KimiDeviceFlow.parseDeviceAuthorization(json)
        guard authorization.interval.isFinite, authorization.interval >= 0, authorization.expiresIn.isFinite else {
            throw LLMError.providerError(message: AppLocalized("Kimi returned incomplete device sign-in details."))
        }
        present(DeviceLoginPresentation(userCode: authorization.userCode, verificationURL: authorization.openURL))
        let deadline = Date().addingTimeInterval(authorization.expiresIn)
        var interval = authorization.interval
        while Date() < deadline {
            try await Task.sleep(for: .seconds(interval))
            let (reply, status) = try await KimiOAuthWire.post(path: KimiDeviceFlow.tokenPath,
                fields: ["grant_type": "urn:ietf:params:oauth:grant-type:device_code", "device_code": authorization.deviceCode, "client_id": clientID])
            switch KimiDeviceFlow.classifyPoll(json: reply, httpOK: (200..<300).contains(status)) {
            case .success(let access, let refresh, let expires):
                try Task.checkCancellation()
                let now = Date()
                let token = KimiTokenStorage(accessToken: access, refreshToken: refresh, expireDate: expires.map { now.addingTimeInterval($0) }, deviceId: UUID().uuidString, lastRefresh: now)
                ProviderKeychainHelper.saveOAuthToken(token, instanceId: instanceId)
                return
            case .pending: continue
            case .slowDown: interval = KimiDeviceFlow.bumpedInterval(interval)
            case .denied(let detail), .expired(let detail), .fatal(let detail): throw KimiOAuthWire.failure(detail)
            }
        }
        throw LLMError.providerError(message: AppLocalized("Kimi sign-in timed out. Start again to get a new code."))
    }
    func validAccessToken(instanceId: String) async throws -> String {
        guard var current = stored(instanceId) else { throw LLMError.invalidAPIKey() }
        if current.refreshToken != nil, let expiry = current.expireDate, expiry.timeIntervalSinceNow <= 300 {
            current = try await refresh(instanceId: instanceId, current: current)
        }
        guard !current.accessToken.isEmpty else { throw LLMError.invalidAPIKey() }
        return current.accessToken
    }
    private func refresh(instanceId: String, current: KimiTokenStorage) async throws -> KimiTokenStorage {
        if let active = refreshes[instanceId] { return try await active.task.value }
        let generation = UUID()
        let task = Task { [self] in
            guard let stale = current.refreshToken else { throw LLMError.invalidAPIKey() }
            do {
                let (json, status) = try await KimiOAuthWire.post(path: KimiDeviceFlow.tokenPath,
                    fields: ["grant_type": "refresh_token", "refresh_token": stale, "client_id": clientID])
                guard (200..<300).contains(status), let access = json["access_token"] as? String else {
                    // Kimi's classifier consumes the provider's code, not HTTP status.
                    throw KimiOAuthWire.failure(json["error"] as? String ?? "unknown")
                }
                try Task.checkCancellation()
                let now = Date()
                let updated = KimiTokenStorage(accessToken: access, refreshToken: json["refresh_token"] as? String ?? stale,
                    expireDate: (json["expires_in"] as? TimeInterval).map { now.addingTimeInterval($0) }, deviceId: current.deviceId, lastRefresh: now)
                ProviderKeychainHelper.saveOAuthToken(updated, instanceId: instanceId)
                return updated
            } catch {
                // Logout cancels the shared operation. Do not return its stale
                // credential or save a late response after credentials are removed.
                try Task.checkCancellation()
                return try KimiOAuthRefreshCoordinator.resolveAfterRefreshFailure(staleRefreshToken: stale,
                    existingStorage: current, error: error, isFatal: KimiOAuthRefreshCoordinator.isRefreshTokenInvalid,
                    loadCurrent: { self.stored(instanceId) }, deleteCredentials: { ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId) },
                    log: { self.logger.info($0) })
            }
        }
        refreshes[instanceId] = (generation, task)
        defer { if refreshes[instanceId]?.generation == generation { refreshes.removeValue(forKey: instanceId) } }
        return try await task.value
    }
    private func stored(_ id: String) -> KimiTokenStorage? {
        ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: KimiTokenStorage.self)
    }
}
