import XCTest
@testable import Senko

final class ProviderShareCodecTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 100)
    private func json(_ fields: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]), as: UTF8.self)
    }
    private func plan(_ fields: [String: Any], provider: ProviderType = .openAI) throws -> ProviderShareCodec.Import {
        var fields = fields; fields["providerType"] = provider.rawValue; fields["label"] = fields["label"] ?? "Provider"
        return try XCTUnwrap(ProviderShareCodec.decode(try json(fields), existingLabels: [], makeUUID: { "new-provider" }, now: { self.date }))
    }
    private func models(_ plan: ProviderShareCodec.Import) -> [ModelEntry] {
        var entries: [ModelEntry] = []
        plan.forEachModel(infer: { $0 }, makeUUID: { "new-model" }) { entries.append($0) }
        return entries
    }

    func testEveryThinkingCeilingAndFullUserOverlaySurviveSharing() throws {
        for level in ThinkingLevel.allCases {
            let instance = ProviderInstance(id: "p", label: "Provider", providerType: .openAI, credentialType: .apiKey, customUserAgent: "  agent  ")
            let base = LLMModel(id: "m", displayName: "Base", provider: "test", modalityOverride: .textOnly,
                contextWindow: 0, maxOutputTokens: 0, supportsReasoning: false, interleavedReasoningField: "reasoning")
            let edit = ModelOverrides(displayName: "User", maxOutputTokens: 23, modalityOverride: .vision,
                contextWindow: 456, supportsReasoning: true, maxThinkingLevel: level)
            let entry = ModelEntry(uuid: "old", providerInstanceId: "p", model: base, overrides: edit, isCustom: true, isHidden: true)
            let encoded = try XCTUnwrap(ProviderShareCodec.encode(instance: instance, entries: [entry], credentials: .init()))
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String:Any])
            XCTAssertEqual(fields["customUserAgent"] as? String, "agent")
            XCTAssertNil(fields["appendV1Suffix"])
            let rows = try XCTUnwrap(fields["models"] as? [[String:Any]])
            XCTAssertEqual(rows[0]["modalityOverride"] as? Int, ModelModality.textOnly.rawValue)
            XCTAssertNil(rows[0]["uuid"])
            let imported = try XCTUnwrap(ProviderShareCodec.decode(encoded, existingLabels: [], makeUUID: { "new" }, now: { self.date }))
            let copy = try XCTUnwrap(models(imported).first)
            XCTAssertEqual(copy.overrides, edit)
            XCTAssertEqual(copy.baseModel.contextWindow, 0); XCTAssertEqual(copy.baseModel.supportsReasoning, false)
            XCTAssertTrue(copy.isCustom); XCTAssertTrue(copy.isHidden)
            XCTAssertEqual(copy.providerInstanceId, "new")
        }
    }

    func testEnvelopeValidationLabelSuffixAndCredentialFallback() throws {
        for invalid in ["", "[]", "null", "{}", #"{"providerType":"future","label":"Name"}"#, #"{"providerType":"openAI","label":1}"#] {
            XCTAssertNil(ProviderShareCodec.decode(invalid, existingLabels: []))
        }
        let raw = try json(["providerType":"openAI", "label":"Name", "credentialType":"unknown", "appendV1Suffix":false, "customBaseURL":"", "customUserAgent":" "])
        let copy = try XCTUnwrap(ProviderShareCodec.decode(raw, existingLabels: ["Name", "Name (2)", "Name (4)"], makeUUID: { "new" }, now: { self.date }))
        XCTAssertEqual(copy.instance.label, "Name (3)"); XCTAssertEqual(copy.instance.credentialType, .apiKey)
        XCTAssertEqual(copy.instance.createdAt, date); XCTAssertEqual(copy.instance.customBaseURL, "")
        XCTAssertFalse(copy.instance.appendV1Suffix); XCTAssertNil(copy.instance.effectiveCustomUserAgent)
    }

    func testMalformedModelArrayAndPartialOverridesRetainLegacyCastingRules() throws {
        XCTAssertTrue(models(try plan(["models": [["modelId":"valid"], 3]])).isEmpty)
        let copy = try plan(["models": [["modelId": 3], ["modelId":"openai/gpt-5", "overrides":["displayName":3, "maxOutputTokens":12, "maxThinkingLevel":"future"]]]])
        let entry = try XCTUnwrap(models(copy).first)
        XCTAssertEqual(entry.baseModel.displayName, "OpenAI GPT 5")
        XCTAssertNil(entry.overrides.displayName); XCTAssertEqual(entry.overrides.maxOutputTokens, 12)
        XCTAssertEqual(entry.overrides.maxThinkingLevel, .xhigh)
        XCTAssertEqual(entry.baseModel.modalityOverride, .textOnly)
    }

    func testInferenceGatesFallbackMetadataAndDuplicateRowsRemainOwnerPolicies() throws {
        let copy = try plan(["models": [["modelId":"bare"], ["modelId":"explicit", "supportsReasoning":false],
            ["modelId":"zero", "contextWindow":0], ["modelId":"bare", "interleavedReasoningField":"reasoning"]]])
        var calls: [String] = [], entries: [ModelEntry] = [], allocations = 0
        copy.forEachModel(infer: { model in
            calls.append(model.id)
            var copy = model; copy.reasoningEffortValues = ["high"]; return copy
        }, makeUUID: { allocations += 1; return "new-\(allocations)" }) { entries.append($0) }
        XCTAssertEqual(calls, ["bare", "bare"]); XCTAssertEqual(allocations, 4)
        XCTAssertEqual(entries.map(\.baseModel.id), ["bare", "explicit", "zero", "bare"])
        XCTAssertTrue(entries.allSatisfy { $0.baseModel.modalityOverride == .textOnly })
        XCTAssertTrue(entries.allSatisfy { $0.baseModel.reasoningEffortValues == nil })
    }

    func testCredentialTextPoliciesAndGeminiOnlyFields() throws {
        let fields: [String:Any] = ["apiKey":"/w==", "manualOAuthToken":Data("manual".utf8).base64EncodedString(),
            "oauthEmail":"", "oauthGcpProject":"invalid!", "oauthToken":"invalid!"]
        for provider in [ProviderType.gemini, .openAI] {
            let copy = try plan(fields, provider: provider)
            var writes: [String] = []
            copy.forEachCredential(decodeJWT: { _ in nil }) { credential in
                switch credential {
                case .apiKey(let value): writes.append("api="+value)
                case .string(let account, let value): writes.append(account+"="+value)
                case .oauth: XCTFail("Invalid token should not write")
                }
            }
            XCTAssertEqual(writes, provider == .gemini ? ["api=/w==", "manual-oauth-token=manual", "oauth-email="] : ["api=/w==", "manual-oauth-token=manual"])
        }
    }

    func testNativeOAuthWinsOverRawFieldsAndDoesNotReadClock() throws {
        let raw = try json(["accessToken":"native", "access_token":"raw", "expireDate":42, "expires_in":999])
        for provider in [ProviderType.anthropic, .openAI, .gemini, .xAI] {
            let copy = try plan(["oauthToken":Data(raw.utf8).base64EncodedString()], provider: provider)
            var access: String?
            copy.forEachCredential(now: { XCTFail("Native token should keep its timestamps"); return self.date }, decodeJWT: { _ in XCTFail("Native token should keep its claims"); return nil }) { credential in
                guard case .oauth(let token) = credential else { return XCTFail("Expected token") }
                switch token {
                case .claude(let value): access = value.accessToken
                case .codex(let value): access = value.accessToken
                case .gemini(let value): access = value.accessToken
                case .xai(let value): access = value.accessToken
                case .kimi: XCTFail("Unexpected Kimi")
                }
            }
            XCTAssertEqual(access, "native")
        }
    }

    func testRawOAuthExpiryClaimsAndCredentialCallbackTiming() throws {
        let raw = try json(["access_token":"raw", "refresh_token":"refresh", "expires_in":30, "id_token":"jwt"])
        let copy = try plan(["apiKey":"plain!", "manualOAuthToken":"manual!", "oauthToken":Data(raw.utf8).base64EncodedString()])
        var events: [String] = []
        copy.forEachCredential(now: { events.append("clock"); return self.date }, decodeJWT: { jwt in
            XCTAssertEqual(jwt, "jwt"); events.append("jwt")
            return ["https://api.openai.com/auth": ["chatgpt_account_id":"account", "chatgpt_plan_type":"plan"]]
        }) { credential in
            switch credential {
            case .apiKey: events.append("api")
            case .string: events.append("manual")
            case .oauth(.codex(let token)):
                events.append("oauth"); XCTAssertEqual(token.expireDate, self.date.addingTimeInterval(30))
                XCTAssertEqual(token.lastRefresh, self.date); XCTAssertEqual(token.accountId, "account"); XCTAssertEqual(token.planType, "plan")
            default: XCTFail("Expected Codex token")
            }
        }
        XCTAssertEqual(events, ["api", "manual", "clock", "jwt", "clock", "oauth"])
    }

    func testRawXAIAbsoluteExpiryPrecedesRelativeAndKeepsOptionalMetadata() throws {
        let raw = try json(["access_token":"raw", "expire_at":123000, "expires_in":99,
            "display_name":"first", "displayName":"second", "token_endpoint":"endpoint", "email":"mail", "account_id":"account"])
        let copy = try plan(["oauthToken":Data(raw.utf8).base64EncodedString()], provider: .xAI)
        var clocks = 0
        copy.forEachCredential(now: { clocks += 1; return self.date }, decodeJWT: { _ in nil }) { credential in
            guard case .oauth(.xai(let token)) = credential else { return XCTFail("Expected xAI token") }
            XCTAssertEqual(token.expireDate, Date(timeIntervalSince1970: 123)); XCTAssertEqual(token.displayName, "first")
            XCTAssertEqual(token.tokenEndpoint, "endpoint"); XCTAssertEqual(token.email, "mail"); XCTAssertEqual(token.accountId, "account")
        }
        XCTAssertEqual(clocks, 1)
    }

    func testKimiRequiresNativeDeviceIdentityAndUnsupportedProvidersSkipTokens() throws {
        let native = KimiTokenStorage(accessToken: "native", refreshToken: "refresh", expireDate: date, deviceId: "device", lastRefresh: date)
        let encoded = try JSONEncoder().encode(native).base64EncodedString()
        var count = 0
        try plan(["oauthToken":encoded], provider: .kimiCode).forEachCredential(decodeJWT: { _ in nil }) { credential in
            guard case .oauth(.kimi(let token)) = credential else { return XCTFail("Expected Kimi token") }
            XCTAssertEqual(token.deviceId, "device"); count += 1
        }
        let raw = Data(#"{"access_token":"raw","deviceId":"device"}"#.utf8).base64EncodedString()
        for provider in [ProviderType.kimiCode, .openAIResponses, .openRouter, .apple, .unsupported] {
            try plan(["oauthToken":raw], provider: provider).forEachCredential(decodeJWT: { _ in nil }) { _ in XCTFail("Unsupported raw token") }
        }
        XCTAssertEqual(count, 1)
    }

    func testExportKeepsEmptyCredentialsAndLimitsGeminiExtras() throws {
        for provider in [ProviderType.gemini, .openAI] {
            let instance = ProviderInstance(label: "Provider", providerType: provider, credentialType: .oauth, appendV1Suffix: false)
            let credentials = ProviderShareCodec.Credentials(apiKey: "", manualOAuthToken: "manual", oauthToken: Data([0,255]), oauthEmail: "mail", oauthGcpProject: "project")
            let text = try XCTUnwrap(ProviderShareCodec.encode(instance: instance, entries: [], credentials: credentials))
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String:Any])
            XCTAssertEqual(fields["apiKey"] as? String, ""); XCTAssertEqual(fields["appendV1Suffix"] as? Bool, false)
            XCTAssertEqual(fields["oauthToken"] as? String, Data([0,255]).base64EncodedString())
            XCTAssertEqual(fields["oauthEmail"] != nil, provider == .gemini)
        }
    }
}
