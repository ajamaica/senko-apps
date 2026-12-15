import Foundation

enum KimiOAuthWire {
    static func post(path: String, fields: [String: String]) async throws -> ([String: Any], Int) {
        var request = URLRequest(url: URL(string: KimiDeviceFlow.authHost + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form(fields)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: ProviderRedirectPolicy.shared)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (json, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    static func form(_ fields: [String: String]) -> Data {
        // Encode '+' as data, since a form decoder otherwise treats it as space.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let pairs = fields.keys.sorted().map { key in
            key.addingPercentEncoding(withAllowedCharacters: allowed)! + "=" + fields[key]!.addingPercentEncoding(withAllowedCharacters: allowed)!
        }
        return Data(pairs.joined(separator: "&").utf8)
    }
    static func failure(_ detail: String) -> LLMError {
        .providerError(message: String(format: AppLocalized("Kimi sign-in request failed: %@"), detail))
    }
}
