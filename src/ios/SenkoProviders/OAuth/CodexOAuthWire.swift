import Foundation

enum CodexOAuthWire {
    static let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"
    static let redirectURI = "http://localhost:1455/auth/callback"
    static let scopes = "openid profile email offline_access"

    static func authorizeURL(challenge: String, state: String) -> URL {
        let fields = [
            ("response_type", "code"), ("client_id", clientID),
            ("redirect_uri", redirectURI), ("scope", scopes),
            ("code_challenge", challenge), ("code_challenge_method", "S256"),
            ("state", state), ("id_token_add_organizations", "true"),
            ("codex_cli_simplified_flow", "true"), ("originator", "codex_cli_rs")
        ]
        var components = URLComponents()
        components.scheme = "https"
        components.host = "auth.openai.com"
        components.path = "/oauth/authorize"
        components.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components.url!
    }

    static func codeBody(code: String, verifier: String) -> [String: String] {
        var fields = grant("authorization_code")
        fields["code"] = code
        fields["code_verifier"] = verifier
        fields["redirect_uri"] = redirectURI
        return fields
    }

    static func refreshBody(_ token: String) -> [String: String] {
        var fields = grant("refresh_token")
        fields["refresh_token"] = token
        fields["scope"] = scopes
        return fields
    }

    static func requestToken(body: [String: String]) async throws -> CodexTokenStorage {
        let endpoint = URL(string: "https://auth.openai.com/oauth/token")!
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response = try await URLSession.shared.data(for: request, delegate: ProviderRedirectPolicy.shared)
        guard let http = response.1 as? HTTPURLResponse else { throw LLMError.unknown(underlying: nil) }
        guard (200..<300).contains(http.statusCode) else {
            let detail = OAuthRefreshErrorClassifier.displayedErrorMessage(
                status: http.statusCode, body: String(decoding: response.0.prefix(ProviderErrorText.readLimit), as: UTF8.self))
            let template = NSLocalizedString("ChatGPT could not complete the token request: %@", comment: "")
            throw LLMError.providerError(message: String(format: template, detail))
        }
        return try parse(response.0)
    }

    static func parse(_ data: Data, now: Date = Date()) throws -> CodexTokenStorage {
        let value = try JSONSerialization.jsonObject(with: data)
        guard let fields = value as? [String: Any], let access = fields["access_token"] as? String else {
            let explanation = NSLocalizedString("ChatGPT returned no access token.", comment: "")
            let error = NSError(domain: "Senko.CodexOAuth", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: explanation])
            throw LLMError.decodingError(underlying: error)
        }
        let identity = fields["id_token"] as? String
        let claims = identity.flatMap(decodeJWTPayload)
        let duration = fields["expires_in"] as? Double
        return CodexTokenStorage(
            accessToken: access,
            refreshToken: fields["refresh_token"] as? String,
            idToken: identity,
            expireDate: duration.map { now.addingTimeInterval($0) },
            lastRefresh: now,
            accountId: claims?["chatgpt_account_id"] as? String,
            planType: claims?["chatgpt_plan_type"] as? String
        )
    }

    static func decodeJWTPayload(_ jwt: String) -> [String: Any]? {
        let segments = jwt.split(separator: ".")
        guard segments.count >= 2 else { return nil }
        var payload = String(segments[1]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.utf8.count % 4 != 0 { payload.append("=") }
        guard let bytes = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: bytes) else { return nil }
        return object as? [String: Any]
    }

    private static func grant(_ type: String) -> [String: String] {
        ["grant_type": type, "client_id": clientID]
    }
}
