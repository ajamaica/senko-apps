import Foundation
import XCTest
@testable import Senko

final class ProviderValueContractTests: XCTestCase {
    private func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    private func instance(_ edits: [String: Any] = [:]) throws -> ProviderInstance {
        var json: [String: Any] = ["id": "saved", "label": "Connection", "providerType": "openAI",
                                   "credentialType": "apiKey", "isEnabled": true, "createdAt": 1000]
        json.merge(edits) { _, new in new }
        return try JSONDecoder().decode(ProviderInstance.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testProviderOrderingNamesAndDefaultModalities() {
        XCTAssertEqual(ProviderType.allCases.map(\.rawValue), ["apple", "openAI", "anthropic", "gemini", "antigravity", "openRouter", "openAIResponses", "xAI", "kimiCode", "unsupported"])
        XCTAssertEqual(ProviderType.allCases.map(\.displayName), ["Apple Intelligence", "OpenAI", "Anthropic", "Google Gemini", "Antigravity", "OpenRouter", "Responses API (v3)", "xAI (Grok)", "Kimi Code", "Unsupported"])
        XCTAssertEqual(ProviderType.allCases.map { $0.defaultModality.rawValue }, [3, 15, 15, 63, 63, 15, 15, 15, 15, 15])
        XCTAssertEqual(ProviderType.allCases.filter(\.isUnsupported), [.unsupported])
        XCTAssertEqual(ImageEndpointMode.allCases.map(\.rawValue), ["auto", "images_generations", "chat_completions"])
    }

    func testUnknownProviderIsPreservedOnlyByInstanceDecoder() throws {
        // The standalone enum is strict; the container owns forward compatibility.
        XCTAssertThrowsError(try JSONDecoder().decode(ProviderType.self, from: Data(#""future""#.utf8)))
        let saved = try instance(["providerType": "Future/Provider"])
        XCTAssertEqual(saved.providerType, .unsupported)
        XCTAssertEqual(saved.unknownProviderTypeRaw, "Future/Provider")
        XCTAssertEqual(try object(saved)["providerType"] as? String, "Future/Provider")
        let switched = ProviderInstance(label: saved.label, providerType: .anthropic,
            credentialType: .apiKey, unknownProviderTypeRaw: saved.unknownProviderTypeRaw)
        XCTAssertEqual(try object(switched)["providerType"] as? String, "Future/Provider")
    }

    func testLegacyDefaultsAndSparseConnectionEncoding() throws {
        let saved = try instance()
        XCTAssertEqual(saved.createdAt, Date(timeIntervalSinceReferenceDate: 1000))
        XCTAssertTrue(saved.appendV1Suffix)
        XCTAssertEqual(saved.imageEndpointMode, .auto)
        XCTAssertNil(saved.imageEndpointResolved)
        XCTAssertFalse(saved.azureMode)
        let json = try object(saved)
        XCTAssertEqual(Set(json.keys), ["id", "label", "providerType", "credentialType", "isEnabled", "createdAt", "appendV1Suffix", "imageEndpointMode"])
        XCTAssertEqual(try object(instance(["azureMode": true]))["azureMode"] as? Bool, true)
        XCTAssertFalse(try instance(["azureMode": "future"]).azureMode)
        XCTAssertEqual(try instance(["imageEndpointMode": "future"]).imageEndpointMode, .auto)
        XCTAssertNil(try instance(["imageEndpointResolved": "future"]).imageEndpointResolved)
        for invalid: Any in [1, true, ["unexpected"], ["unexpected": "object"]] {
            XCTAssertEqual(try instance(["imageEndpointMode": invalid]).imageEndpointMode, .auto)
            XCTAssertNil(try instance(["imageEndpointResolved": invalid]).imageEndpointResolved)
        }
        XCTAssertThrowsError(try instance(["credentialType": "passkey"]))
        for key in ["id", "label", "providerType", "credentialType", "isEnabled", "createdAt"] {
            XCTAssertThrowsError(try instance([key: NSNull()]), "Required: \(key)")
        }
    }

    func testAllConnectionFieldsRoundTripWithoutRewritingWhitespace() throws {
        let value = ProviderInstance(id: "full", label: "Relay", providerType: .openAIResponses,
            credentialType: .apiKey, isEnabled: false, createdAt: Date(timeIntervalSinceReferenceDate: 42),
            customBaseURL: " \nhttps://relay.example/v1\t", appendV1Suffix: false,
            imageEndpointMode: .imagesGenerations, imageEndpointResolved: .chatCompletions,
            customUserAgent: "  Client/1\n", azureMode: true)
        let roundTrip = try JSONDecoder().decode(ProviderInstance.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(roundTrip, value)
        XCTAssertEqual(roundTrip.effectiveCustomBaseURL, "https://relay.example/v1")
        XCTAssertEqual(roundTrip.effectiveCustomUserAgent, "Client/1")
        XCTAssertEqual(try object(roundTrip)["customBaseURL"] as? String, value.customBaseURL)
    }

    func testConnectionCapabilityMatrix() {
        for type in ProviderType.allCases {
            for credential in [ProviderCredential.apiKey, .oauth] {
                for base in [nil, " \n", " https://relay.example "] as [String?] {
                    let value = ProviderInstance(label: "Test", providerType: type, credentialType: credential,
                                                 customBaseURL: base, customUserAgent: " \n")
                    let hasBase = base?.contains("https") == true
                    XCTAssertEqual(value.supportsAzureMode, [.openAI, .openAIResponses].contains(type) && credential == .apiKey)
                    XCTAssertEqual(value.supportsImageEndpointSetting, [.openAI, .openAIResponses, .openRouter, .xAI, .kimiCode].contains(type))
                    XCTAssertEqual(value.supportsCustomUserAgent, hasBase && [.openAI, .openAIResponses, .openRouter, .xAI, .kimiCode, .anthropic].contains(type))
                    XCTAssertEqual(value.allowsEmptyAPIKey, hasBase && credential == .apiKey && [.openAI, .openAIResponses, .anthropic].contains(type))
                    XCTAssertNil(value.effectiveCustomUserAgent)
                }
            }
        }
    }

    func testCredentialCacheUsesInstanceIdentityUntilInvalidated() {
        let id = "provider-contract-\(UUID().uuidString)"
        defer { ProviderCredentialCache.shared.invalidate(id) }
        let missing = ProviderInstance(id: id, label: "Missing", providerType: .unsupported, credentialType: .apiKey)
        XCTAssertFalse(missing.hasAnyCredential)
        let local = ProviderInstance(id: id, label: "Local", providerType: .openAI, credentialType: .apiKey,
                                     customBaseURL: "https://local.example")
        XCTAssertFalse(local.hasAnyCredential)
        let apple = ProviderInstance(id: id, label: "On device", providerType: .apple, credentialType: .apiKey)
        XCTAssertFalse(apple.hasAnyCredential)
        ProviderCredentialCache.shared.invalidate(id)
        XCTAssertTrue(local.hasAnyCredential)
        ProviderCredentialCache.shared.invalidate(id)
        XCTAssertTrue(apple.hasAnyCredential)
    }

    func testEntryIdentityAndBaseModelSurviveOverrides() throws {
        var model = LLMModel(id: "custom", displayName: "Catalog", provider: "Test", contextWindow: 8192,
            maxOutputTokens: 1024, supportsReasoning: true, interleavedReasoningField: "reasoning_content",
            reasoningEffortValues: ["high", "max"], declaresNoEffortTiers: false)
        model.effortDeclarationIsAuthoritative = true
        let entry = ModelEntry(uuid: "row", providerInstanceId: "instance", model: model,
            overrides: ModelOverrides(displayName: "", maxOutputTokens: 0, modalityOverride: [],
                contextWindow: 0, supportsReasoning: false, maxThinkingLevel: .low))
        XCTAssertEqual(entry.id, "instance/custom")
        XCTAssertEqual(entry.compositeKey, entry.id)
        XCTAssertEqual(entry.legacyColonCompositeKey, "instance:custom")
        XCTAssertEqual(entry.baseModel, model)
        XCTAssertEqual(entry.model.displayName, "")
        XCTAssertEqual(entry.model.maxOutputTokens, 0)
        XCTAssertEqual(entry.model.contextWindow, 0)
        XCTAssertEqual(entry.model.modalityOverride, [])
        XCTAssertEqual(entry.model.supportsReasoning, false)
        XCTAssertEqual(entry.model.reasoningEffortValues, ["high", "max"])
        XCTAssertEqual(entry.model.interleavedReasoningField, "reasoning_content")
        XCTAssertEqual(entry.model.effortDeclarationIsAuthoritative, true)
        XCTAssertTrue(entry.isUserModified)
        let json = try object(entry)
        XCTAssertNil(json["baseModel"])
        XCTAssertNil(json["id"])
        XCTAssertEqual((json["model"] as? [String: Any])?["displayName"] as? String, "Catalog")
        XCTAssertEqual(try JSONDecoder().decode(ModelEntry.self, from: JSONEncoder().encode(entry)), entry)
    }

    func testLegacyEntryMissingUUIDAndSparseOverrides() throws {
        let data = Data(#"{"providerInstanceId":"p","model":{"id":"m","displayName":"M","provider":"Test"},"isCustom":false,"isHidden":false}"#.utf8)
        let first = try JSONDecoder().decode(ModelEntry.self, from: data)
        let second = try JSONDecoder().decode(ModelEntry.self, from: data)
        XCTAssertNotEqual(first.uuid, second.uuid)
        XCTAssertNotNil(UUID(uuidString: first.uuid))
        XCTAssertEqual(first.id, second.id)
        XCTAssertFalse(first.isUserModified)
        XCTAssertNil(try object(first)["overrides"])
        XCTAssertTrue(try object(ModelOverrides()).isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(ModelOverrides.self, from: Data(#"{"maxThinkingLevel":"future"}"#.utf8)).maxThinkingLevel, .xhigh)
        XCTAssertThrowsError(try JSONDecoder().decode(ModelOverrides.self, from: Data(#"{"maxThinkingLevel":5}"#.utf8)))
    }

    func testThinkingChoicesRespectSparseDeclarationsAndOffCeiling() {
        let model = LLMModel(id: "custom", displayName: "Custom", provider: "Test", supportsReasoning: true,
                             reasoningEffortValues: ["high", "max"])
        let cases: [(ThinkingLevel, [ThinkingLevel])] = [(.off, []), (.low, [.high]), (.high, [.high]), (.ultra, [.high, .max])]
        for (ceiling, expected) in cases {
            let entry = ModelEntry(providerInstanceId: "p", model: model, overrides: ModelOverrides(maxThinkingLevel: ceiling))
            XCTAssertEqual(entry.effectiveMaxThinkingLevel, ceiling)
            XCTAssertEqual(entry.selectableThinkingLevels, expected)
        }
        let unknown = LLMModel(id: "custom", displayName: "Custom", provider: "Test")
        XCTAssertEqual(ModelEntry(providerInstanceId: "p", model: unknown, overrides: ModelOverrides(maxThinkingLevel: .medium)).selectableThinkingLevels, [.low, .medium])
    }
}
