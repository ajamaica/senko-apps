import Foundation

enum OpenRouterOAuthWire {
    static func authorizeURL(challenge: String) -> URL {
        var url = URLComponents(string: "https://openrouter.ai/auth")!
        url.queryItems = [URLQueryItem(name: "callback_url", value: "http://localhost:3000/callback"),
            URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "code_challenge_method", value: "S256")]
        return url.url!
    }
    static func exchange(code: String, verifier: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/auth/keys")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://senko.computer", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("Senko App", forHTTPHeaderField: "X-Title")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["code":code, "code_verifier":verifier, "code_challenge_method":"S256"])
        let (data, response) = try await URLSession.shared.data(for: request, delegate: ProviderRedirectPolicy.shared)
        guard let http = response as? HTTPURLResponse else { throw LLMError.unknown(underlying: nil) }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(decoding: data.prefix(ProviderErrorText.readLimit), as: UTF8.self)
            let detail = ProviderErrorText.message(fromBody: body, shape: .openAI) ?? "HTTP \(http.statusCode)"
            throw LLMError.providerError(message: String(format: AppLocalized("OpenRouter could not create an API key: %@"), detail))
        }
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let key = object?["key"] as? String else {
            throw LLMError.decodingError(underlying: NSError(domain: "Senko.OpenRouterOAuth", code: 1,
                userInfo: [NSLocalizedDescriptionKey: AppLocalized("OpenRouter returned no API key.")]))
        }
        return key
    }
}
