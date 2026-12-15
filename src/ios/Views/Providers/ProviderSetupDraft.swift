import Foundation

/// Unsaved native form values. Credential effects are applied only after a
/// complete save plan has been validated.
struct ProviderSetupDraft {
    enum Stage { case service, method, account }
    enum Secret { case none, key(String), bearer(String) }
    struct Save { let instance: ProviderInstance; let secret: Secret }

    var type: ProviderType?
    var credential: ProviderCredential?
    var name = ""
    var editedName = false
    var key = ""
    var endpoint = ""
    var appendVersion = true
    var responses = false
    var bearer = ""
    var voice = false

    init(connectOpenAI: Bool = false) {
        if connectOpenAI { type = .openAI; credential = .oauth }
    }
    var stage: Stage {
        guard let type else { return .service }
        return type == .apple || credential != nil ? .account : .method
    }
    var dirty: Bool {
        [key, endpoint, bearer].contains { ProviderDetailSetting.optionalText($0) != nil }
            || (editedName && ProviderDetailSetting.optionalText(name) != nil)
    }
    var keyless: Bool {
        credential == .apiKey && ProviderDetailSetting.optionalText(endpoint) != nil
            && [.openAI, .openAIResponses, .anthropic].contains(type)
    }
    static func methods(_ type: ProviderType) -> [ProviderCredential] {
        // Antigravity only had Google sign-in, which was removed.
        if type == .antigravity { return [] }
        if type == .gemini || type == .openAIResponses { return [.apiKey] }
        return [.apiKey, .oauth]
    }
    static func defaultName(_ type: ProviderType, existing: [ProviderInstance]) -> String {
        let count = existing.filter { $0.providerType == type }.count
        return count == 0 ? type.displayName : "\(type.displayName) \(count + 1)"
    }
    mutating func choose(_ type: ProviderType, existing: [ProviderInstance]) {
        self.type = type
        if !editedName { name = Self.defaultName(type, existing: existing) }
    }
    mutating func editName(_ value: String) { name = value; editedName = true }
    mutating func selectVoice(type: ProviderType, name: String, endpoint: String, appendVersion: Bool) {
        self.type = type; credential = .apiKey; voice = true
        self.endpoint = endpoint; self.appendVersion = appendVersion
        if !editedName { self.name = name; editedName = true }
    }
    mutating func back() {
        if voice { self = Self(); return }
        if credential == nil { type = nil; return }
        credential = nil; key = ""; endpoint = ""; bearer = ""; responses = false
    }
    func prepare(id: String, authenticated: Bool, existing: [ProviderInstance]) -> Save? {
        guard let type, let credential, type != .apple, type != .unsupported else { return nil }
        let effective = type == .openAI && credential == .apiKey && responses ? ProviderType.openAIResponses : type
        let label = name.trimmingCharacters(in: .whitespaces)
        let secret: Secret
        let custom: Bool
        switch credential {
        case .apiKey:
            let value = ProviderDetailSetting.optionalText(key)
            guard value != nil || keyless else { return nil }
            secret = value.map(Secret.key) ?? .none; custom = true
        case .oauth:
            if authenticated { secret = .none; custom = false }
            else {
                let token = ProviderDetailSetting.manualToken(bearer)
                guard !token.isEmpty, type != .antigravity else { return nil }
                secret = .bearer(token); custom = true
            }
        }
        return Save(instance: ProviderInstance(id: id,
            label: label.isEmpty ? Self.defaultName(effective, existing: existing) : label,
            providerType: effective, credentialType: credential,
            customBaseURL: custom ? ProviderDetailSetting.optionalText(endpoint) : nil,
            appendV1Suffix: custom ? appendVersion : true), secret: secret)
    }
}
