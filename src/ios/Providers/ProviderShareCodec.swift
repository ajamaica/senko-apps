import Foundation

/// The sharing format stays separate from stored ProviderConfig JSON. Older
/// exports use sparse dictionaries, integer modality flags and base64 credentials.
enum ProviderShareCodec {
    struct Credentials {
        var apiKey: String?
        var manualOAuthToken: String?
        var oauthToken: Data?
        var oauthEmail: String?
        var oauthGcpProject: String?
    }
    enum OAuthToken {
        case claude(ClaudeTokenStorage)
        case codex(CodexTokenStorage)
        case gemini(GeminiTokenStorage)
        case xai(XAITokenStorage)
        case kimi(KimiTokenStorage)
    }
    enum Credential {
        case apiKey(String)
        case string(account: String, value: String)
        case oauth(OAuthToken)
    }

    static func encode(instance: ProviderInstance, entries: [ModelEntry], credentials: Credentials) -> String? {
        var fields: [String: Any?] = [
            "providerType": instance.providerType.rawValue, "label": instance.label,
            "credentialType": instance.credentialType.rawValue,
            "models": entries.map(exportModel), "customBaseURL": instance.customBaseURL,
            "appendV1Suffix": instance.appendV1Suffix ? nil : false,
            "customUserAgent": instance.effectiveCustomUserAgent,
            "apiKey": credentials.apiKey.map { Data($0.utf8).base64EncodedString() },
            "manualOAuthToken": credentials.manualOAuthToken.map { Data($0.utf8).base64EncodedString() },
            "oauthToken": credentials.oauthToken?.base64EncodedString()
        ]
        if instance.providerType == .gemini {
            fields["oauthEmail"] = credentials.oauthEmail.map { Data($0.utf8).base64EncodedString() }
            fields["oauthGcpProject"] = credentials.oauthGcpProject.map { Data($0.utf8).base64EncodedString() }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: fields.compactMapValues { $0 }, options: [.prettyPrinted, .sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func exportModel(_ entry: ModelEntry) -> [String: Any] {
        let model = entry.baseModel, edit = entry.overrides
        let overrides: [String: Any?] = [
            "displayName": edit.displayName, "maxOutputTokens": edit.maxOutputTokens,
            "modalityOverride": edit.modalityOverride?.rawValue, "contextWindow": edit.contextWindow,
            "supportsReasoning": edit.supportsReasoning, "maxThinkingLevel": edit.maxThinkingLevel?.rawValue
        ]
        let fields: [String: Any?] = [
            "modelId": model.id, "displayName": model.displayName, "isHidden": entry.isHidden,
            "isCustom": entry.isCustom ? true : nil, "modalityOverride": model.modalityOverride?.rawValue,
            "contextWindow": model.contextWindow, "maxOutputTokens": model.maxOutputTokens,
            "supportsReasoning": model.supportsReasoning, "interleavedReasoningField": model.interleavedReasoningField,
            "overrides": edit.isEmpty ? nil : overrides.compactMapValues { $0 }
        ]
        return fields.compactMapValues { $0 }
    }

    static func decode(_ json: String, existingLabels: Set<String>,
                       makeUUID: () -> String = { UUID().uuidString }, now: () -> Date = Date.init) -> Import? {
        guard let data = json.data(using: .utf8),
              let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rawType = fields["providerType"] as? String, let type = ProviderType(rawValue: rawType),
              let label = fields["label"] as? String else { return nil }
        var resolved = label, suffix = 2
        while existingLabels.contains(resolved) { resolved = "\(label) (\(suffix))"; suffix += 1 }
        let credential = (fields["credentialType"] as? String).flatMap(ProviderCredential.init(rawValue:)) ?? .apiKey
        let instance = ProviderInstance(id: makeUUID(), label: resolved, providerType: type,
            credentialType: credential, createdAt: now(), customBaseURL: fields["customBaseURL"] as? String,
            appendV1Suffix: fields["appendV1Suffix"] as? Bool ?? true, customUserAgent: fields["customUserAgent"] as? String)
        return Import(instance: instance, fields: fields)
    }

    struct Import {
        let instance: ProviderInstance
        fileprivate let fields: [String: Any]

        /// Visit in write order. Decode OAuth lazily after preceding writes so its
        /// expiry/refresh timestamps retain the original import timing.
        func forEachCredential(now: () -> Date = Date.init, decodeJWT: (String) -> [String: Any]?,
                               _ apply: (Credential) -> Void) {
            for (field, account) in [("apiKey", "api-key"), ("manualOAuthToken", "manual-oauth-token")] {
                guard let value = fields[field] as? String, !value.isEmpty else { continue }
                let decoded = Self.base64Text(value) ?? value
                apply(field == "apiKey" ? .apiKey(decoded) : .string(account: account, value: decoded))
            }
            if let value = fields["oauthToken"] as? String, !value.isEmpty,
               let data = Data(base64Encoded: value),
               let token = ProviderShareCodec.oauth(data, provider: instance.providerType, now: now, decodeJWT: decodeJWT) {
                apply(.oauth(token))
            }
            if instance.providerType == .gemini {
                for (field, account) in [("oauthEmail", "oauth-email"), ("oauthGcpProject", "oauth-gcp-project")] {
                    if let value = fields[field] as? String, let decoded = Self.base64Text(value) {
                        apply(.string(account: account, value: decoded))
                    }
                }
            }
        }
        private static func base64Text(_ value: String) -> String? {
            Data(base64Encoded: value).flatMap { String(data: $0, encoding: .utf8) }
        }

        /// The owner still adds entries individually: addEntry applies its existing
        /// deduplication, final inference, edit timestamp and persistence policies.
        func forEachModel(infer: (LLMModel) -> LLMModel, makeUUID: () -> String = { UUID().uuidString },
                          _ apply: (ModelEntry) -> Void) {
            for row in fields["models"] as? [[String: Any]] ?? [] {
                guard let id = row["modelId"] as? String else { continue }
                var model = LLMModel(id: id, displayName: row["displayName"] as? String ?? modelDisplayName(from: id),
                    provider: instance.providerType.displayName,
                    modalityOverride: (row["modalityOverride"] as? Int).map(ModelModality.init(rawValue:)),
                    contextWindow: row["contextWindow"] as? Int, maxOutputTokens: row["maxOutputTokens"] as? Int,
                    supportsReasoning: row["supportsReasoning"] as? Bool, interleavedReasoningField: row["interleavedReasoningField"] as? String)
                if model.modalityOverride == nil && model.contextWindow == nil && model.maxOutputTokens == nil && model.supportsReasoning == nil {
                    model = infer(model)
                }
                if model.modalityOverride == nil {
                    // Keep the legacy reconstruction's metadata policy; inferred
                    // effort declarations are not added to the sharing format here.
                    model = LLMModel(id: model.id, displayName: model.displayName, provider: model.provider,
                        modalityOverride: .textOnly, contextWindow: model.contextWindow,
                        maxOutputTokens: model.maxOutputTokens, supportsReasoning: model.supportsReasoning,
                        interleavedReasoningField: model.interleavedReasoningField)
                }
                let edit = row["overrides"] as? [String: Any] ?? [:]
                let overrides = ModelOverrides(displayName: edit["displayName"] as? String,
                    maxOutputTokens: edit["maxOutputTokens"] as? Int,
                    modalityOverride: (edit["modalityOverride"] as? Int).map(ModelModality.init(rawValue:)),
                    contextWindow: edit["contextWindow"] as? Int, supportsReasoning: edit["supportsReasoning"] as? Bool,
                    maxThinkingLevel: (edit["maxThinkingLevel"] as? String).map(ThinkingLevel.decoded))
                apply(ModelEntry(uuid: makeUUID(), providerInstanceId: instance.id, model: model,
                    overrides: overrides, isCustom: row["isCustom"] as? Bool ?? false, isHidden: row["isHidden"] as? Bool ?? false))
            }
        }
    }

    private struct RawOAuth {
        let fields: [String: Any]
        let access: String
        init?(_ data: Data) {
            guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let access = fields["access_token"] as? String else { return nil }
            self.fields = fields; self.access = access
        }
        func string(_ key: String) -> String? { fields[key] as? String }
        func expiry(now: () -> Date) -> Date? {
            if let milliseconds = fields["expire_at"] as? Double { return Date(timeIntervalSince1970: milliseconds / 1000) }
            if let seconds = fields["expires_in"] as? Double { return now().addingTimeInterval(seconds) }
            return nil
        }
    }
    private static func oauth(_ data: Data, provider: ProviderType, now: () -> Date,
                              decodeJWT: (String) -> [String: Any]?) -> OAuthToken? {
        func decode<T: Decodable>(_ type: T.Type, fallback: (RawOAuth) -> T) -> T? {
            if let native = try? JSONDecoder().decode(type, from: data) { return native }
            return RawOAuth(data).map(fallback)
        }
        switch provider {
        case .anthropic:
            return decode(ClaudeTokenStorage.self) { raw in
                ClaudeTokenStorage(accessToken: raw.access, refreshToken: raw.string("refresh_token"),
                    expireDate: raw.expiry(now: now), lastRefresh: now())
            }.map(OAuthToken.claude)
        case .openAI:
            return decode(CodexTokenStorage.self) { raw in
                let expiry = raw.expiry(now: now)
                let auth = raw.string("id_token").flatMap(decodeJWT)?["https://api.openai.com/auth"] as? [String: Any]
                return CodexTokenStorage(accessToken: raw.access, refreshToken: raw.string("refresh_token"), idToken: raw.string("id_token"),
                    expireDate: expiry, lastRefresh: now(), accountId: auth?["chatgpt_account_id"] as? String, planType: auth?["chatgpt_plan_type"] as? String)
            }.map(OAuthToken.codex)
        case .gemini:
            return decode(GeminiTokenStorage.self) { raw in
                GeminiTokenStorage(accessToken: raw.access, refreshToken: raw.string("refresh_token"),
                    expireDate: raw.expiry(now: now), lastRefresh: now())
            }.map(OAuthToken.gemini)
        case .xAI:
            return decode(XAITokenStorage.self) { raw in
                XAITokenStorage(accessToken: raw.access, refreshToken: raw.string("refresh_token"), idToken: raw.string("id_token"),
                    expireDate: raw.expiry(now: now), lastRefresh: now(), tokenEndpoint: raw.string("token_endpoint"), email: raw.string("email"),
                    displayName: raw.string("display_name") ?? raw.string("displayName"), accountId: raw.string("account_id"))
            }.map(OAuthToken.xai)
        case .kimiCode:
            return (try? JSONDecoder().decode(KimiTokenStorage.self, from: data)).map(OAuthToken.kimi)
        default: return nil
        }
    }
}
