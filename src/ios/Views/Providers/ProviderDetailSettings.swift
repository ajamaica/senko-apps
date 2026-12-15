import Foundation

/// A form event changes one setting on a newly read instance. Drafts never own
/// the persisted instance, so saving a text field cannot undo another control.
enum ProviderDetailSetting {
    case label(String), endpoint(String), userAgent(String)
    case appendVersion(Bool), enabled(Bool), azure(Bool), responses(Bool)
    case imageEndpoint(ImageEndpointMode)

    func applying(to source: ProviderInstance) -> ProviderInstance {
        var result = source
        switch self {
        case .label(let text):
            let name = text.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { result.label = name }
        case .endpoint(let text): result.customBaseURL = Self.optionalText(text)
        case .userAgent(let text): result.customUserAgent = Self.optionalText(text)
        case .appendVersion(let value): result.appendV1Suffix = value
        case .enabled(let value): result.isEnabled = value
        case .azure(let value):
            if source.supportsAzureMode { result.azureMode = value }
        case .imageEndpoint(let mode):
            if source.supportsImageEndpointSetting {
                result.imageEndpointMode = mode
                if mode != .auto { result.imageEndpointResolved = nil }
            }
        case .responses(let value):
            guard source.supportsAzureMode else { return source }
            result = ProviderInstance(
                id: source.id, label: source.label,
                providerType: value ? .openAIResponses : .openAI,
                credentialType: source.credentialType, isEnabled: source.isEnabled,
                createdAt: source.createdAt, customBaseURL: source.customBaseURL,
                appendV1Suffix: source.appendV1Suffix, imageEndpointMode: source.imageEndpointMode,
                imageEndpointResolved: source.imageEndpointResolved,
                customUserAgent: source.customUserAgent, azureMode: source.azureMode,
                unknownProviderTypeRaw: source.unknownProviderTypeRaw)
        }
        return result
    }

    static func optionalText(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func manualToken(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    @MainActor
    func commit(id: String, read: (String) -> ProviderInstance?, write: (ProviderInstance) -> Void) {
        if case .endpoint(let text) = self, Self.isStaleEndpointWriteBack(id: id, text: text) { return }
        guard let current = read(id) else { return }
        let updated = applying(to: current)
        if current != updated { write(updated) }
    }

    // MARK: Endpoint cleared outside the screen

    /// Base URLs that a conversion outside the detail screen cleared, keyed by
    /// provider id. The open screen loaded its endpoint draft before the
    /// conversion and writes it back on disappear and before a model refresh;
    /// exactly one write-back of that same value is ignored.
    // TODO(providers U-*): the detail-view rewrite should reset its drafts when
    // the stored instance changes underneath it, and this marker should go.
    @MainActor private static var clearedEndpoints: [String: String] = [:]

    /// Records that `url` was cleared from `id`'s base URL by something other
    /// than the detail screen (the Google sign-in retirement).
    @MainActor static func rememberClearedEndpoint(_ url: String?, id: String) {
        guard let url = optionalText(url ?? "") else { return }
        clearedEndpoints[id] = url
    }

    /// True when `text` is the stale draft for a cleared endpoint. Any endpoint
    /// write for `id` uses up the marker, so a later edit is never ignored.
    @MainActor static func isStaleEndpointWriteBack(id: String, text: String) -> Bool {
        guard let cleared = clearedEndpoints.removeValue(forKey: id) else { return false }
        return optionalText(text) == cleared
    }
}
