import Foundation
import Security

/// Protocol values shared with Android and the registered public OAuth client.
enum ClaudeOAuthWire {
    static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    static let redirectURI = "http://localhost:54545/callback"
    static func authorizeURL(challenge: String, state: String) -> URL {
        var url = URLComponents(string: "https://claude.ai/oauth/authorize")!
        url.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: "org:create_api_key user:profile user:inference user:sessions:claude_code user:mcp_servers user:file_upload"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ]
        return url.url!
    }
    static func codeBody(code: String, verifier: String, state: String) -> [String: String] {
        ["grant_type": "authorization_code", "client_id": clientID, "code": code,
         "redirect_uri": redirectURI, "code_verifier": verifier, "state": state]
    }
    static func refreshBody(_ token: String) -> [String: String] {
        ["grant_type": "refresh_token", "client_id": clientID, "refresh_token": token]
    }
    static func requestToken(body: [String: String]) async throws -> ClaudeTokenStorage {
        var request = URLRequest(url: URL(string: "https://console.anthropic.com/v1/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: ProviderRedirectPolicy.shared)
        guard let http = response as? HTTPURLResponse else { throw LLMError.unknown(underlying: nil) }
        guard (200..<300).contains(http.statusCode) else {
            let detail = OAuthRefreshErrorClassifier.displayedErrorMessage(status: http.statusCode, body: String(decoding: data.prefix(ProviderErrorText.readLimit), as: UTF8.self))
            throw LLMError.providerError(message: String(format: AppLocalized("Claude could not complete the token request: %@"), detail))
        }
        return try parse(data)
    }
    static func parse(_ data: Data, now: Date = Date()) throws -> ClaudeTokenStorage {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let access = object?["access_token"] as? String else {
            throw LLMError.decodingError(underlying: NSError(domain: "Senko.ClaudeOAuth", code: 1,
                userInfo: [NSLocalizedDescriptionKey: AppLocalized("Claude returned no access token.")]))
        }
        return ClaudeTokenStorage(accessToken: access, refreshToken: object?["refresh_token"] as? String,
            expireDate: (object?["expires_in"] as? TimeInterval).map { now.addingTimeInterval($0) }, lastRefresh: now)
    }
    static func randomURLString(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw LLMError.unknown(underlying: NSError(domain: NSOSStatusErrorDomain, code: Int(status))) }
        return base64URL(Data(bytes))
    }
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
