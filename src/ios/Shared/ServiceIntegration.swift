import Foundation

struct ServiceIntegration: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let summary: String
    let symbol: String
    let credentialKeys: [String]
    let tokenURL: URL
    let manageURL: URL
    let permissionsHelp: String
    let skillID: String
    let skillPath: String
    let serverURLKey: String?
    var environmentKeys: [String] { credentialKeys + (serverURLKey.map { [$0] } ?? []) }

    static var catalog: [Self] {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "integrations"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    func effectiveKey(values: [String: String]) -> String? {
        credentialKeys.first { !(values[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func cleanToken(_ input: String) throws -> String {
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.utf8.count <= 1_024,
              token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw ConnectionError("Paste a valid access token without spaces or line breaks.")
        }
        return token
    }

    struct ConnectionError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

/// Dedicated transport: no request logging, cookies, cache, or credential redirects.
final class IntegrationConnectionClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static func serverURL(_ input: String, allowHTTP: Bool) throws -> URL {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.contains(where: { $0.isWhitespace }), !clean.contains("\\"),
              let parts = URLComponents(string: clean),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              parts.port == nil || (1...65535).contains(parts.port!),
              parts.scheme == "https" || (parts.scheme == "http" && allowHTTP),
              let url = parts.url else {
            throw ServiceIntegration.ConnectionError("Enter a server address such as https://home.example.com or http://homeassistant.local:8123, without a path or login details. Enable local HTTP only if you trust the network.")
        }
        return URL(string: url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")))!
    }

    static func request(integration: ServiceIntegration, token: String, server: String = "", allowHTTP: Bool = false) throws -> URLRequest {
        let clean = try ServiceIntegration.cleanToken(token)
        let url: URL
        switch integration.id {
        case "github": url = URL(string: "https://api.github.com/user")!
        case "todoist": url = URL(string: "https://api.todoist.com/api/v1/user")!
        case "linear": url = URL(string: "https://api.linear.app/graphql")!
        case "airtable": url = URL(string: "https://api.airtable.com/v0/meta/whoami")!
        case "gitlab": url = URL(string: "https://gitlab.com/api/v4/user")!
        case "notion": url = URL(string: "https://api.notion.com/v1/users/me")!
        case "home_assistant": url = try serverURL(server, allowHTTP: allowHTTP).appendingPathComponent("api/")
        default: throw ServiceIntegration.ConnectionError("This integration is not supported yet.")
        }
        var request = URLRequest(url: url)
        if integration.id == "gitlab" {
            request.setValue(clean, forHTTPHeaderField: "PRIVATE-TOKEN")
        } else {
            request.setValue(integration.id == "linear" ? clean : "Bearer \(clean)", forHTTPHeaderField: "Authorization")
        }
        if integration.id == "linear" {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"query":"query SenkoConnection { viewer { id name } }"}"#.utf8)
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Senko", forHTTPHeaderField: "User-Agent")
        if integration.id == "github" { request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version") }
        if integration.id == "notion" { request.setValue("2026-03-11", forHTTPHeaderField: "Notion-Version") }
        return request
    }

    static func account(data: Data, status: Int, integration: ServiceIntegration) throws -> String {
        let name = integration.name
        switch status {
        case 200: break
        case 401: throw ServiceIntegration.ConnectionError("\(name) didn’t accept this token. It may have expired or been revoked.")
        case 403, 429: throw ServiceIntegration.ConnectionError("\(name) restricted this check. Check access permissions or try again after the rate limit resets.")
        case 300...399: throw ServiceIntegration.ConnectionError("This address redirects elsewhere. Use the final server address; your token was not forwarded.")
        default: throw ServiceIntegration.ConnectionError("\(name) couldn’t verify the connection. Check the address and try again.")
        }
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ServiceIntegration.ConnectionError("\(name) returned an unexpected response.")
        }
        if integration.id == "linear" {
            if let errors = body["errors"] as? [Any], !errors.isEmpty {
                throw ServiceIntegration.ConnectionError("Linear couldn’t verify this key. Check its permissions and try again. Rate limits may also apply.")
            }
            if let data = body["data"] as? [String: Any], let viewer = data["viewer"] as? [String: Any],
               let id = viewer["id"] as? String, !id.isEmpty, let name = viewer["name"] as? String, !name.isEmpty {
                return String(name.prefix(100))
            }
        }
        if integration.id == "todoist", let id = body["id"] as? String, !id.isEmpty,
           let name = body["full_name"] as? String, !name.isEmpty { return String(name.prefix(100)) }
        if integration.id == "airtable", let id = body["id"] as? String, id.hasPrefix("usr"), id.count > 3 {
            return String(id.prefix(100))
        }
        if integration.id == "gitlab", body["id"] is NSNumber,
           let username = body["username"] as? String, !username.isEmpty { return "@" + String(username.prefix(100)) }
        if integration.id == "home_assistant", body["message"] as? String == "API running." { return "Home Assistant" }
        if integration.id == "github", let login = body["login"] as? String, !login.isEmpty { return "@" + String(login.prefix(100)) }
        if integration.id == "notion", body["object"] as? String == "user", let id = body["id"] as? String, !id.isEmpty {
            return String((body["name"] as? String ?? "Notion").prefix(100))
        }
        throw ServiceIntegration.ConnectionError("\(name) returned an unexpected response.")
    }

    func check(integration: ServiceIntegration, token: String, server: String = "", allowHTTP: Bool = false) async throws -> String {
        let request = try Self.request(integration: integration, token: token, server: server, allowHTTP: allowHTTP)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw ServiceIntegration.ConnectionError("Couldn’t reach \(integration.name). Check your connection, server address, and local network permission, then try again.") }
        return try Self.account(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, integration: integration)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
