import Foundation

enum XAIOAuthWire {
    struct Discovery: Sendable {
        let authorizationEndpoint: String
        let tokenEndpoint: String
    }

    static let clientID = "b1a00492-073a-47ea-816f-4c329264a828"
    static let redirectURI = "http://127.0.0.1:56121/callback"
    static let scopes = "openid profile email offline_access grok-cli:access api:access"

    static func trustedURL(_ value: String) throws -> URL {
        guard let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, let host = url.host?.lowercased(),
              host == "x.ai" || host.hasSuffix(".x.ai") else {
            throw addressError()
        }
        return url
    }

    static func discover() async throws -> Discovery {
        let endpoint = URL(string: "https://auth.x.ai/.well-known/openid-configuration")!
        let response = try await URLSession.shared.data(from: endpoint, delegate: ProviderRedirectPolicy.shared)
        guard let status = response.1 as? HTTPURLResponse, (200..<300).contains(status.statusCode),
              let object = try? JSONSerialization.jsonObject(with: response.0),
              let fields = object as? [String: Any],
              let authorization = fields["authorization_endpoint"] as? String,
              let token = fields["token_endpoint"] as? String else {
            throw LLMError.providerError(message: NSLocalizedString(
                "xAI sign-in services are unavailable. Please try again.", comment: ""))
        }
        _ = try trustedURL(authorization)
        _ = try trustedURL(token)
        return Discovery(authorizationEndpoint: authorization, tokenEndpoint: token)
    }

    static func authorizeURL(endpoint: String, challenge: String, state: String, nonce: String) throws -> URL {
        let address = try trustedURL(endpoint)
        guard var components = URLComponents(url: address, resolvingAgainstBaseURL: false) else {
            throw addressError()
        }
        let fields = [
            ("response_type", "code"), ("client_id", clientID), ("redirect_uri", redirectURI),
            ("scope", scopes), ("code_challenge", challenge), ("code_challenge_method", "S256"),
            ("state", state), ("nonce", nonce), ("plan", "generic"), ("referrer", "senko")
        ]
        components.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let result = components.url else { throw addressError() }
        return result
    }

    static func codeFields(code: String, verifier: String, challenge: String) -> [String: String] {
        var fields = grant("authorization_code")
        fields["code"] = code
        fields["code_verifier"] = verifier
        fields["code_challenge"] = challenge
        fields["code_challenge_method"] = "S256"
        fields["redirect_uri"] = redirectURI
        return fields
    }

    static func refreshFields(_ refresh: String) -> [String: String] {
        var fields = grant("refresh_token")
        fields["refresh_token"] = refresh
        return fields
    }

    static func form(_ fields: [String: String]) -> Data {
        let pairs = fields.keys.sorted().map { key in escape(key) + "=" + escape(fields[key]!) }
        return Data(pairs.joined(separator: "&").utf8)
    }

    static func requestToken(endpoint: String, fields: [String: String], previousRefresh: String? = nil) async throws -> XAITokenStorage {
        var request = URLRequest(url: try trustedURL(endpoint))
        request.httpMethod = "POST"
        request.httpBody = form(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let response = try await URLSession.shared.data(for: request, delegate: ProviderRedirectPolicy.shared)
        guard let http = response.1 as? HTTPURLResponse else { throw LLMError.unknown(underlying: nil) }
        if !(200..<300).contains(http.statusCode) {
            let diagnostic = OAuthRefreshErrorClassifier.displayedErrorMessage(
                status: http.statusCode, body: String(decoding: response.0.prefix(ProviderErrorText.readLimit), as: UTF8.self))
            let key = http.statusCode == 403
                ? "Check your xAI subscription and sign in again: %@"
                : "xAI could not complete the token request: %@"
            throw LLMError.providerError(message: String(format: NSLocalizedString(key, comment: ""), diagnostic))
        }
        return try parse(response.0, endpoint: endpoint, previousRefresh: previousRefresh)
    }

    static func parse(_ data: Data, endpoint: String, previousRefresh: String? = nil, now: Date = Date()) throws -> XAITokenStorage {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let values = object as? [String: Any], let access = values["access_token"] as? String else {
            let message = NSLocalizedString("xAI returned no access token.", comment: "")
            throw LLMError.decodingError(underlying: NSError(domain: "Senko.XAIOAuth", code: 1,
                                                           userInfo: [NSLocalizedDescriptionKey: message]))
        }
        let identity = values["id_token"] as? String
        let claims = identity.flatMap(CodexOAuthWire.decodeJWTPayload)
        let duration = values["expires_in"] as? Double
        return XAITokenStorage(
            accessToken: access, refreshToken: values["refresh_token"] as? String ?? previousRefresh,
            idToken: identity, expireDate: duration.map { now.addingTimeInterval($0) }, lastRefresh: now,
            tokenEndpoint: endpoint, email: claims?["email"] as? String,
            displayName: claims?["name"] as? String ?? claims?["preferred_username"] as? String,
            accountId: claims?["sub"] as? String ?? claims?["account_id"] as? String
        )
    }

    private static func grant(_ type: String) -> [String: String] {
        ["client_id": clientID, "grant_type": type]
    }

    private static func addressError() -> LLMError {
        .providerError(message: NSLocalizedString("The xAI sign-in address is not allowed.", comment: ""))
    }

    private static func escape(_ text: String) -> String {
        let allowed = Set("!$'()*,-./0123456789:;?@ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz~".utf8)
        let digits = Array("0123456789ABCDEF".utf8)
        var result: [UInt8] = []
        for byte in text.utf8 {
            if allowed.contains(byte) { result.append(byte) }
            else { result.append(contentsOf: [37, digits[Int(byte >> 4)], digits[Int(byte & 15)]]) }
        }
        return String(decoding: result, as: UTF8.self)
    }
}
