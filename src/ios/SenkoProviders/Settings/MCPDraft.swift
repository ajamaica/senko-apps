import Foundation

@MainActor
struct MCPDraft {
    enum Transport: String, CaseIterable, Identifiable {
        case http = "HTTP"
        case sse = "SSE"
        case stdio = "STDIO"
        var id: String { rawValue }
    }

    enum AuthMode: String, CaseIterable, Identifiable {
        case none = "None"
        case oauthStatic = "OAuth (Client ID + Secret)"
        var id: String { rawValue }
    }

    struct KeyValue: Identifiable, Hashable {
        let id = UUID()
        var key = ""
        var value = ""
    }

    let original: MCPServerConfig?
    var name = ""
    var transport: Transport = .http
    var note = ""
    var url = ""
    var headers: [KeyValue] = []
    var command = ""
    var argsText = ""
    var env: [KeyValue] = []
    var startupTimeoutText = ""
    var authMode: AuthMode = .none
    var oauthClientId = ""
    var oauthClientSecret = ""
    var oauthAuthEndpoint = ""
    var oauthTokenEndpoint = ""
    var oauthScopes = ""
    var oauthRedirectURI = ""

    init(server: MCPServerConfig?) {
        original = server
        guard let server else { return }
        name = server.id
        note = server.note ?? ""
        let localCommand = server.command ?? ""
        let remoteAddress = server.url ?? ""
        if remoteAddress.isEmpty && !localCommand.isEmpty {
            transport = .stdio
            command = localCommand
            argsText = (server.args ?? []).joined(separator: " ")
            env = Self.rows(server.env)
            startupTimeoutText = server.startupTimeoutSeconds.map(String.init) ?? ""
        } else {
            url = remoteAddress
            headers = Self.rows(server.headers)
            if let authentication = server.oauth {
                authMode = .oauthStatic
                oauthClientId = authentication.clientId
                oauthAuthEndpoint = authentication.authorizationEndpoint
                oauthTokenEndpoint = authentication.tokenEndpoint
                oauthScopes = authentication.scopes ?? ""
                oauthRedirectURI = authentication.redirectURI ?? ""
            }
        }
    }

    var canSave: Bool {
        let endpoint = transport == .stdio ? command : url
        return !Self.spaces(name).isEmpty && !Self.spaces(endpoint).isEmpty
    }

    func config() -> MCPServerConfig {
        let cleanedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = MCPServerConfig(
            id: original?.id ?? Self.spaces(name),
            note: cleanedNote.isEmpty ? nil : cleanedNote,
            enabled: original?.enabled ?? true
        )
        switch transport {
        case .stdio:
            result.command = Self.spaces(command)
            let arguments = argsText.split(separator: " ").map(String.init)
            result.args = arguments.isEmpty ? nil : arguments
            result.env = Self.dictionary(env)
            result.startupTimeoutSeconds = Int(Self.spaces(startupTimeoutText))
        case .http, .sse:
            result.url = Self.spaces(url)
            result.headers = Self.dictionary(headers)
            if authMode == .oauthStatic {
                let scopes = Self.spaces(oauthScopes)
                let redirect = Self.spaces(oauthRedirectURI)
                result.oauth = MCPOAuthConfig(
                    clientId: Self.spaces(oauthClientId),
                    authorizationEndpoint: Self.spaces(oauthAuthEndpoint),
                    tokenEndpoint: Self.spaces(oauthTokenEndpoint),
                    scopes: scopes.isEmpty ? nil : scopes,
                    redirectURI: redirect.isEmpty ? nil : redirect
                )
            }
        }
        return result
    }

    func save(
        persist: (MCPServerConfig) -> Void,
        secret: (String, String) -> Void,
        bridge: (String, MCPOAuthConfig) -> Void
    ) {
        let saved = config()
        persist(saved)
        if authMode == .oauthStatic {
            secret(oauthClientSecret, saved.id)
        }
        if let authentication = saved.oauth {
            bridge(saved.id, authentication)
        }
    }

    func authorize(
        persist: (MCPServerConfig) -> Void,
        secret: (String, String) -> Void,
        authorize: @MainActor (String, MCPOAuthConfig) async throws -> Void
    ) async throws {
        let saved = config()
        guard let authentication = saved.oauth else { return }
        persist(saved)
        secret(oauthClientSecret, saved.id)
        try await authorize(saved.id, authentication)
    }

    static func appendingReference(_ key: String, to current: String, separator: String = " ") -> String {
        let joiner = current.isEmpty || current.last?.isWhitespace == true ? "" : separator
        return current + joiner + "$$" + key
    }

    private static func spaces(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
    }

    private static func rows(_ values: [String: String]?) -> [KeyValue] {
        guard let values else { return [] }
        return values.keys.sorted().map { KeyValue(key: $0, value: values[$0]!) }
    }

    private static func dictionary(_ rows: [KeyValue]) -> [String: String]? {
        var values: [String: String] = [:]
        for row in rows {
            let key = spaces(row.key)
            if !key.isEmpty { values[key] = row.value }
        }
        return values.isEmpty ? nil : values
    }
}
