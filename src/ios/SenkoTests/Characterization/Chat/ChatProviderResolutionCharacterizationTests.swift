import XCTest
@testable import Senko

/// Chat spec part B (§B.4, test gaps B.13 14–16): primary model resolution,
/// regenerate-title candidates, and the lightweight provider built for each
/// provider type (base URL, `/v1` handling, headers, credential source).
@MainActor
final class ChatProviderResolutionCharacterizationTests: XCTestCase {
    private typealias G = ProviderGraph
    private let fx = SharedSessionFixture()
    private var swap: SharedProviderConfigSwap?
    private var keychainInstances: [String] = []
    private var savedConsent: Any?

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        savedConsent = UserDefaults.standard.object(forKey: AIDataSharingConsent.key)
        AIDataSharingConsent.shared.allow()
    }

    override func tearDown() async throws {
        for id in keychainInstances {
            ProviderKeychainHelper.deleteAPIKey(instanceId: id)
            ProviderKeychainHelper.deleteOAuthString(instanceId: id, account: "manual-oauth-token")
        }
        keychainInstances = []
        await fx.cleanUp()
        swap?.restore()
        swap = nil
        if let savedConsent { UserDefaults.standard.set(savedConsent, forKey: AIDataSharingConsent.key) }
        else { UserDefaults.standard.removeObject(forKey: AIDataSharingConsent.key) }
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    // MARK: - resolveCurrentEntry

    func testGroupBindingSkipsAMemberWhoseProviderWasDisabled() async {
        let a = G.instance("A"), b = G.instance("B")
        let ea = G.entry(a, model: "char-a"), eb = G.entry(b, model: "char-b")
        let group = G.group("Pair", members: [ea, eb])
        swap = SharedProviderConfigSwap(G.config(instances: [a, b], entries: [ea, eb], groups: [group]))
        let sid = await fx.makeSession(modelId: "char-a")
        ProviderConfigStore.shared.setBinding(
            SessionModelBinding(sessionId: sid, primarySource: .group(groupId: group.id, resolvedEntryId: ea.id)), for: sid)
        let vm = AIChatViewModel()
        vm.sessionId = sid
        XCTAssertEqual(vm.resolveCurrentEntry()?.id, ea.id)

        var disabled = a
        disabled.isEnabled = false
        var config = ProviderConfigStore.shared.config
        config.instances = config.instances.map { $0.id == a.id ? disabled : $0 }
        ProviderConfigStore.shared.applyConfig(config)
        XCTAssertEqual(vm.resolveCurrentEntry()?.id, eb.id, "the router's next member")
    }

    func testDirectBindingToADeletedEntryFallsBackToTheDefaultGroup() async {
        let a = G.instance("A")
        let ea = G.entry(a, model: "char-default")
        let group = G.group("Default", members: [ea])
        swap = SharedProviderConfigSwap(G.config(instances: [a], entries: [ea], groups: [group], primary: group.id))
        let sid = await fx.makeSession(modelId: "")
        ProviderConfigStore.shared.setBinding(
            SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: "gone")), for: sid)
        let vm = AIChatViewModel()
        vm.sessionId = sid
        XCTAssertEqual(vm.resolveCurrentEntry()?.id, ea.id)
        let draft = AIChatViewModel()
        XCTAssertEqual(draft.resolveCurrentEntry()?.id, ea.id, "no session → default group")
    }

    func testSessionModelIdPrefersTheCredentialedDefaultGroupMember() async {
        let noKey = G.instance("NoKey", type: .anthropic)
        let apple = G.instance("Apple")
        let e1 = G.entry(noKey, model: "char-shared"), e2 = G.entry(apple, model: "char-shared")
        let group = G.group("Default", members: [e1, e2])
        swap = SharedProviderConfigSwap(G.config(instances: [noKey, apple], entries: [e1, e2], groups: [group], primary: group.id))
        let vm = AIChatViewModel()
        vm.sessionId = await fx.makeSession(modelId: "char-shared")
        vm.cachedSessionModelId = "char-shared"
        XCTAssertEqual(vm.resolveCurrentEntry()?.id, e2.id)
    }

    func testACredentialChangeInvalidatesTheResolveCache() async {
        let first = G.instance("First", type: .anthropic), second = G.instance("Second", type: .anthropic)
        keychainInstances = [first.id, second.id]
        let e1 = G.entry(first, model: "char-key"), e2 = G.entry(second, model: "char-key")
        let group = G.group("Default", members: [e1, e2])
        swap = SharedProviderConfigSwap(G.config(instances: [first, second], entries: [e1, e2], groups: [group], primary: group.id))
        let vm = AIChatViewModel()
        vm.sessionId = await fx.makeSession(modelId: "char-key")
        vm.cachedSessionModelId = "char-key"
        XCTAssertEqual(vm.resolveCurrentEntry()?.id, e1.id, "no credentials: first in-group candidate")
        XCTAssertEqual(vm.resolveCurrentEntry()?.id, e1.id)

        let before = ProviderConfigStore.shared.authRevision
        ProviderKeychainHelper.saveAPIKey("sk-char", instanceId: second.id)
        await settle()
        XCTAssertNotEqual(ProviderConfigStore.shared.authRevision, before)
        XCTAssertEqual(vm.resolveCurrentEntry()?.id, e2.id, "a new auth revision re-walks")
    }

    // MARK: - Title candidates

    func testRegenerateTitleCandidatesOrderAndFilter() async {
        let apple = G.instance("Apple")
        let tts = G.entry(apple, model: "tts-1"), embed = G.entry(apple, model: "text-embedding-3")
        let chat = G.entry(apple, model: "gpt-4o"), sub = G.entry(apple, model: "char-sub")
        let primary = G.entry(apple, model: "char-primary"), other = G.entry(apple, model: "char-other")
        let hidden = G.entry(apple, model: "char-hidden", hidden: true)
        let group = G.group("Default", members: [chat])
        swap = SharedProviderConfigSwap(G.config(instances: [apple], entries: [tts, embed, other, chat, sub, primary, hidden],
                                                 groups: [group], primary: group.id))
        let sid = await fx.makeSession(modelId: "char-primary")
        ProviderConfigStore.shared.setBinding(
            SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: primary.id),
                                subModelSource: .directEntry(modelEntryId: sub.id)), for: sid)
        let ids = await AIChatViewModel.regenerateTitleCandidates(sessionId: sid).map(\.model.id)
        XCTAssertEqual(ids, ["char-sub", "char-primary", "gpt-4o", "char-other"])

        let unbound = await fx.makeSession(modelId: "char-other")
        let fallback = await AIChatViewModel.regenerateTitleCandidates(sessionId: unbound).map(\.model.id)
        XCTAssertEqual(fallback, ["char-other", "gpt-4o", "char-primary", "char-sub"],
                       "unbound: the row's model, then the default group, then the rest in store order")
    }

    // MARK: - makeLLMProvider

    private func build(_ type: ProviderType, base: String? = nil, credential: ProviderCredential = .apiKey,
                       apiKey: String? = "sk-test", manualToken: String? = nil, appendV1: Bool? = nil) async throws -> any LLMProvider {
        var inst = ProviderInstance(id: "char-inst-\(UUID().uuidString.prefix(8))", label: "x", providerType: type,
                                    credentialType: credential, isEnabled: true)
        inst.customBaseURL = base
        if let appendV1 { inst.appendV1Suffix = appendV1 }
        keychainInstances.append(inst.id)
        if let apiKey { ProviderKeychainHelper.saveAPIKey(apiKey, instanceId: inst.id) }
        if let manualToken { ProviderKeychainHelper.saveOAuthString(manualToken, instanceId: inst.id, account: "manual-oauth-token") }
        let entry = G.entry(inst, model: "char-model")
        swap?.restore()
        swap = SharedProviderConfigSwap(G.config(instances: [inst], entries: [entry]))
        return try await AIChatViewModel.makeLLMProvider(for: entry)
    }

    private func built<T>(_ type: T.Type, _ provider: ProviderType, base: String? = nil,
                          credential: ProviderCredential = .apiKey, apiKey: String? = "sk-test",
                          manualToken: String? = nil) async throws -> T {
        let p = try await build(provider, base: base, credential: credential, apiKey: apiKey, manualToken: manualToken)
        return try XCTUnwrap(p as? T, "\(Swift.type(of: p))")
    }

    func testOpenRouterDefaultsAndAttributionHeaders() async throws {
        let p = try await built(OpenAIProvider.self, .openRouter)
        XCTAssertEqual(p.customBaseURL, "https://openrouter.ai/api")
        XCTAssertTrue(p.appendV1Suffix)
        XCTAssertEqual(p.extraHeaders["HTTP-Referer"], "https://senko.computer")
        XCTAssertEqual(p.extraHeaders["X-Title"], "Senko App")
        XCTAssertTrue(p.extraHeaders["User-Agent"]?.hasPrefix("Senko/") ?? false, "the app UA is applied: \(p.extraHeaders)")
        XCTAssertEqual(Set(p.extraHeaders.keys), ["HTTP-Referer", "X-Title", "User-Agent"])
        XCTAssertTrue(p.useOpenRouterCompat)

        let custom = try await built(OpenAIProvider.self, .openRouter, base: "https://or.example/api")
        XCTAssertEqual(custom.customBaseURL, "https://or.example/api")
        XCTAssertFalse(custom.appendV1Suffix, "/v1 is appended only for the default base")
    }

    func testKimiAndXAIBaseURLs() async throws {
        let kimi = try await built(OpenAIProvider.self, .kimiCode)
        XCTAssertEqual(kimi.customBaseURL, "https://api.kimi.com/coding")
        XCTAssertTrue(kimi.appendV1Suffix)

        let xai = try await built(OpenAIProvider.self, .xAI)
        XCTAssertEqual(xai.customBaseURL, "https://api.x.ai/v1")
        XCTAssertFalse(xai.appendV1Suffix)
    }

    func testOpenAIWithAMistralBaseTurnsOnMistralMode() async throws {
        let mistral = try await built(OpenAIProvider.self, .openAI, base: "https://api.MISTRAL.ai")
        XCTAssertTrue(mistral.isMistral)
        XCTAssertTrue(mistral.useOpenRouterCompat)
        let plain = try await built(OpenAIProvider.self, .openAI, base: "https://api.example.com")
        XCTAssertFalse(plain.isMistral)
        XCTAssertFalse(plain.useOpenRouterCompat)
    }

    func testResponsesIsForced() async throws {
        let p = try await built(OpenAIProvider.self, .openAIResponses)
        XCTAssertTrue(p.forceResponsesAPI)
    }

    func testMissingKeyOrUnsupportedTypeThrowsNoCredentials() async {
        for type in [ProviderType.anthropic, .openAI, .openRouter, .xAI, .kimiCode, .gemini, .openAIResponses, .unsupported] {
            do {
                _ = try await build(type, apiKey: nil)
                XCTFail("\(type) built without a key")
            } catch {
                XCTAssertEqual("\(error)", "\(LLMProviderError.noCredentials)", "\(type)")
            }
        }
    }

    func testManualOAuthTokenIsPreferredOverTheOAuthManager() async throws {
        let anthropic = try await built(AnthropicProvider.self, .anthropic, credential: .oauth, apiKey: nil, manualToken: "tok")
        XCTAssertFalse(anthropic.isClaudeCode, "manual token, not the Claude OAuth session")
        let anthropicOAuth = try await built(AnthropicProvider.self, .anthropic, credential: .oauth, apiKey: nil)
        XCTAssertTrue(anthropicOAuth.isClaudeCode)

        for type in [ProviderType.openAI, .openAIResponses] {
            let p = try await built(OpenAIProvider.self, type, credential: .oauth, apiKey: nil, manualToken: "tok")
            guard case .apiKey(let key) = p.authMode else { return XCTFail("\(type): expected the manual token as a key") }
            XCTAssertEqual(key, "tok")
            let o = try await built(OpenAIProvider.self, type, credential: .oauth, apiKey: nil)
            guard case .oauth = o.authMode else { return XCTFail("\(type): expected the OAuth manager") }
        }
        let gemini = try await build(.gemini, credential: .oauth, apiKey: nil, manualToken: "tok")
        XCTAssertTrue(gemini is GeminiProvider)
    }

    func testAppleNeedsNoKey() async throws {
        let p = try await build(.apple, apiKey: nil)
        XCTAssertTrue(p is AppleAgentProvider, "\(type(of: p))")
    }
}
