import Foundation

private let logger = AppLogger(category: "Backup")

/// `secrets.json`: credentials, sealed with the secrets subkey. Keys are
/// camelCase (the cross-platform provider-share shape) and every value is
/// standard Base64 of UTF-8 bytes (or of a stored token's JSON blob).
struct BackupSecrets: Codable, Equatable {
    struct Provider: Codable, Equatable {
        var instanceId: String
        var label: String?
        var providerType: String?
        var apiKey: String?
        var manualOAuthToken: String?
        var oauthToken: String?
        var oauthEmail: String?
        var oauthGcpProject: String?

        var hasCredential: Bool {
            [apiKey, manualOAuthToken, oauthToken, oauthEmail, oauthGcpProject].contains { $0 != nil }
        }
    }

    struct EnvVar: Codable, Equatable {
        var name: String
        var value: String
    }

    struct MCPOAuth: Codable, Equatable {
        var serverId: String
        var token: String
        var clientSecret: String?
    }

    var v = 1
    var providers: [Provider] = []
    var envVars: [EnvVar] = []
    var mcpOAuth: [MCPOAuth] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: BackupAnyKey.self)
        v = c.lenientInt64("v").map(Int.init) ?? 1
        providers = c.lenient([Provider].self, "providers") ?? []
        envVars = c.lenient([EnvVar].self, "envVars") ?? []
        mcpOAuth = c.lenient([MCPOAuth].self, "mcpOAuth") ?? []
    }

    var isEmpty: Bool { providers.isEmpty && envVars.isEmpty && mcpOAuth.isEmpty }
    /// The variables whose values come back (`BackupImporter.isRestorableEnvName`).
    var restorableEnvVars: [EnvVar] { envVars.filter { BackupImporter.isRestorableEnvName($0.name) } }

    static func encodeValue(_ text: String) -> String { Data(text.utf8).base64EncodedString() }
    static func encodeValue(_ data: Data) -> String { data.base64EncodedString() }
    static func decodeData(_ value: String?) -> Data? { value.flatMap { Data(base64Encoded: $0) } }
    static func decodeText(_ value: String?) -> String? { decodeData(value).flatMap { String(data: $0, encoding: .utf8) } }

    static let manualOAuthAccount = "manual-oauth-token"
    static let oauthEmailAccount = "oauth-email"
    static let oauthProjectAccount = "oauth-gcp-project"

    // MARK: - Export

    /// Collects credentials for the exported provider instances, every env var
    /// with a value, and every MCP server with stored OAuth tokens.
    @MainActor
    static func collect(instances: [ProviderInstance]) -> BackupSecrets {
        var secrets = BackupSecrets()
        for instance in instances {
            var entry = Provider(instanceId: instance.id, label: instance.label, providerType: instance.providerType.rawValue)
            if let key = ProviderKeychainHelper.loadAPIKey(instanceId: instance.id), !key.isEmpty {
                entry.apiKey = encodeValue(key)
            }
            if let manual = ProviderKeychainHelper.loadOAuthString(instanceId: instance.id, account: manualOAuthAccount),
               !manual.isEmpty {
                entry.manualOAuthToken = encodeValue(manual)
            }
            // The stored token blob, whatever its per-provider structure.
            if let token = ProviderKeychainHelper.loadRawOAuthToken(instanceId: instance.id), !token.isEmpty {
                entry.oauthToken = encodeValue(token)
            }
            if instance.providerType == .gemini {
                if let email = ProviderKeychainHelper.loadOAuthString(instanceId: instance.id, account: oauthEmailAccount),
                   !email.isEmpty { entry.oauthEmail = encodeValue(email) }
                if let project = ProviderKeychainHelper.loadOAuthString(instanceId: instance.id, account: oauthProjectAccount),
                   !project.isEmpty { entry.oauthGcpProject = encodeValue(project) }
            }
            if entry.hasCredential { secrets.providers.append(entry) }
        }
        for entry in EnvVarStore.shared.entries {
            if let value = EnvVarStore.loadValueSync(forKey: entry.key), !value.isEmpty {
                secrets.envVars.append(EnvVar(name: entry.key, value: encodeValue(value)))
            }
        }
        for server in MCPStore.shared.servers {
            guard let tokens = MCPOAuthController.tokens(server: server.id),
                  let blob = try? JSONEncoder().encode(tokens) else { continue }
            secrets.mcpOAuth.append(MCPOAuth(serverId: server.id, token: encodeValue(blob),
                                             clientSecret: MCPOAuthController.clientSecret(server: server.id).map(encodeValue)))
        }
        return secrets
    }

    // MARK: - Restore

    struct RestoreCounts: Equatable {
        var providersRestored = 0
        var providersKept = 0
        var envVarsKept = 0
        var mcpKept = 0

        var kept: Int { providersKept + envVarsKept + mcpKept }
    }

    /// Writes each credential only where none exists locally; nothing local is overwritten.
    @MainActor
    func restore() -> RestoreCounts {
        var counts = RestoreCounts()
        for provider in providers {
            var wrote = false
            if let key = Self.decodeText(provider.apiKey), !key.isEmpty {
                if ProviderKeychainHelper.loadAPIKey(instanceId: provider.instanceId)?.isEmpty == false {
                    counts.providersKept += 1
                } else {
                    ProviderKeychainHelper.saveAPIKey(key, instanceId: provider.instanceId)
                    wrote = true
                }
            }
            for (value, account) in [(provider.manualOAuthToken, Self.manualOAuthAccount),
                                     (provider.oauthEmail, Self.oauthEmailAccount),
                                     (provider.oauthGcpProject, Self.oauthProjectAccount)] {
                guard let text = Self.decodeText(value), !text.isEmpty else { continue }
                if ProviderKeychainHelper.loadOAuthString(instanceId: provider.instanceId, account: account)?.isEmpty != false {
                    ProviderKeychainHelper.saveOAuthString(text, instanceId: provider.instanceId, account: account)
                    wrote = true
                }
            }
            if let blob = Self.decodeData(provider.oauthToken), !blob.isEmpty,
               ProviderKeychainHelper.loadRawOAuthToken(instanceId: provider.instanceId) == nil {
                ProviderKeychainHelper.saveRawOAuthToken(blob, instanceId: provider.instanceId)
                wrote = true
            }
            if wrote { counts.providersRestored += 1 }
        }
        for envVar in restorableEnvVars {
            guard let value = Self.decodeText(envVar.value) else { continue }
            if EnvVarStore.loadValueSync(forKey: envVar.name) != nil {
                counts.envVarsKept += 1
            } else {
                EnvVarStore.saveValueSync(value, forKey: envVar.name)
            }
        }
        for entry in mcpOAuth {
            if MCPOAuthController.tokens(server: entry.serverId) == nil,
               let blob = Self.decodeData(entry.token),
               let tokens = try? JSONDecoder().decode(MCPOAuthController.StoredTokens.self, from: blob) {
                MCPOAuthController.restoreTokens(tokens, server: entry.serverId)
            } else {
                counts.mcpKept += 1
            }
            if let secret = Self.decodeText(entry.clientSecret), !secret.isEmpty,
               MCPOAuthController.clientSecret(server: entry.serverId) == nil {
                MCPOAuthController.setClientSecret(secret, server: entry.serverId)
            }
        }
        logger.info("[Restore] credentials restored=\(counts.providersRestored) kept=\(counts.kept)")
        return counts
    }
}
