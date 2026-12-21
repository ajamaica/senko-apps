import AuthenticationServices
import CryptoKit
import Foundation
import Network
#if !targetEnvironment(macCatalyst)
import SafariServices
#endif
import Security
import UIKit

/// OAuth (authorization code + PKCE, static client) for HTTP MCP servers.
///
/// Secrets live in the Keychain, device-only. The guest `senko-mcp-cli`
/// reads a per-server bridge file (`mcp-servers/oauth/<server>.json`, mode
/// 0600) and refreshes tokens itself.
/// The Keychain calls MCP sign-in secrets use, as a seam for tests (the real
/// Keychain refuses some items in unit tests on the simulator).
struct MCPKeychainOperations: @unchecked Sendable {
    var copy: ([String: Any], inout AnyObject?) -> OSStatus
    var add: ([String: Any]) -> OSStatus
    var update: (_ query: [String: Any], _ changes: [String: Any]) -> OSStatus
    var delete: ([String: Any]) -> OSStatus

    static let system = Self(
        copy: { query, result in SenkoKeychain.copyMatching(query, &result) },
        add: { SenkoKeychain.add($0) },
        update: { SenkoKeychain.update($0, $1) },
        delete: { SenkoKeychain.delete($0) })
}

@MainActor
final class MCPOAuthController: NSObject {
    static let shared = MCPOAuthController()

    /// Keychain item for a server's tokens. JSON keys are a persisted contract.
    struct StoredTokens: Codable, Equatable {
        var accessToken: String
        var refreshToken: String?
        /// Unix seconds; 0 when unknown.
        var expiresAt: Double

        init(accessToken: String, refreshToken: String? = nil, expiresAt: Double = 0) {
            self.accessToken = accessToken
            self.refreshToken = refreshToken
            self.expiresAt = expiresAt
        }
    }

    enum Failure: LocalizedError {
        case missingClientId
        case invalidEndpoint
        case invalidRedirect
        case nonLoopbackRedirect
        case stateMismatch
        case provider(String)
        case cancelled
        case timedOut
        case callbackServer(String)
        case tokenExchange(Int, String)
        case noAccessToken

        var errorDescription: String? {
            switch self {
            case .missingClientId: return AppLocalized("Enter the OAuth client ID.")
            case .invalidEndpoint: return AppLocalized("The authorization and token endpoints must be http(s) URLs.")
            case .invalidRedirect: return AppLocalized("The redirect URI isn't a valid URL.")
            case .nonLoopbackRedirect:
                return AppLocalized("Web redirect URIs other than localhost aren't supported. Use \(MCPOAuthController.defaultRedirectURI).")
            case .stateMismatch: return AppLocalized("The sign-in response didn't match this request. Try again.")
            case .provider(let message): return AppLocalized("Sign-in failed: \(message)")
            case .cancelled: return AppLocalized("Sign-in was cancelled.")
            case .timedOut: return AppLocalized("Sign-in timed out.")
            case .callbackServer(let message): return AppLocalized("Couldn't wait for the sign-in callback: \(message)")
            case .tokenExchange(let status, let body): return AppLocalized("Token request failed (HTTP \(status)): \(body)")
            case .noAccessToken: return AppLocalized("The token response had no access token.")
            }
        }
    }

    nonisolated static let keychainService = "com.usesenko.app.mcp-oauth"
    /// Reserved for MCP; the other OAuth flows use different ports.
    nonisolated static let loopbackPort: UInt16 = 54546
    nonisolated static let defaultRedirectURI = "http://localhost:54546/callback"
    nonisolated static let callbackTimeout: TimeInterval = 300

    // MARK: - Keychain

    private nonisolated static func secretAccount(_ server: String) -> String { "\(server)#secret" }
    private nonisolated static func tokensAccount(_ server: String) -> String { "\(server)#tokens" }

    #if DEBUG
    /// The Keychain calls below. Settable in debug builds only, for tests.
    nonisolated(unsafe) static var keychain = MCPKeychainOperations.system
    #else
    /// The Keychain calls below: always the system's in a release build.
    nonisolated static let keychain = MCPKeychainOperations.system
    #endif

    private nonisolated static func item(_ account: String, synchronizable: Any) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: synchronizable]
    }

    /// Every MCP sign-in item: readable after the first unlock, and never
    /// restored to another device (backups and device transfer leave it out,
    /// so the user signs in again there).
    private nonisolated static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    private nonisolated static func read(_ account: String, synchronizable: Any) -> (OSStatus, Data?) {
        var query = item(account, synchronizable: synchronizable)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = keychain.copy(query, &out)
        return (status, status == errSecSuccess ? out as? Data : nil)
    }

    /// The device-only item when there is one, else one an older build stored
    /// with iCloud Keychain sync on. A synced item found here is moved to a
    /// device-only item at once (written, then the synced copy deleted), so a
    /// secret that is never rewritten stops syncing too. Only when the
    /// device-only item is known to be absent: a locked Keychain
    /// (`errSecInteractionNotAllowed`) moves and deletes nothing.
    private nonisolated static func keychainRead(_ account: String) -> Data? {
        let (deviceStatus, deviceData) = read(account, synchronizable: kCFBooleanFalse as Any)
        if let deviceData { return deviceData }
        let (_, syncedData) = read(account, synchronizable: kCFBooleanTrue as Any)
        guard let syncedData else { return nil }
        if deviceStatus == errSecItemNotFound { migrate(syncedData, account: account) }
        return syncedData
    }

    /// Moves a synced value read above to a device-only item: added only, never
    /// written over a device-only item (one that appeared meanwhile holds the
    /// newer value; a duplicate means the move is done). Then the synced copy
    /// is deleted. Any other failure, a locked Keychain included, deletes nothing.
    private nonisolated static func migrate(_ data: Data, account: String) {
        var added = item(account, synchronizable: kCFBooleanFalse as Any)
        added[kSecAttrAccessible as String] = accessibility
        added[kSecValueData as String] = data
        let status = keychain.add(added)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            AppLogger(category: "MCPOAuth").error("[MCPOAuth] Moving \(account) to this device failed: OSStatus \(status)")
            return
        }
        let removed = keychain.delete(item(account, synchronizable: kCFBooleanTrue as Any))
        if removed != errSecSuccess && removed != errSecItemNotFound {
            AppLogger(category: "MCPOAuth").error("[MCPOAuth] Removing the synced copy of \(account) failed: OSStatus \(removed)")
        }
    }

    /// Both forms, synced or not.
    private nonisolated static func keychainDelete(_ account: String) {
        _ = keychain.delete(item(account, synchronizable: kSecAttrSynchronizableAny))
    }

    /// Writes the device-only item: updated in place, or added when there is
    /// none, so a failed write never loses the value already stored. Then a
    /// synced copy an older build left is deleted, so a token refresh stops it
    /// syncing (deleting it also removes it from the user's other devices).
    /// A failed write (a locked Keychain included) deletes nothing. True on
    /// success. Nothing but the account and a status is logged.
    @discardableResult
    private nonisolated static func keychainWrite(_ data: Data, account: String) -> Bool {
        let deviceOnly = item(account, synchronizable: kCFBooleanFalse as Any)
        var status = keychain.update(deviceOnly, [kSecValueData as String: data, kSecAttrAccessible as String: accessibility])
        if status == errSecItemNotFound {
            var added = deviceOnly
            added[kSecAttrAccessible as String] = accessibility
            added[kSecValueData as String] = data
            status = keychain.add(added)
        }
        guard status == errSecSuccess else {
            AppLogger(category: "MCPOAuth").error("[MCPOAuth] Keychain write for \(account) failed: OSStatus \(status)")
            return false
        }
        let removed = keychain.delete(item(account, synchronizable: kCFBooleanTrue as Any))
        if removed != errSecSuccess && removed != errSecItemNotFound {
            AppLogger(category: "MCPOAuth").error("[MCPOAuth] Removing the synced copy of \(account) failed: OSStatus \(removed)")
        }
        return true
    }

    /// Stores the client secret, trimmed. An empty secret removes it.
    nonisolated static func setClientSecret(_ secret: String, server: String) {
        let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { keychainDelete(secretAccount(server)) } else { keychainWrite(Data(value.utf8), account: secretAccount(server)) }
    }

    nonisolated static func clientSecret(server: String) -> String? {
        keychainRead(secretAccount(server)).flatMap { String(data: $0, encoding: .utf8) }
    }

    nonisolated static func tokens(server: String) -> StoredTokens? {
        keychainRead(tokensAccount(server)).flatMap { try? JSONDecoder().decode(StoredTokens.self, from: $0) }
    }

    nonisolated static func isAuthorized(server: String) -> Bool { tokens(server: server) != nil }

    private nonisolated static func storeTokens(_ tokens: StoredTokens, server: String) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        keychainWrite(data, account: tokensAccount(server))
    }

    /// Writes tokens from a backup, then the bridge file when the server's
    /// OAuth settings are known.
    nonisolated static func restoreTokens(_ tokens: StoredTokens, server: String) {
        storeTokens(tokens, server: server)
        Task { @MainActor in
            if let oauth = MCPStore.shared.servers.first(where: { $0.id == server })?.oauth {
                refreshBridgeIfAuthorized(server: server, oauth: oauth)
            }
        }
    }

    /// Forgets the tokens and the bridge file; keeps the client secret.
    nonisolated static func signOut(server: String) {
        keychainDelete(tokensAccount(server))
        try? FileManager.default.removeItem(at: bridgeFileURL(server: server))
    }

    /// Everything for a deleted server, the client secret included.
    nonisolated static func purge(server: String) {
        signOut(server: server)
        keychainDelete(secretAccount(server))
    }

    // MARK: - Guest bridge

    nonisolated static func bridgeFileURL(server: String) -> URL {
        SenkoPaths.mcpServers.appendingPathComponent("oauth", isDirectory: true).appendingPathComponent("\(server).json")
    }

    nonisolated static func pendingSecretURL(server: String) -> URL {
        SenkoPaths.mcpServers.appendingPathComponent("oauth", isDirectory: true).appendingPathComponent("\(server).secret")
    }

    /// Moves a secret the guest CLI left in `oauth/<server>.secret` into the Keychain.
    nonisolated static func importPendingSecretIfAny(server: String) {
        let url = pendingSecretURL(server: server)
        // The guest writes this file; a link there would turn an app file into a "secret".
        guard !GuestFolderFile.isLink(url.deletingLastPathComponent()), let text = GuestFolderFile.text(at: url) else { return }
        let secret = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty { setClientSecret(secret, server: server) }
        try? FileManager.default.removeItem(at: url)
    }

    /// Rewrites the bridge file from the Keychain when the server is signed in.
    static func refreshBridgeIfAuthorized(server: String, oauth: MCPOAuthConfig) {
        guard let tokens = tokens(server: server) else { return }
        writeBridge(server: server, oauth: oauth, tokens: tokens)
    }

    private static func writeBridge(server: String, oauth: MCPOAuthConfig, tokens: StoredTokens) {
        var bridge: [String: Any] = [
            "access_token": tokens.accessToken,
            "expires_at": MCPServerCodec.exactInt(tokens.expiresAt.rounded(.down)) ?? 0,
            "token_endpoint": oauth.tokenEndpoint,
            "client_id": oauth.clientId,
        ]
        if let refresh = tokens.refreshToken { bridge["refresh_token"] = refresh }
        if let secret = clientSecret(server: server), !secret.isEmpty { bridge["client_secret"] = secret }
        if let url = MCPStore.shared.servers.first(where: { $0.id == server })?.url,
           let resource = canonicalResourceURI(url) {
            bridge["resource"] = resource
        }
        let file = bridgeFileURL(server: server)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !GuestFolderFile.isLink(file.deletingLastPathComponent()) else { throw POSIXError(.ELOOP) }
            let data = try JSONSerialization.data(withJSONObject: bridge, options: [.sortedKeys, .withoutEscapingSlashes])
            // In the guest's mcp-servers folder: a link at the name is replaced, never written through.
            try GuestFolderFile.write(data, to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            AppLogger(category: "MCPOAuth").warning("[MCPOAuth] bridge write failed for \(server): \(error.localizedDescription)")
        }
    }

    /// RFC 8707 resource: the server URL without fragment or trailing slashes;
    /// nil unless it has a scheme and a host.
    nonisolated static func canonicalResourceURI(_ raw: String) -> String? {
        guard var parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme, !scheme.isEmpty, let host = parts.host, !host.isEmpty else { return nil }
        parts.fragment = nil
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        parts.percentEncodedPath = path
        return parts.string
    }

    // MARK: - Authorization

    private var activeSession: ASWebAuthenticationSession?
    #if !targetEnvironment(macCatalyst)
    private var activeSafari: SFSafariViewController?
    #endif
    private var loopback: LoopbackCallbackServer?

    /// Signs in: browser consent, callback, token exchange, then the tokens
    /// are stored and the bridge file written.
    func authorize(server: String, oauth: MCPOAuthConfig) async throws {
        let clientId = oauth.clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientId.isEmpty else { throw Failure.missingClientId }
        guard let authURL = URLComponents(string: oauth.authorizationEndpoint), Self.isWeb(authURL.scheme),
              let tokenURL = URL(string: oauth.tokenEndpoint), Self.isWeb(tokenURL.scheme) else { throw Failure.invalidEndpoint }
        let redirectText = (oauth.redirectURI?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? Self.defaultRedirectURI
        guard let redirect = URL(string: redirectText), let redirectScheme = redirect.scheme?.lowercased() else {
            throw Failure.invalidRedirect
        }

        let verifier = Self.randomUnreserved(64)
        let state = Self.randomUnreserved(24)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        let resource = MCPStore.shared.servers.first { $0.id == server }?.url.flatMap(Self.canonicalResourceURI)

        var request = authURL
        var items = request.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectText),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        if let resource { items.append(URLQueryItem(name: "resource", value: resource)) }
        if let scopes = oauth.scopes?.trimmingCharacters(in: .whitespacesAndNewlines), !scopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: scopes))
        }
        request.queryItems = items
        guard let consentURL = request.url else { throw Failure.invalidEndpoint }

        let callback: URL
        if Self.isWeb(redirectScheme) {
            let host = redirect.host?.lowercased() ?? ""
            guard host == "localhost" || host == "127.0.0.1" else { throw Failure.nonLoopbackRedirect }
            guard let port = UInt16(exactly: redirect.port ?? (redirectScheme == "https" ? 443 : 80)) else {
                throw Failure.invalidRedirect
            }
            callback = try await waitForLoopback(consentURL, port: port, path: redirect.path.isEmpty ? "/" : redirect.path)
        } else {
            callback = try await waitForScheme(consentURL, scheme: redirectScheme)
        }

        let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard value("state") == state else { throw Failure.stateMismatch }
        guard let code = value("code"), !code.isEmpty else {
            throw Failure.provider(value("error_description") ?? value("error") ?? "no authorization code")
        }

        var form: [(String, String)] = [
            ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirectText),
            ("client_id", clientId), ("code_verifier", verifier),
        ]
        if let secret = Self.clientSecret(server: server), !secret.isEmpty { form.append(("client_secret", secret)) }
        if let resource { form.append(("resource", resource)) }
        let tokens = try await Self.exchange(form, at: tokenURL)
        Self.storeTokens(tokens, server: server)
        Self.writeBridge(server: server, oauth: oauth, tokens: tokens)
    }

    private static func isWeb(_ scheme: String?) -> Bool {
        guard let scheme = scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    static func exchange(_ form: [(String, String)], at url: URL) async throws -> StoredTokens {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(form.map { "\(formEncoded($0.0))=\(formEncoded($0.1))" }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: ProviderRedirectPolicy.shared)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status < 400 else {
            // The endpoint's documented `error` and `error_description`, masked,
            // or the status's own name; never the raw body.
            let body = String(decoding: data.prefix(ProviderErrorText.readLimit), as: UTF8.self)
            throw Failure.tokenExchange(status, ProviderErrorText.message(fromBody: body, shape: .oauth)
                                        ?? HTTPURLResponse.localizedString(forStatusCode: status))
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = object["access_token"] as? String, !access.isEmpty else { throw Failure.noAccessToken }
        let lifetime = (object["expires_in"] as? NSNumber)?.doubleValue
            ?? (object["expires_in"] as? String).flatMap(Double.init) ?? 0
        return StoredTokens(accessToken: access, refreshToken: object["refresh_token"] as? String,
                            expiresAt: lifetime > 0 && lifetime.isFinite ? Date().timeIntervalSince1970 + lifetime : 0)
    }

    private static func formEncoded(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    private static func randomUnreserved(_ count: Int) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var bytes = [UInt8](repeating: 0, count: count)
        if SecRandomCopyBytes(kSecRandomDefault, count, &bytes) != errSecSuccess {
            bytes = (0..<count).map { _ in UInt8.random(in: .min ... .max) }
        }
        return String(bytes.map { alphabet[Int($0) % alphabet.count] })
    }

    // MARK: Custom-scheme redirect

    private func waitForScheme(_ url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { [weak self] callback, error in
                Task { @MainActor in self?.activeSession = nil }
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: Failure.cancelled)
                } else {
                    continuation.resume(throwing: error ?? Failure.cancelled)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            activeSession = session
            if !session.start() {
                activeSession = nil
                continuation.resume(throwing: Failure.cancelled)
            }
        }
    }

    // MARK: Loopback redirect

    private func waitForLoopback(_ url: URL, port: UInt16, path: String) async throws -> URL {
        loopback?.stop()
        let server = LoopbackCallbackServer(port: port, path: path)
        loopback = server
        defer {
            server.stop()
            if loopback === server { loopback = nil }
        }
        try await server.start()

        #if targetEnvironment(macCatalyst)
        _ = await UIApplication.shared.open(url)
        #else
        let safari = SFSafariViewController(url: url)
        safari.delegate = self
        activeSafari = safari
        Self.topViewController()?.present(safari, animated: true)
        defer {
            if activeSafari === safari {
                safari.dismiss(animated: true)
                activeSafari = nil
            }
        }
        #endif

        let timeout = Task { @MainActor [weak server] in
            try? await Task.sleep(nanoseconds: UInt64(Self.callbackTimeout * 1_000_000_000))
            server?.fail(Failure.timedOut)
        }
        defer { timeout.cancel() }
        return try await server.callback()
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

extension MCPOAuthController: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let key = scenes.flatMap(\.windows).first(where: { $0.isKeyWindow }) { return key }
            if let window = scenes.first?.windows.first { return window }
            // Sign-in starts from the settings screen, so a scene is always connected.
            guard let scene = scenes.first else { preconditionFailure("MCP sign-in has no window scene to present in") }
            return ASPresentationAnchor(windowScene: scene)
        }
    }
}

#if !targetEnvironment(macCatalyst)
extension MCPOAuthController: SFSafariViewControllerDelegate {
    /// Closing the in-app browser cancels a loopback sign-in.
    nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        MainActor.assumeIsolated {
            if activeSafari === controller { activeSafari = nil }
            loopback?.fail(Failure.cancelled)
        }
    }
}
#endif

private extension Data {
    var base64URLEncoded: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// A one-shot HTTP listener on the loopback interface that takes the OAuth
/// redirect, answers with a short page and hands the URL back.
@MainActor
private final class LoopbackCallbackServer {
    private let port: UInt16
    private let path: String
    private var listener: NWListener?
    private var waiter: CheckedContinuation<URL, Error>?
    private var outcome: Result<URL, Error>?

    init(port: UInt16, path: String) {
        self.port = port
        self.path = path
    }

    func start() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw MCPOAuthController.Failure.callbackServer("invalid port \(port)")
        }
        let listener: NWListener
        do { listener = try NWListener(using: parameters, on: nwPort) } catch {
            throw MCPOAuthController.Failure.callbackServer(error.localizedDescription)
        }
        self.listener = listener
        final class Once: @unchecked Sendable { var done = false }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            let once = Once()
            listener.stateUpdateHandler = { state in
                Task { @MainActor in
                    guard !once.done else { return }
                    switch state {
                    case .ready:
                        once.done = true
                        ready.resume()
                    case .failed(let error):
                        once.done = true
                        ready.resume(throwing: MCPOAuthController.Failure.callbackServer(error.localizedDescription))
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.handle(connection) }
            }
            listener.start(queue: .main)
        }
    }

    func callback() async throws -> URL {
        if let outcome { return try outcome.get() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func fail(_ error: Error) { finish(.failure(error)) }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func finish(_ result: Result<URL, Error>) {
        guard outcome == nil else { return }
        outcome = result
        waiter?.resume(with: result)
        waiter = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                let head = data.flatMap { String(data: $0, encoding: .utf8) }?.components(separatedBy: "\r\n").first ?? ""
                let parts = head.split(separator: " ")
                let target = parts.count >= 2 ? String(parts[1]) : ""
                let url = URL(string: "http://localhost:\(self.port)\(target)")
                let matches = url.map { $0.path == self.path || ($0.path.isEmpty && self.path == "/") } ?? false
                let page = matches
                    ? "<html><body style=\"font-family:-apple-system\"><p>Signed in. You can return to Senko.</p></body></html>"
                    : "<html><body>Not found</body></html>"
                let status = matches ? "200 OK" : "404 Not Found"
                let reply = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if matches, let url { self.finish(.success(url)) }
            }
        }
    }
}
