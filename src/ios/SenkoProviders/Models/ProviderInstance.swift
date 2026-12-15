import Foundation

/// A saved connection retains raw user input; effective values are read-time views.
struct ProviderInstance: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    let providerType: ProviderType
    var credentialType: ProviderCredential
    var isEnabled: Bool
    var createdAt: Date
    var customBaseURL: String?
    var appendV1Suffix: Bool
    var imageEndpointMode: ImageEndpointMode
    var imageEndpointResolved: ImageEndpointMode?
    var customUserAgent: String?
    var azureMode: Bool
    var unknownProviderTypeRaw: String?

    init(id: String = UUID().uuidString, label: String, providerType: ProviderType,
         credentialType: ProviderCredential, isEnabled: Bool = true, createdAt: Date = Date(),
         customBaseURL: String? = nil, appendV1Suffix: Bool = true,
         imageEndpointMode: ImageEndpointMode = .auto, imageEndpointResolved: ImageEndpointMode? = nil,
         customUserAgent: String? = nil, azureMode: Bool = false, unknownProviderTypeRaw: String? = nil) {
        self.id = id
        self.label = label
        self.providerType = providerType
        self.credentialType = credentialType
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.customBaseURL = customBaseURL
        self.appendV1Suffix = appendV1Suffix
        self.imageEndpointMode = imageEndpointMode
        self.imageEndpointResolved = imageEndpointResolved
        self.customUserAgent = customUserAgent
        self.azureMode = azureMode
        self.unknownProviderTypeRaw = unknownProviderTypeRaw
    }

    private enum Field: String, CodingKey {
        case id, label, providerType, credentialType, isEnabled, createdAt
        case customBaseURL, appendV1Suffix, imageEndpointMode, imageEndpointResolved
        case customUserAgent, azureMode
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        // Provider identity is decoded first, including when several fields are invalid.
        let name = try fields.decode(String.self, forKey: .providerType)
        let recognized = ProviderType(rawValue: name)
        providerType = recognized ?? .unsupported
        unknownProviderTypeRaw = recognized == nil ? name : nil
        id = try fields.decode(String.self, forKey: .id)
        label = try fields.decode(String.self, forKey: .label)
        credentialType = try fields.decode(ProviderCredential.self, forKey: .credentialType)
        isEnabled = try fields.decode(Bool.self, forKey: .isEnabled)
        createdAt = try fields.decode(Date.self, forKey: .createdAt)
        customBaseURL = try fields.decodeIfPresent(String.self, forKey: .customBaseURL)
        appendV1Suffix = try fields.decodeIfPresent(Bool.self, forKey: .appendV1Suffix) ?? true
        imageEndpointMode = (try? fields.decode(ImageEndpointMode.self, forKey: .imageEndpointMode)) ?? .auto
        imageEndpointResolved = try? fields.decode(ImageEndpointMode.self, forKey: .imageEndpointResolved)
        customUserAgent = try fields.decodeIfPresent(String.self, forKey: .customUserAgent)
        azureMode = (try? fields.decode(Bool.self, forKey: .azureMode)) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encode(unknownProviderTypeRaw ?? providerType.rawValue, forKey: .providerType)
        try fields.encode(id, forKey: .id)
        try fields.encode(label, forKey: .label)
        try fields.encode(credentialType, forKey: .credentialType)
        try fields.encode(createdAt, forKey: .createdAt)
        try fields.encode(isEnabled, forKey: .isEnabled)
        try fields.encode(appendV1Suffix, forKey: .appendV1Suffix)
        try fields.encode(imageEndpointMode, forKey: .imageEndpointMode)
        try fields.encodeIfPresent(customBaseURL, forKey: .customBaseURL)
        try fields.encodeIfPresent(customUserAgent, forKey: .customUserAgent)
        try fields.encodeIfPresent(imageEndpointResolved, forKey: .imageEndpointResolved)
        if azureMode { try fields.encode(true, forKey: .azureMode) }
    }

    private static func trimmedValue(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var effectiveCustomBaseURL: String? { Self.trimmedValue(customBaseURL) }
    var effectiveCustomUserAgent: String? { Self.trimmedValue(customUserAgent) }

    var supportsCustomUserAgent: Bool {
        effectiveCustomBaseURL != nil && (supportsImageEndpointSetting || providerType == .anthropic)
    }

    var supportsAzureMode: Bool {
        credentialType == .apiKey && (providerType == .openAI || providerType == .openAIResponses)
    }

    var supportsImageEndpointSetting: Bool {
        switch providerType {
        case .openAI, .openAIResponses, .openRouter, .xAI, .kimiCode: return true
        default: return false
        }
    }

    var allowsEmptyAPIKey: Bool {
        guard credentialType == .apiKey, effectiveCustomBaseURL != nil else { return false }
        return providerType == .anthropic || supportsAzureMode
    }

    var hasAnyCredential: Bool {
        ProviderCredentialCache.shared.value(for: id) {
            if providerType == .apple { return true }
            if id == SenkoManaged.instanceID {
                // No configured backend means no managed sign-in, whatever the Keychain holds.
                return SenkoManaged.baseURL != nil && SenkoSessionKeychain.load() != nil
            }
            if allowsEmptyAPIKey { return true }
            for candidate in [ProviderKeychainHelper.loadAPIKey(instanceId: id),
                              ProviderKeychainHelper.loadOAuthString(instanceId: id, account: "manual-oauth-token")] {
                if let candidate, !candidate.isEmpty { return true }
            }
            return hasStoredOAuthRecord
        }
    }

    private var hasStoredOAuthRecord: Bool {
        // Record existence is the contract here; freshness and refresh belong to callers.
        switch providerType {
        case .openAI, .openAIResponses:
            return ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: CodexTokenStorage.self) != nil
        case .anthropic:
            return ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: ClaudeTokenStorage.self) != nil
        case .gemini:
            return ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: GeminiTokenStorage.self) != nil
        case .xAI:
            return ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: XAITokenStorage.self) != nil
        case .kimiCode:
            return ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: KimiTokenStorage.self) != nil
        default:
            return false
        }
    }
}
