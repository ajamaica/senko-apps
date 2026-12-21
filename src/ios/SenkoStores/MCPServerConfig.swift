import Foundation

/// Static-client OAuth settings for an HTTP server. Never holds a secret.
struct MCPOAuthConfig: Codable, Equatable, Hashable {
    /// `static` today; `dynamic` is reserved.
    var mode: String
    var clientId: String
    var authorizationEndpoint: String
    var tokenEndpoint: String
    /// Space-separated.
    var scopes: String?
    var redirectURI: String?

    init(clientId: String, authorizationEndpoint: String, tokenEndpoint: String,
         scopes: String? = nil, redirectURI: String? = nil, mode: String = "static") {
        self.mode = mode
        self.clientId = clientId
        self.authorizationEndpoint = authorizationEndpoint
        self.tokenEndpoint = tokenEndpoint
        self.scopes = scopes
        self.redirectURI = redirectURI
    }
}

/// Keys of a `servers.json` entry that Senko does not model. They are kept
/// and written back, so fields another tool added survive an app save.
struct MCPExtraFields: Equatable, Hashable {
    let values: [String: Any]
    private let fingerprint: Data

    init(_ values: [String: Any] = [:]) {
        self.values = values
        fingerprint = (try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .fragmentsAllowed])) ?? Data()
    }

    var isEmpty: Bool { values.isEmpty }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.fingerprint == rhs.fingerprint }
    func hash(into hasher: inout Hasher) { hasher.combine(fingerprint) }
}

/// One entry of `servers.json`, keyed by its name (the `id`).
struct MCPServerConfig: Identifiable, Equatable, Hashable {
    var id: String
    /// Free text shown to the model.
    var note: String?
    var enabled: Bool
    /// Unix seconds; assigned once, orders the prompt list.
    var createdAt: Double?
    /// Unix seconds; the per-server sync clock.
    var updatedAt: Double?
    var url: String?
    var headers: [String: String]?
    var oauth: MCPOAuthConfig?
    var command: String?
    var args: [String]?
    var env: [String: String]?
    /// Enforced by the guest daemon; the app only round-trips it.
    var startupTimeoutSeconds: Int?
    var extraFields: MCPExtraFields

    init(id: String, note: String? = nil, enabled: Bool = true, createdAt: Double? = nil, updatedAt: Double? = nil,
         url: String? = nil, headers: [String: String]? = nil, oauth: MCPOAuthConfig? = nil, command: String? = nil,
         args: [String]? = nil, env: [String: String]? = nil, startupTimeoutSeconds: Int? = nil,
         extraFields: MCPExtraFields = MCPExtraFields()) {
        self.id = id
        self.note = note
        self.enabled = enabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.url = url
        self.headers = headers
        self.oauth = oauth
        self.command = command
        self.args = args
        self.env = env
        self.startupTimeoutSeconds = startupTimeoutSeconds
        self.extraFields = extraFields
    }

    var isHTTP: Bool { !(url ?? "").isEmpty }
    /// What the guest daemon does with the entry: it starts the command when
    /// there is one, even if an address is there too (a command wins).
    var runsCommand: Bool { !(command ?? "").isEmpty }
    var isSTDIO: Bool { !isHTTP && !(command ?? "").isEmpty }

    /// One line for lists: the URL, or the command and its arguments.
    var transportSummary: String {
        if isHTTP { return url ?? "" }
        return ([command ?? ""] + (args ?? [])).joined(separator: " ")
    }

    /// The Senko web tools server, installed and removed by the app.
    var isSenkoManaged: Bool {
        id == MCPServerConfig.managedId
            || (!isHTTP && (args ?? []).contains { $0.hasSuffix("/managed_senko.py") })
    }

    // Reserved names and scripts are excluded from imports, but only the installed
    // bridge gets the managed tool instructions.
    var isManagedBridge: Bool {
        id == Self.managedId && !isHTTP && command == "python3" && args == [Self.managedScript]
    }

    static let managedId = "senko-web"
    static let managedScript = "/usr/local/lib/senko-mcp-cli/managed_senko.py"
}

/// Encodes as the stored `servers.json` entry (no name, no secrets).
extension MCPServerConfig: Encodable {
    func encode(to encoder: Encoder) throws {
        try MCPJSONValue(MCPServerCodec.encode(self)).encode(to: encoder)
    }
}

/// A JSON value with its real type, for encoding `[String: Any]` content
/// (including keys Senko doesn't model) through `Encodable`.
enum MCPJSONValue: Encodable, Equatable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([MCPJSONValue])
    case object([String: MCPJSONValue])

    init(_ any: Any) {
        switch any {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID():
            self = .bool(n.boolValue)
        case let n as NSNumber:
            if CFNumberIsFloatType(n) {
                let d = n.doubleValue
                if let whole = MCPServerCodec.exactInt(d), d.magnitude < 9_007_199_254_740_992 {
                    self = .integer(Int64(whole))
                } else {
                    self = .number(d)
                }
            } else {
                self = .integer(n.int64Value)
            }
        case let s as String: self = .string(s)
        case let list as [Any]: self = .array(list.map(MCPJSONValue.init))
        case let object as [String: Any]: self = .object(object.mapValues(MCPJSONValue.init))
        default: self = .null
        }
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .object(let fields):
            var container = encoder.container(keyedBy: Key.self)
            for (key, value) in fields { try container.encode(value, forKey: Key(key)) }
        case .array(let items):
            var container = encoder.unkeyedContainer()
            for item in items { try container.encode(item) }
        default:
            var container = encoder.singleValueContainer()
            switch self {
            case .null: try container.encodeNil()
            case .bool(let b): try container.encode(b)
            case .integer(let i): try container.encode(i)
            case .number(let d): try container.encode(d)
            case .string(let s): try container.encode(s)
            case .array, .object: break
            }
        }
    }
}

/// Reading and writing entries in the `mcpServers` format.
enum MCPServerCodec {
    static let knownKeys: Set<String> = [
        "note", "enabled", "createdAt", "updatedAt", "url", "headers", "oauth",
        "command", "args", "env", "startupTimeoutSeconds",
    ]
    /// Accepted spellings of the startup timeout, in priority order.
    static let timeoutKeys = ["startupTimeoutSeconds", "startup_timeout_sec", "startupTimeout",
                              "handshakeTimeout", "initializeTimeout"]

    enum Mapping {
        /// As stored in `servers.json`: only canonical keys are read.
        case stored
        /// Pasted or received config: `disabled` and the timeout aliases are
        /// understood too (an explicit `enabled` wins over `disabled`).
        case lenient
    }

    /// Decodes one entry; nil when a known key has the wrong type.
    static func decode(name: String, entry: [String: Any], mapping: Mapping) -> MCPServerConfig? {
        func string(_ key: String) -> (ok: Bool, value: String?) {
            guard let raw = entry[key], !(raw is NSNull) else { return (true, nil) }
            guard let s = raw as? String else { return (false, nil) }
            return (true, s)
        }
        func stringMap(_ key: String) -> (ok: Bool, value: [String: String]?) {
            guard let raw = entry[key], !(raw is NSNull) else { return (true, nil) }
            guard let dict = raw as? [String: Any] else { return (false, nil) }
            var out: [String: String] = [:]
            for (k, v) in dict {
                guard let s = v as? String else { return (false, nil) }
                out[k] = s
            }
            return (true, out)
        }
        func number(_ raw: Any?) -> Double? {
            guard let raw else { return nil }
            if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue }
            if mapping == .lenient, let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
            return nil
        }

        let note = string("note"), url = string("url"), command = string("command")
        let headers = stringMap("headers"), env = stringMap("env")
        guard note.ok, url.ok, command.ok, headers.ok, env.ok else { return nil }

        var args: [String]?
        if let raw = entry["args"], !(raw is NSNull) {
            guard let list = raw as? [Any] else { return nil }
            var strings: [String] = []
            for item in list {
                guard let s = item as? String else { return nil }
                strings.append(s)
            }
            args = strings
        }

        var enabled = true
        // null reads as absent, like every other optional key.
        if let raw = entry["enabled"], !(raw is NSNull) {
            guard let flag = raw as? Bool else { return nil }
            enabled = flag
        } else if mapping == .lenient, let disabled = entry["disabled"] as? Bool {
            enabled = !disabled
        }

        // An incomplete oauth object (a field missing or null) is kept as written
        // rather than dropping the whole server.
        var oauth: MCPOAuthConfig?
        var keptOAuth: Any?
        if let raw = entry["oauth"], !(raw is NSNull) {
            if let o = raw as? [String: Any],
               let clientId = o["clientId"] as? String,
               let auth = o["authorizationEndpoint"] as? String,
               let token = o["tokenEndpoint"] as? String {
                oauth = MCPOAuthConfig(clientId: clientId, authorizationEndpoint: auth, tokenEndpoint: token,
                                       scopes: o["scopes"] as? String, redirectURI: o["redirectURI"] as? String,
                                       mode: (o["mode"] as? String) ?? "static")
            } else {
                keptOAuth = raw
            }
        }

        var timeout: Int?
        for key in mapping == .lenient ? timeoutKeys : [timeoutKeys[0]] {
            guard let raw = entry[key], !(raw is NSNull) else { continue }
            guard let value = number(raw) else {
                if key == timeoutKeys[0] && mapping == .stored { return nil }
                continue
            }
            // Out-of-range, fractional or non-finite values are dropped, never trapped on.
            guard let whole = exactInt(value) else { continue }
            timeout = whole
            break
        }

        let createdAt = number(entry["createdAt"])
        let updatedAt = number(entry["updatedAt"])
        var extras = entry.filter { !knownKeys.contains($0.key) }
        if let keptOAuth { extras["oauth"] = keptOAuth }

        return MCPServerConfig(id: name, note: note.value, enabled: enabled, createdAt: createdAt, updatedAt: updatedAt,
                               url: url.value, headers: headers.value, oauth: oauth, command: command.value,
                               args: args, env: env.value, startupTimeoutSeconds: timeout,
                               extraFields: MCPExtraFields(extras))
    }

    /// `value` as an Int when it is finite, whole and within Int's range.
    static func exactInt(_ value: Double) -> Int? {
        guard value.isFinite, value == value.rounded(.towardZero),
              value >= -9_223_372_036_854_775_808.0, value < 9_223_372_036_854_775_808.0 else { return nil }
        return Int(value)
    }

    /// The entry object written to `servers.json`. Clocks are optional so
    /// exports can leave them out.
    static func encode(_ server: MCPServerConfig, includeClocks: Bool = true) -> [String: Any] {
        var entry = server.extraFields.values
        entry["enabled"] = server.enabled
        if let note = server.note { entry["note"] = note }
        if includeClocks {
            if let createdAt = server.createdAt { entry["createdAt"] = createdAt }
            if let updatedAt = server.updatedAt { entry["updatedAt"] = updatedAt }
        }
        if let url = server.url { entry["url"] = url }
        if let headers = server.headers { entry["headers"] = headers }
        if let oauth = server.oauth { entry["oauth"] = oauthObject(oauth) }
        if let command = server.command { entry["command"] = command }
        if let args = server.args { entry["args"] = args }
        if let env = server.env { entry["env"] = env }
        if let timeout = server.startupTimeoutSeconds { entry["startupTimeoutSeconds"] = timeout }
        return entry
    }

    private static func oauthObject(_ oauth: MCPOAuthConfig) -> [String: Any] {
        var o: [String: Any] = ["mode": oauth.mode, "clientId": oauth.clientId,
                                "authorizationEndpoint": oauth.authorizationEndpoint,
                                "tokenEndpoint": oauth.tokenEndpoint]
        if let scopes = oauth.scopes { o["scopes"] = scopes }
        if let redirect = oauth.redirectURI { o["redirectURI"] = redirect }
        return o
    }

    /// Pretty, key-sorted JSON without escaped slashes: the file format.
    static func fileData(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// The user-meaningful fields only (no clocks, no extra keys), as sorted JSON.
    static func fingerprint(_ server: MCPServerConfig) -> String {
        var fields: [String: Any] = ["enabled": server.enabled]
        if let note = server.note { fields["note"] = note }
        if let url = server.url { fields["url"] = url }
        if let headers = server.headers { fields["headers"] = headers }
        if let command = server.command { fields["command"] = command }
        if let args = server.args { fields["args"] = args }
        if let env = server.env { fields["env"] = env }
        if let timeout = server.startupTimeoutSeconds { fields["startupTimeoutSeconds"] = timeout }
        if let oauth = server.oauth { fields["oauth"] = oauthObject(oauth) }
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
