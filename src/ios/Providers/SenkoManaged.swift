import AuthenticationServices
import Combine
import CryptoKit
import DeviceCheck
import Foundation
import Security
import SwiftUI
import StoreKit

/// Public deployment metadata only. Identity credentials never enter provider storage.
enum SenkoManaged {
    static let instanceID = "senko-managed"
    static let redirectURI = "senko://auth/callback"
    static let outputLimitKey = "senko.managedOutputTokenLimit"
    /// Above any limit the service sets; guards against a bad stored value.
    static let outputTokenCeiling = 32_768
    static var outputTokenLimit: Int {
        let configured = UserDefaults.standard.integer(forKey: outputLimitKey)
        return configured > 0 ? min(configured, outputTokenCeiling) : 4096
    }
    static var configuredBaseURL: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "SenkoAPIBaseURL") as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
    private static let backendLock = NSLock()
    private static var resolvedBackend: URL?
    static var baseURL: URL? {
        backendLock.withLock { resolvedBackend ?? configuredBaseURL }
    }

    /// Resolve before reading credentials or constructing a managed request. A
    /// verified sandbox app uses a separate database and Keychain identity. This
    /// changes billing infrastructure only, never the app's features or review UI.
    static func prepareBackend() async throws {
        guard let configured = configuredBaseURL else { throw SenkoAccountError.unavailable }
        let resolved = try await SenkoBackendResolution.shared.resolve(configured: configured)
        backendLock.withLock { resolvedBackend = resolved }
    }

    static func backendURL(configured: URL, environment: AppStore.Environment) throws -> URL {
        guard configured.absoluteString == "https://api.senko.computer" else { return configured }
        switch environment {
        case .production: return configured
        case .sandbox: return URL(string: "https://senko-apple-sandbox-apple-sandbox.up.railway.app")!
        // Local StoreKit fixtures never route to the live managed service.
        default: throw SenkoAccountError.unavailable
        }
    }

}

/// One environment decision per process, shared by startup, intents and checkout.
/// Failed lookups can retry; they must never silently register on production.
@MainActor
final class SenkoBackendResolution {
    static let shared = SenkoBackendResolution()
    private var pending: Task<URL, Error>?
    private var resolved: URL?
    private let useStoreEnvironment: Bool
    private let environment: @MainActor () async throws -> AppStore.Environment

    init(useStoreEnvironment: Bool = SenkoBackendResolution.isReleaseBuild,
         environment: @escaping @MainActor () async throws -> AppStore.Environment = {
             guard case .verified(let transaction) = try await AppTransaction.shared else {
                 throw SenkoAccountError.invalidResponse
             }
             return transaction.environment
         }) {
        self.useStoreEnvironment = useStoreEnvironment
        self.environment = environment
    }

    nonisolated static var isReleaseBuild: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    func resolve(configured: URL) async throws -> URL {
        if let resolved { return resolved }
        if let pending { return try await pending.value }
        // Development builds and explicitly configured isolated deployments retain
        // their endpoint. Ordinary release builds require verified StoreKit data.
        guard useStoreEnvironment, configured.absoluteString == "https://api.senko.computer" else { return configured }
        let task = Task<URL, Error> {
            try await SenkoManaged.backendURL(configured: configured, environment: environment())
        }
        pending = task
        defer { pending = nil }
        let result = try await task.value
        resolved = result
        return result
    }

}

struct SenkoAuthConfiguration: Decodable, Sendable {
    let enabled: Bool
    let mode: String?
    let issuer: String?
    let authorizationEndpoint: URL?
    let tokenEndpoint: URL?
    let clientIds: [String: String]?
    let scopes: [String]?
    var isGuest: Bool { enabled && mode == "guest" }
    var isUsable: Bool {
        isGuest || (enabled && authorizationEndpoint?.scheme == "https" && tokenEndpoint?.scheme == "https"
            && clientIds?["ios"]?.isEmpty == false)
    }
}
struct SenkoBootstrap: Decodable, Sendable {
    /// Picture bytes one request to Senko's model carries, within what its server takes; older pictures become notes.
    static let requestImageBytes = 8 * 1024 * 1024

    struct Model: Decodable, Sendable {
        let id: String
        let name: String
        let contextWindow: Int
        let maxOutputTokens: Int
    }
    struct Media: Decodable, Sendable {
        struct Model: Decodable, Sendable { let id: String; let name: String }
        let image: Model?
        let voice: Model?
    }
    let media: Media?
    struct Capabilities: Decodable, Sendable {
        let webSearch: Bool
        let webRead: Bool
        /// Absent from older backends.
        let typesafe: Bool?
        let connectedApps: Bool?
        /// Senko's chat model takes pictures.
        let vision: Bool?
    }
    struct Limits: Decodable, Sendable { let dailyTokens: Int; let maxOutputTokens: Int }
    let schemaVersion: Int
    let configVersion: String
    let defaultModel: String
    let models: [Model]
    let capabilities: Capabilities
    let limits: Limits
}
struct SenkoUsage: Decodable, Sendable {
    let limitTokens: Int
    let usedTokens: Int
    let reservedTokens: Int
    let remainingTokens: Int
    let resetsAt: String
    let windows: SenkoUsageWindows?
}
struct SenkoUsageWindow: Codable, Sendable {
    let usedPercent: Double
    let resetsAt: String?
}
struct SenkoUsageWindows: Codable, Sendable {
    let fiveHour: SenkoUsageWindow
    let weekly: SenkoUsageWindow
}

struct SenkoUsageBars: View {
    let windows: SenkoUsageWindows
    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s18) {
            Text("Chat usage").senkoType(.body, emphasis: true)
            usageBar("5-hour limit", window: windows.fiveHour)
            usageBar("Weekly limit", window: windows.weekly)
        }
    }
    private func usageBar(_ title: LocalizedStringKey, window: SenkoUsageWindow) -> some View {
        let percent = min(100, max(0, window.usedPercent))
        return VStack(alignment: .leading, spacing: SenkoSpace.s6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(percent.rounded()))% used").monospacedDigit()
            }.senkoType(.body)
            SenkoProgressBar(value: percent / 100)
                .accessibilityLabel(title).accessibilityValue("\(Int(percent.rounded())) percent used")
            if let raw = window.resetsAt, let date = Self.resetDate(raw) {
                if date > Date() {
                    Text("Resets \(date.formatted(date: .abbreviated, time: .shortened))")
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                } else {
                    Text("Ready to refresh").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            } else {
                Text("Starts with your next request").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
        }
    }
    private static func resetDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

struct SenkoAccount: Decodable, Sendable { let id: String; let status: String }

enum SenkoAccountError: LocalizedError {
    case unavailable, signInRequired, accessPending, invalidResponse, storage, http(Int)
    var errorDescription: String? {
        switch self {
        case .unavailable: return String(localized: "Senko access is not available yet.")
        case .accessPending: return String(localized: "Senko access is not enabled yet. Please try again later.")
        case .signInRequired: return String(localized: "Reconnect to Senko to continue.")
        case .invalidResponse: return String(localized: "Senko could not complete this request. Please try again.")
        case .storage: return String(localized: "Your connection could not be saved securely. Please try again.")
        case .http(429): return String(localized: "Your usage limit has been reached. Please try again later.")
        case .http(let status):
            let message = String(localized: "Senko is temporarily unavailable. Please try again.")
            return status > 0 ? "\(message) (HTTP \(status))" : message
        }
    }
}

/// A dedicated, device-only Keychain item, deliberately outside ProviderKeychainHelper.
/// Neither provider exports, iCloud provider sync nor shell credentials enumerate this service.
enum SenkoSessionKeychain {
    static func accountName(for backend: URL?) -> String {
        guard let backend else { return "identity-session-unconfigured" }
        if ["https://api.senko.computer", "https://api.usesenko.com",
            "https://senko-api-staging-production.up.railway.app"].contains(backend.absoluteString) {
            return "identity-session"
        }
        let digest = SHA256.hash(data: Data(backend.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "identity-session-" + digest
    }
    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.usesenko.managed-session",
        kSecAttrAccount as String: accountName(for: SenkoManaged.baseURL),
        kSecAttrSynchronizable as String: false,
    ] }
    static func load() -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SenkoKeychain.copyMatching(request, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
    /// Readable from the first unlock after a restart, so a task started from the
    /// Watch, Siri or an automation can sign in while the phone is locked again.
    /// Still this device only: never in backups to another device or iCloud.
    private static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    /// Sessions saved by earlier versions could only be read while unlocked.
    /// Call while the phone is unlocked; it does nothing once the item is moved.
    static func allowUseWhileLocked() {
        SenkoKeychain.update(query, [kSecAttrAccessible as String: accessibility])
    }

    static func save(_ data: Data) throws {
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: accessibility]
        let status = SenkoKeychain.update(query, attributes)
        if status == errSecItemNotFound {
            guard SenkoKeychain.add(query.merging(attributes) { _, new in new }) == errSecSuccess else {
                throw SenkoAccountError.storage
            }
        } else if status != errSecSuccess { throw SenkoAccountError.storage }
        ProviderCredentialCache.shared.invalidate(SenkoManaged.instanceID)
    }
    static func clear() {
        SenkoKeychain.delete(query)
        ProviderCredentialCache.shared.invalidate(SenkoManaged.instanceID)
    }
}

/// Own active managed streams so signing out closes their network connections.
final class SenkoManagedStreams: @unchecked Sendable {
    static let shared = SenkoManagedStreams()
    private let lock = NSLock()
    private var sessions: [ObjectIdentifier: URLSession] = [:]
    private var shared: URLSession?
    func makeSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        return build()
    }
    /// The session chat streams share, so each round after the first reuses its
    /// connection. Signing out closes it and the next stream opens another.
    func streamSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let shared { return shared }
        let session = build()
        shared = session
        return session
    }
    private func build() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 600
        let session = URLSession(configuration: config, delegate: SenkoNoRedirects(), delegateQueue: nil)
        sessions[ObjectIdentifier(session)] = session
        return session
    }
    func remove(_ session: URLSession) {
        lock.lock()
        sessions.removeValue(forKey: ObjectIdentifier(session))
        if shared === session { shared = nil }
        lock.unlock()
    }
    func cancelAll() {
        lock.lock()
        let active = Array(sessions.values)
        sessions.removeAll()
        shared = nil
        lock.unlock()
        active.forEach { $0.invalidateAndCancel() }
    }
}

/// Reject redirects instead of allowing an access token to follow another host.
final class SenkoNoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) {
        SenkoManagedStreams.shared.remove(session)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
enum SenkoAPIClient {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config, delegate: SenkoNoRedirects(), delegateQueue: nil)
    }()
    static func decode<T: Decodable>(_ type: T.Type, data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: data)
    }
    static func get<T: Decodable>(_ path: String, authenticated: Bool = true) async throws -> T {
        try await send(path, method: "GET", authenticated: authenticated)
    }
    static func post<T: Decodable>(_ path: String) async throws -> T {
        try await send(path, method: "POST", authenticated: true)
    }
    private static func send<T: Decodable>(_ path: String, method: String, authenticated: Bool) async throws -> T {
        try await SenkoManaged.prepareBackend()
        guard let base = SenkoManaged.baseURL else { throw SenkoAccountError.unavailable }
        for attempt in 0...1 {
            var request = URLRequest(url: base.appendingPathComponent(path))
            request.httpMethod = method
            if authenticated {
                let token = try await SenkoSessionStore.shared.accessToken(forceRefresh: attempt == 1)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 && authenticated {
                if attempt == 0 { continue }
                await SenkoSessionStore.shared.signOut()
                throw SenkoAccountError.signInRequired
            }
            if status == 403 { throw SenkoAccountError.accessPending }
            guard (200..<300).contains(status) else { throw SenkoAccountError.http(status) }
            return try decode(T.self, data: data)
        }
        throw SenkoAccountError.signInRequired
    }
    /// Guest tokens only travel to fixed paths on the trusted app backend.
    static func guestRequest(path: String, method: String = "POST", token: String? = nil, body: Data? = nil) async throws -> Data {
        try await SenkoManaged.prepareBackend()
        guard let base = SenkoManaged.baseURL,
              ["v1/auth/guest", "v1/auth/guest/refresh", "v1/auth/guest/challenge"].contains(path) else { throw SenkoAccountError.unavailable }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SenkoAccountError.signInRequired }
        guard (200..<300).contains(status) else { throw SenkoAccountError.http(status) }
        return data
    }
    /// App Attest proof bound to a one-time server challenge, as a JSON request body.
    /// Older backends, simulators and unsupported devices return nil; the backend
    /// decides whether an unattested device is still allowed.
    static func deviceAttestation() async -> Data? {
        let service = DCAppAttestService.shared
        guard service.isSupported,
              let data = try? await guestRequest(path: "v1/auth/guest/challenge"),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              body["enabled"] as? Bool == true,
              let challenge = body["challenge"] as? String else { return nil }
        do {
            // A fresh key per proof: App Attest keys can be attested only once.
            let keyID = try await service.generateKey()
            let clientDataHash = Data(SHA256.hash(data: Data(challenge.utf8)))
            let object = try await service.attestKey(keyID, clientDataHash: clientDataHash)
            return try JSONSerialization.data(withJSONObject: ["attestation": [
                "platform": "ios", "challenge": challenge, "key_id": keyID,
                "attestation": object.base64EncodedString(),
            ]])
        } catch { return nil }
    }
    static func guestToken(refreshing token: String? = nil, attest: Bool = true) async throws -> SenkoTokenResponse {
        let proof = attest ? await deviceAttestation() : nil
        let data = try await guestRequest(path: token == nil ? "v1/auth/guest" : "v1/auth/guest/refresh", token: token, body: proof)
        let result = try decode(SenkoTokenResponse.self, data: data)
        guard !result.accessToken.isEmpty, result.expiresIn > 0, result.tokenType.lowercased() == "bearer" else {
            throw SenkoAccountError.invalidResponse
        }
        return result
    }
    static func exchange(endpoint: URL, fields: [String: String]) async throws -> SenkoTokenResponse {
        guard endpoint.scheme == "https" else { throw SenkoAccountError.unavailable }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = fields.sorted { $0.key < $1.key }.map {
            "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 400 || status == 401 { throw SenkoAccountError.signInRequired }
        guard (200..<300).contains(status) else { throw SenkoAccountError.http(status) }
        let token = try decode(SenkoTokenResponse.self, data: data)
        guard !token.accessToken.isEmpty, token.expiresIn > 0, token.tokenType.lowercased() == "bearer" else {
            throw SenkoAccountError.invalidResponse
        }
        return token
    }
}
struct SenkoTokenResponse: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Double
    let tokenType: String
    let attested: Bool?
}
struct SenkoStoredSession: Codable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let expiresAt: Date
    let backend: URL
    let tokenEndpoint: URL
    let clientID: String
    var mode: String? = nil
    /// Guest sessions verified by App Attest; nil for sessions created by older versions.
    var attested: Bool? = nil
    /// A local name for this sign-in, kept across token refreshes; no token or server id.
    var identity: String? = nil
    var isGuest: Bool { mode == "guest" }

    // Preserve access only for the verified first-party domain migrations.
    static let legacyBackends: Set<String> = [
        "https://senko-api-staging-production.up.railway.app",
        "https://api.usesenko.com",
    ]

    func forBackend(_ destination: URL) -> SenkoStoredSession? {
        if backend == destination { return self }
        guard Self.legacyBackends.contains(backend.absoluteString),
              destination.absoluteString == "https://api.senko.computer" else { return nil }
        return SenkoStoredSession(accessToken: accessToken, refreshToken: refreshToken,
            expiresAt: expiresAt, backend: destination,
            tokenEndpoint: isGuest ? destination.appendingPathComponent("v1/auth/guest/refresh") : tokenEndpoint,
            clientID: clientID, mode: mode, attested: attested, identity: identity)
    }
}

@MainActor
final class SenkoSessionStore: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SenkoSessionStore()
    @Published private(set) var isSignedIn = false
    @Published private(set) var authConfiguration: SenkoAuthConfiguration?
    @Published private(set) var usage: SenkoUsage?
    @Published private(set) var isPreparing = false
    @Published private(set) var preparationError: String?
    private var preparationTask: Task<Void, Never>?
    private var didPrepare = false
    private static let autoConnectDisabledKey = "senko.managedAutoConnectDisabled"
    var isGuest: Bool {
        authConfiguration?.isGuest == true || storedSession?.isGuest == true
    }
    private var storedSession: SenkoStoredSession? {
        guard let data = SenkoSessionKeychain.load(),
              let saved = try? JSONDecoder().decode(SenkoStoredSession.self, from: data),
              let destination = SenkoManaged.baseURL,
              let migrated = saved.forBackend(destination) else { return nil }
        if migrated.backend != saved.backend {
            try? SenkoSessionKeychain.save(JSONEncoder().encode(migrated))
        }
        return migrated
    }

    /// Differs between accounts and stays the same while one is signed in; nil when none is.
    var accountIdentifier: String? {
        guard var saved = storedSession else { return nil }
        if let identity = saved.identity { return identity }
        let identity = UUID().uuidString
        saved.identity = identity
        guard let data = try? JSONEncoder().encode(saved), (try? SenkoSessionKeychain.save(data)) != nil else { return nil }
        return identity
    }

    /// Shared by app launch and account views; never create two guest accounts.
    /// Senko as the default for new chats always reconnects: an expired session
    /// must not leave new chats pointing at a model that can never be reached.
    nonisolated static func shouldConnectGuest(retry: Bool, autoConnectDisabled: Bool, defaultGroupId: String?) -> Bool {
        retry || !autoConnectDisabled || defaultGroupId == "senko-managed-default"
    }

    func prepare(retry: Bool = false) async {
        if let preparationTask { await preparationTask.value; return }
        guard retry || !didPrepare else { return }
        didPrepare = true
        isPreparing = true
        preparationError = nil
        let preparationGeneration = generation
        let task = Task {
            defer { isPreparing = false; preparationTask = nil }
            do {
                let config: SenkoAuthConfiguration = try await SenkoAPIClient.get("v1/auth/config", authenticated: false)
                guard generation == preparationGeneration else { return }
                authConfiguration = config
                if storedSession != nil {
                    try await activate()
                    guard generation == preparationGeneration else { return }
                    isSignedIn = storedSession != nil
                } else if config.isGuest && Self.shouldConnectGuest(retry: retry,
                    autoConnectDisabled: UserDefaults.standard.bool(forKey: Self.autoConnectDisabledKey),
                    defaultGroupId: ProviderConfigStore.shared.defaultPrimaryGroupId) {
                    try await registerGuest()
                }
            } catch { preparationError = error.localizedDescription }
        }
        preparationTask = task
        await task.value
    }
    private func registerGuest() async throws {
        try await SenkoManaged.prepareBackend()
        guard let base = SenkoManaged.baseURL else { throw SenkoAccountError.unavailable }
        let currentGeneration = generation
        let result = try await SenkoAPIClient.guestToken()
        guard currentGeneration == generation else { throw SenkoAccountError.signInRequired }
        let saved = SenkoStoredSession(accessToken: result.accessToken, refreshToken: nil,
            expiresAt: Date().addingTimeInterval(result.expiresIn), backend: base,
            tokenEndpoint: base.appendingPathComponent("v1/auth/guest/refresh"), clientID: "", mode: "guest",
            attested: result.attested)
        try SenkoSessionKeychain.save(JSONEncoder().encode(saved))
        // Keep the issued session if bootstrap fails: Retry resumes the same account.
        try await activate()
        guard currentGeneration == generation else { throw SenkoAccountError.signInRequired }
        UserDefaults.standard.set(false, forKey: Self.autoConnectDisabledKey)
        isSignedIn = true
        PushRegistration.shared.refresh()
    }
    private var browser: ASWebAuthenticationSession?
    private var refreshTask: Task<SenkoStoredSession, Error>?
    private var generation = UUID()

    func accessToken(forceRefresh: Bool = false) async throws -> String {
        try await SenkoManaged.prepareBackend()
        guard let saved = storedSession else { throw SenkoAccountError.signInRequired }
        if let refreshTask {
            let waitingGeneration = generation
            let refreshed = try await refreshTask.value
            guard waitingGeneration == generation else { throw SenkoAccountError.signInRequired }
            return refreshed.accessToken
        }
        let stillValid = !forceRefresh && saved.expiresAt.timeIntervalSinceNow > 60
        if stillValid && !needsAttestationUpgrade(saved) { return saved.accessToken }
        guard saved.isGuest || saved.refreshToken != nil else { signOut(); throw SenkoAccountError.signInRequired }
        let currentGeneration = generation
        let task = Task {
            let result: SenkoTokenResponse
            if saved.isGuest {
                let attest = saved.attested != true
                if attest { UserDefaults.standard.set(Date(), forKey: Self.attestationAttemptKey) }
                result = try await SenkoAPIClient.guestToken(refreshing: saved.accessToken, attest: attest)
            } else {
                result = try await SenkoAPIClient.exchange(endpoint: saved.tokenEndpoint, fields: [
                    "grant_type": "refresh_token", "refresh_token": saved.refreshToken ?? "", "client_id": saved.clientID,
                ])
            }
            let updated = SenkoStoredSession(accessToken: result.accessToken,
                refreshToken: result.refreshToken ?? saved.refreshToken,
                expiresAt: Date().addingTimeInterval(result.expiresIn), backend: saved.backend,
                tokenEndpoint: saved.tokenEndpoint, clientID: saved.clientID, mode: saved.mode,
                attested: result.attested ?? saved.attested, identity: saved.identity)
            guard generation == currentGeneration else { throw SenkoAccountError.signInRequired }
            // Persist rotated refresh credentials inside the shared task, even if
            // the caller that initiated refresh has since cancelled its request.
            try SenkoSessionKeychain.save(JSONEncoder().encode(updated))
            return updated
        }
        refreshTask = task
        defer { if generation == currentGeneration { refreshTask = nil } }
        do {
            let updated = try await task.value
            try Task.checkCancellation()
            guard generation == currentGeneration else { throw SenkoAccountError.signInRequired }
            return updated.accessToken
        } catch {
            if case SenkoAccountError.signInRequired = error, generation == currentGeneration { signOut() }
            // An attestation upgrade is best effort while the current token is valid.
            else if stillValid, !(error is CancellationError), generation == currentGeneration { return saved.accessToken }
            throw error
        }
    }
    private static let attestationAttemptKey = "senko.guestAttestationAttempt"
    /// Guests created by older versions attest once via refresh so the backend can
    /// later require attestation without losing their account. Retried daily.
    private func needsAttestationUpgrade(_ saved: SenkoStoredSession) -> Bool {
        guard saved.isGuest, saved.attested != true, DCAppAttestService.shared.isSupported else { return false }
        let last = UserDefaults.standard.object(forKey: Self.attestationAttemptKey) as? Date
        return last.map { -$0.timeIntervalSinceNow > 86_400 } ?? true
    }
    /// Every caller is an expired or rejected session, not a user choice, so the
    /// next launch may register a guest again.
    func signOut() {
        generation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        browser?.cancel()
        browser = nil
        SenkoManagedStreams.shared.cancelAll()
        // Read before the session goes; the removal then runs on its own, so sign-out never waits.
        let leaving = storedSession.map { WebhookBackend.holding(token: $0.accessToken, base: $0.backend) }
        Task { await PushRegistration.shared.signedOut(using: leaving) }
        SenkoSessionKeychain.clear()
        SenkoPurchases.shared.accountChanged()
        SenkoTypeSafe.shared.reset()
        UserDefaults.standard.removeObject(forKey: MCPStore.connectedAppsKey)
        UserDefaults.standard.removeObject(forKey: MCPStore.webToolsKey)
        // What Home kept of the account's published apps goes with the account.
        PublishedAppsHomeStore.shared.accountChanged()
        ChatDirectoryStore.shared.reset()
        isSignedIn = false
        usage = nil
        // Preserve chats, model IDs, custom providers and their credentials.
        ProviderConfigStore.shared.objectWillChange.send()
    }
    func signIn() async throws {
        guard let config = authConfiguration, config.isUsable,
              let authorization = config.authorizationEndpoint, let endpoint = config.tokenEndpoint,
              let clientID = config.clientIds?["ios"], let base = SenkoManaged.baseURL else {
            throw SenkoAccountError.unavailable
        }
        let currentGeneration = generation
        let verifier = try randomString()
        let state = try randomString()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        guard var components = URLComponents(url: authorization, resolvingAgainstBaseURL: false) else {
            throw SenkoAccountError.invalidResponse
        }
        components.queryItems = (components.queryItems ?? []) + [
            URLQueryItem(name: "client_id", value: clientID), URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: SenkoManaged.redirectURI),
            URLQueryItem(name: "scope", value: (config.scopes ?? ["openid", "profile", "email", "offline_access"]).joined(separator: " ")),
            URLQueryItem(name: "state", value: state), URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let url = components.url else { throw SenkoAccountError.invalidResponse }
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "senko") { url, error in
                if let error { continuation.resume(throwing: error) }
                else if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: SenkoAccountError.invalidResponse) }
            }
            session.presentationContextProvider = self
            browser = session
            if !session.start() { continuation.resume(throwing: SenkoAccountError.unavailable) }
        }
        browser = nil
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard callback.scheme == "senko", callback.host == "auth", callback.path == "/callback",
              items.filter({ $0.name == "state" }).count == 1,
              items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw SenkoAccountError.invalidResponse
        }
        let result = try await SenkoAPIClient.exchange(endpoint: endpoint, fields: [
            "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
            "redirect_uri": SenkoManaged.redirectURI, "client_id": clientID,
        ])
        guard generation == currentGeneration else { throw SenkoAccountError.signInRequired }
        let session = SenkoStoredSession(accessToken: result.accessToken, refreshToken: result.refreshToken,
            expiresAt: Date().addingTimeInterval(result.expiresIn), backend: base, tokenEndpoint: endpoint, clientID: clientID)
        try SenkoSessionKeychain.save(JSONEncoder().encode(session))
        // A signed-in account takes the place of whatever session was there before.
        SenkoPurchases.shared.accountChanged()
        PublishedAppsHomeStore.shared.accountChanged()
        ChatDirectoryStore.shared.reset()
        do {
            let account: SenkoAccount = try await SenkoAPIClient.get("v1/me")
            guard account.status == "active" else { throw SenkoAccountError.accessPending }
            try await activate()
            guard generation == currentGeneration else { throw SenkoAccountError.signInRequired }
            isSignedIn = true
            PushRegistration.shared.refresh()
        } catch { if generation == currentGeneration { signOut() }; throw error }
    }
    func activate() async throws {
        let currentGeneration = generation
        let config: SenkoBootstrap = try await SenkoAPIClient.get("v1/bootstrap")
        guard config.schemaVersion == 1, config.models.contains(where: { $0.id == config.defaultModel }) else {
            throw SenkoAccountError.invalidResponse
        }
        guard generation == currentGeneration else { throw SenkoAccountError.signInRequired }
        ProviderConfigStore.shared.installManagedConfiguration(config)
        let webTools = config.capabilities.webSearch || config.capabilities.webRead
        let managedToolsNote = webTools ? "Paid data and media included with Senko: places, prices, travel, social, news, people and company data, video and music. Use discover, inspect, run. Only in chats using Senko."
            : "Read connected apps on request in Senko chats."
        let mcp = MCPStore.shared
        mcp.load()
        if webTools || config.capabilities.connectedApps == true {
            if !mcp.servers.contains(where: { $0.id == "senko-web" }) {
                var server = MCPServerConfig(id: "senko-web", enabled: true)
                server.note = managedToolsNote
                server.command = "python3"
                server.args = [MCPServerConfig.managedScript]
                mcp.add(server)
            } else if var server = mcp.servers.first(where: { $0.id == "senko-web" }),
                      server.note != managedToolsNote {
                server.note = managedToolsNote
                mcp.update(server)
            }
        } else if mcp.servers.contains(where: { $0.id == "senko-web" }) {
            mcp.delete(id: "senko-web")
        }
        UserDefaults.standard.set(webTools, forKey: MCPStore.webToolsKey)
        UserDefaults.standard.set(config.capabilities.connectedApps == true, forKey: MCPStore.connectedAppsKey)
        let typeSafe = config.capabilities.typesafe == true
        SenkoTypeSafe.shared.setAvailable(typeSafe)
        if typeSafe {
            SkillStore.shared.installSenkoManagedSkill(path: "integrations/typesafe-ai/SKILL.md")
        } else {
            SkillStore.shared.removeSenkoManagedSkill("typesafe-ai")
        }
        let updatedUsage: SenkoUsage? = try? await SenkoAPIClient.get("v1/usage")
        guard generation == currentGeneration else { return }
        usage = updatedUsage
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
    private func randomString() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw SenkoAccountError.invalidResponse
        }
        return Data(bytes).base64URLEncoded
    }
}
private extension Data {
    var base64URLEncoded: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Senko leads; personal provider accounts remain an explicit secondary choice.
struct SenkoAIConnectionView: View {
    let onProviders: () -> Void
    @ObservedObject private var session = SenkoSessionStore.shared
    @ObservedObject private var providers = ProviderConfigStore.shared
    @State private var showDefaultModel = false
    @State private var busy = false
    @State private var errorMessage: String?

    private var usesSenko: Bool {
        session.isSignedIn && providers.defaultPrimaryGroupId == "senko-managed-default"
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: SenkoSpace.s16) {
                    HStack(spacing: SenkoSpace.s14) {
                        SenkoMark.image(size: .hero).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                            Text("Senko").senkoType(.title)
                            Text("Recommended").senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ember)
                        }
                    }
                    Text("Your phone assistant.\nWithout the setup.").senkoType(.title)
                    benefit("No keys or servers to manage", icon: "key")
                    benefit("Built around your phone’s tools", icon: "iphone")
                    benefit("Works within your device permissions", icon: "checkmark.shield")
                }
                .padding(.vertical, SenkoSpace.s12)
            }.listRowBackground(Color.clear)

            Section("Cloud AI privacy") {
                NavigationLink("About your data") { AIDataSharingView() }
                Link("Privacy policy", destination: URL(string: "https://senko.computer/policy")!)
            }.listRowBackground(SenkoColor.surface)

            Section("Your connection") {
                if session.isPreparing || busy {
                    HStack(spacing: SenkoSpace.s12) {
                        SenkoSpinner()
                        Text("Connecting…")
                    }.frame(minHeight: SenkoControl.hitArea)
                } else {
                    let active = usesSenko && session.isSignedIn
                    Label(usesSenko ? "Senko is the default for new chats." : session.isSignedIn ? "Connected on this device." : "Get started without an API key.",
                          systemImage: active ? "checkmark.circle.fill" : session.isSignedIn ? "checkmark.circle" : "circle")
                        .senkoType(.body).foregroundStyle(active ? SenkoColor.ink : SenkoColor.secondary)
                }
                if let error = errorMessage ?? session.preparationError {
                    Text(error).senkoType(.body).foregroundStyle(SenkoColor.error)
                }
                // Once Senko is in use the status row above says so; a faded, disabled "Using Senko"
                // button read poorly (pale text on pale copper), so the button only shows when it acts.
                let failed = errorMessage != nil || session.preparationError != nil
                if failed || !usesSenko {
                    Button(action: useSenko) {
                        Label(failed ? "Retry connection" : "Use Senko", systemImage: failed ? "arrow.clockwise" : "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.senko(.primary))
                    .disabled(busy || session.isPreparing)
                }
            }.listRowBackground(SenkoColor.surface)

            Section {
                Button { showDefaultModel = true } label: {
                    HStack {
                        Text("Default model").foregroundStyle(SenkoColor.ink)
                        Spacer()
                        let label = ModelPickerSelection.defaultDisplayName(
                            defaultGroupId: providers.defaultPrimaryGroupId,
                            groups: providers.modelGroups,
                            entryName: { providers.entry(for: $0)?.model.displayName }
                        )
                        Text(label ?? AppLocalized("Choose"))
                            .foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    }.frame(minHeight: SenkoControl.hitArea)
                }
            } footer: { Text("Used for new chats. Change models in chat whenever you need.") }.listRowBackground(SenkoColor.surface)
            Section {
                Button(action: onProviders) {
                    HStack(spacing: SenkoSpace.s14) {
                        SenkoRowGlyph("slider.horizontal.3").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                            Text("Custom providers").foregroundStyle(SenkoColor.ink)
                            Text("Use your own AI connection").senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.small, weight: .semibold)
                            .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                    }.padding(.vertical, SenkoSpace.s4)
                }
            } header: { Text("Other models") } footer: {
                Text("Optional. Connect your own account or API key, then choose a model in chat.")
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome()
        .senkoNavigationTitle(Text("AI connection"))
        .sheet(isPresented: $showDefaultModel) {
            NavigationStack { SenkoDefaultModelPicker() }
        }
        .task { await session.prepare() }

    }

    private func benefit(_ text: String, icon: String) -> some View {
        HStack(spacing: SenkoSpace.s12) {
            SenkoRowGlyph(icon, width: .large).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            Text(text).senkoType(.body)
        }
    }

    private func useSenko() {
        busy = true
        errorMessage = nil
        Task {
            defer { busy = false }
            do {
                if session.authConfiguration?.isGuest == false && !session.isSignedIn {
                    try await session.signIn()
                } else { await session.prepare(retry: true) }
                guard session.isSignedIn, session.preparationError == nil else { return }
                providers.defaultPrimaryGroupId = "senko-managed-default"
            } catch ASWebAuthenticationSessionError.canceledLogin { }
            catch { errorMessage = error.localizedDescription }
        }
    }
}


/// A fixed-purpose first-party transport; never accepts URLs, headers, or vendor keys from a model.
enum SenkoManagedMedia {
    static let imageParameterHint = """
    Senko Images only generates or edits pictures; it cannot describe, read, or
    analyse an image. Senko Images: use n=1; size=1024x1024, 1536x1024, 1024x1536, or auto;
    quality=low, medium, high, or auto. Put image settings under generation_config.
    For edits, attach the reference image in the user message. Custom endpoints,
    headers, and arbitrary provider parameters are not supported. Follow the error
    above; changing image settings will not resolve access or service errors.
    """

    static func responseError(status: Int, body: Data) -> Error {
        // Only the fixed Senko endpoint supplies this sanitized error envelope.
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let error = json["error"] as? [String: Any],
           error["type"] as? String == "senko_error",
           let code = error["code"] as? String, !code.isEmpty,
           let message = error["message"] as? String, !message.isEmpty {
            return LLMError.providerError(message: "[\(code)] \(message)")
        }
        return SenkoAccountError.http(status)
    }

    static func request(_ path: String, body: [String: Any]) async throws -> Data {
        try await AIDataSharingConsent.require()
        try await SenkoManaged.prepareBackend()
        guard ["v1/images/generations", "v1/images/edits", "v1/audio/speech"].contains(path),
              let base = SenkoManaged.baseURL else { throw SenkoAccountError.unavailable }
        let payload = try JSONSerialization.data(withJSONObject: body)
        for attempt in 0...1 {
            var request = URLRequest(url: base.appendingPathComponent(path))
            request.httpMethod = "POST"
            request.timeoutInterval = 600
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // A 401 is rejected before any media is reserved, so the retry may use a new key.
            request.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
            let token = try await SenkoSessionStore.shared.accessToken(forceRefresh: attempt == 1)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.httpBody = payload
            let session = SenkoManagedStreams.shared.makeSession()
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 {
                if attempt == 0 { continue }
                throw SenkoAccountError.signInRequired
            }
            SenkoAllowanceNotice.report(status: status, body: data)
            guard (200..<300).contains(status) else { throw responseError(status: status, body: data) }
            return data
        }
        throw SenkoAccountError.signInRequired
    }
}

final class SenkoManagedVoiceProvider: VoiceProvider {
    init() { super.init(providerId: SenkoManaged.instanceID, baseURL: "", apiKey: nil) }
    override var supportsVoiceInput: Bool { false }
    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        try await SenkoManagedMedia.request("v1/audio/speech", body: ["model": "senko-voice", "input": request.input, "voice": "default"])
    }
}


struct SenkoBillingAccount: Codable {
    let accountId: String?
    let entitlementSource: String?
    let accessActive: Bool?
    let subscriptionActive: Bool
    let subscriptionRequired: Bool
    let planId: String?
    let windows: SenkoUsageWindows?
    var refillRemainingTokens: Int? = nil
    var planTitle: String {
        if subscriptionActive || (entitlementSource == "development" && accessActive == true) { return planId?.replacingOccurrences(of: "_", with: " ").capitalized ?? String(localized: "Senko subscription") }
        return subscriptionRequired ? String(localized: "No active subscription") : String(localized: "Senko access")
    }
}

extension SenkoAPIClient {
    static func restorePurchase(_ proof: String) async throws -> SenkoBillingAccount {
        try await SenkoManaged.prepareBackend()
        guard let base = SenkoManaged.baseURL else { throw SenkoAccountError.unavailable }
        var request = URLRequest(url: base.appendingPathComponent("v1/billing/restore"))
        request.httpMethod = "POST"
        request.timeoutInterval = 75
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(try await SenkoSessionStore.shared.accessToken())", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["store": "apple", "proof": proof])
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw SenkoAccountError.http(status) }
        return try decode(SenkoBillingAccount.self, data: data)
    }
}

struct SenkoSettingsPlanCard: View {
    @State private var account: SenkoBillingAccount?
    @State private var loading = true
    @State private var restoring = false
    @State private var showPlans = false
    @State private var showTokenPacks = false
    @State private var message: String?
    @State private var loadError: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s12) {
            // At the accessibility sizes the mark sits above the text, so the title has the card's full width and wraps
            // by word ("subscription" whole), as the Settings rows do.
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: SenkoSpace.s12))
                : AnyLayout(HStackLayout(alignment: .top, spacing: SenkoSpace.s12))
            header {
                if typeSize.isAccessibilitySize {
                    SenkoMark.image(size: .display).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: SenkoSpace.s6) {
                    Text("YOUR PLAN").senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ember)
                    Text(account?.planTitle ?? (loading ? "Checking your plan…" : "Senko"))
                        .senkoType(.title).fixedSize(horizontal: false, vertical: true)
                    Text(account?.subscriptionActive == true ? "Your subscription, across restored devices." : "Phone tasks, images and natural voice.")
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: 0)
                    SenkoMark.image(size: .display).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                }
            }
            if account?.accessActive == true, let windows = account?.windows { SenkoUsageBars(windows: windows) }
            Button { showPlans = true } label: {
                Label(account?.planId != nil ? "View plans" : "Find your plan", systemImage: "arrow.forward")
            }.buttonStyle(.senko(.primary, arrangement: .forward))
            if let remaining = account?.refillRemainingTokens, remaining > 0 {
                Text("Extra chat balance: \(remaining.formatted()) tokens")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
            // Side by side only when both labels fit whole on one line; stacked at the accessibility sizes, where
            // each label may wrap at the card's width.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: SenkoSpace.s8) { topUpAction; restoreAction }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: SenkoSpace.s8) { topUpAction.fixedSize(); restoreAction.fixedSize() }
                    VStack(alignment: .leading, spacing: SenkoSpace.s8) { topUpAction; restoreAction }
                }
            }
            if loadError != nil {
                Button { Task { await refresh() } } label: { Label("Retry", systemImage: "arrow.clockwise") }
                    .buttonStyle(.senko(.secondary))
            }
            if let loadError { Text(loadError).senkoType(.footnote).foregroundStyle(SenkoColor.secondary) }
        }
        .padding(SenkoSpace.s18).background { SenkoLinework().opacity(0.45) }
        .senkoCard(large: true)
        .sheet(isPresented: $showPlans, onDismiss: { Task { await refresh() } }) { SenkoSubscriptionSheet() }
        .sheet(isPresented: $showTokenPacks, onDismiss: { Task { await refresh() } }) { SenkoSubscriptionSheet(tokenPacks: true) }
        .alert("Restore purchases", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
        .task {
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }
        .onChange(of: scenePhase) { phase in if phase == .active && !restoring { Task { await refresh() } } }
    }
    private var topUpAction: some View {
        // The card sits in Settings' list, where a bare Label takes the list row's look (the icon in a wide column, the
        // title free to wrap); `SenkoActionLabelStyle` is set outside the button, so the action style's loading label
        // still applies inside it.
        Button { showTokenPacks = true } label: { Label("Top up", systemImage: "plus") }
            .buttonStyle(.senko(.secondary))
            .labelStyle(SenkoActionLabelStyle())
    }
    private var restoreAction: some View {
        Button { Task { await restore() } } label: {
            Label(restoring ? "Restoring…" : "Restore purchases", systemImage: "arrow.clockwise")
        }.buttonStyle(.senko(.secondary))
            .labelStyle(SenkoActionLabelStyle())
            .disabled(loading || SenkoPurchases.shared.processing)
            .senkoLoading(restoring)
    }
    @MainActor private func refresh() async {
        loading = true
        defer { loading = false }
        do { account = try await SenkoAPIClient.get("v1/billing/account"); loadError = nil }
        catch { account = nil; loadError = "Plan details are unavailable. Please try again later." }
    }
    @MainActor private func restore() async {
        guard !restoring else { return }
        restoring = true
        defer { restoring = false }
        await SenkoPurchases.shared.restore()
        account = SenkoPurchases.shared.account
        message = SenkoPurchases.shared.message
        await refresh()
    }
}

struct SenkoPlanOffer: Decodable, Identifiable {
    let id: String
    let name: String
    let priceCents: Int
    let tokens: Int
    let images: Int?
    let speechCharacters: Int?
    let featured: Bool?
    var price: String { (Double(priceCents) / 100).formatted(.currency(code: "USD")) }
    var refillName: String {
        switch id {
        case "tokens_100k": String(localized: "Small refill")
        case "tokens_500k": String(localized: "Medium refill")
        case "tokens_1m": String(localized: "Large refill")
        default: String(localized: "Chat refill")
        }
    }
    var usageDescription: String {
        switch id {
        case "plus": String(localized: "For everyday phone tasks")
        case "pro": String(localized: "More room for tasks and projects")
        case "max": String(localized: "Our highest usage allowance")
        default: String(localized: "More room to use Senko")
        }
    }
}

struct SenkoPricingCatalog: Decodable {
    let plans: [SenkoPlanOffer]
    let tokenPacks: [SenkoPlanOffer]
    static var preview: SenkoPricingCatalog {
        // Generated from a validated checked-in seed; never represents purchasable products.
        try! SenkoAPIClient.decode(Self.self, data: Data(previewJSON.utf8))
    }
    // BEGIN GENERATED PRICING PREVIEW
    static let previewJSON = #"{"currency":"USD","status":"proposal","period":"month","plans":[{"id":"plus","name":"Plus","price_cents":1699,"tokens":750000,"images":10,"speech_characters":10000,"featured":false},{"id":"pro","name":"Pro","price_cents":9699,"tokens":4500000,"images":60,"speech_characters":60000,"featured":true},{"id":"max","name":"Max","price_cents":19699,"tokens":9000000,"images":120,"speech_characters":120000,"featured":false}],"token_packs":[{"id":"tokens_100k","name":"100k tokens","price_cents":199,"tokens":100000},{"id":"tokens_500k","name":"500k tokens","price_cents":699,"tokens":500000},{"id":"tokens_1m","name":"1M tokens","price_cents":1199,"tokens":1000000}]}"#
    // END GENERATED PRICING PREVIEW
}


/// TypeSafe SDK settings (`TYPESAFE_BASE_URL`, `TYPESAFE_API_KEY`) for sandbox
/// commands in chats using Senko. The key is minted by the backend and can only
/// spend this account's TypeSafe allowance; the session bearer never enters the shell.
@MainActor
final class SenkoTypeSafe {
    static let shared = SenkoTypeSafe()
    static let availableKey = "senko.typesafeAvailable"
    private struct Key: Decodable { let apiKey: String; let expiresAt: String }
    private var cached: (value: String, expires: Date, backend: URL)?
    private var pending: Task<String, Error>?
    private var generation = UUID()

    func setAvailable(_ available: Bool) {
        UserDefaults.standard.set(available, forKey: Self.availableKey)
        if !available { reset() }
    }

    func reset() {
        generation = UUID()
        cached = nil
        pending?.cancel()
        pending = nil
    }

    /// Failures return no variables so ordinary commands are never blocked.
    func environment(sessionId: String) async -> [String: String] {
        guard UserDefaults.standard.bool(forKey: Self.availableKey),
              ProviderConfigStore.shared.usesSenko(sessionId: sessionId) else { return [:] }
        do {
            try await SenkoManaged.prepareBackend()
            guard let base = SenkoManaged.baseURL else { return [:] }
            let key = try await key(backend: base)
            return [
                "TYPESAFE_BASE_URL": base.appendingPathComponent("v1/typesafe").absoluteString,
                "TYPESAFE_API_KEY": key,
            ]
        } catch {
            return [:]
        }
    }

    private func key(backend: URL) async throws -> String {
        if let cached, cached.backend == backend, cached.expires.timeIntervalSinceNow > 3600 {
            return cached.value
        }
        if let pending { return try await pending.value }
        let currentGeneration = generation
        let task = Task { @MainActor () throws -> String in
            let minted: Key = try await SenkoAPIClient.post("v1/typesafe/token")
            guard let expires = ISO8601DateFormatter.senkoTypeSafe.date(from: minted.expiresAt) else {
                throw SenkoAccountError.invalidResponse
            }
            if self.generation == currentGeneration {
                self.cached = (minted.apiKey, expires, backend)
            }
            return minted.apiKey
        }
        pending = task
        defer { if generation == currentGeneration { pending = nil } }
        return try await task.value
    }
}

private extension ISO8601DateFormatter {
    static let senkoTypeSafe: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
