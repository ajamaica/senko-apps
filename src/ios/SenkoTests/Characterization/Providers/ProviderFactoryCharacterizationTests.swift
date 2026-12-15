import Foundation
import XCTest
@testable import Senko

/// Pins how each provider type and credential mode becomes a concrete provider
/// through the three construction entry points (providers spec §3.7; test gap
/// §3.14 6, and 12 for the built-in thinking rules shown per instance):
/// `LLMProviderFactory.makeProvider(for:)`, `AIChatViewModel.makeAgentProvider(for:)`
/// and `AIChatViewModel.makeLLMProvider(for:)`. Their differences are
/// deliberate behaviour today (decision D5), so each is recorded separately.
///
/// Google OAuth (Gemini/Antigravity sign-in and project discovery) is out of
/// scope; Antigravity appears only with no stored project.
@MainActor
final class ProviderFactoryCharacterizationTests: XCTestCase {

    private var ids: [String] = []
    private var savedConsent: Any?

    override func setUp() async throws {
        savedConsent = UserDefaults.standard.object(forKey: AIDataSharingConsent.key)
        AIDataSharingConsent.shared.allow()
    }

    override func tearDown() async throws {
        CharHTTPStub.deactivate()
        for id in ids {
            ProviderConfigStore.shared.removeInstance(id)
            for account in ["api-key", "manual-oauth-token", "oauth-token"] {
                CharKeychain.delete(service: "com.usesenko.app.provider.\(id)", account: account)
            }
        }
        if let savedConsent { UserDefaults.standard.set(savedConsent, forKey: AIDataSharingConsent.key) }
        else { UserDefaults.standard.removeObject(forKey: AIDataSharingConsent.key) }
    }

    private struct Case {
        let name: String
        let type: ProviderType
        let credential: ProviderCredential
        var key: String? = "sk-key"
        var manualToken: String?
        var base: String?
        var appendV1 = true
        var userAgent: String?
        var azure = false
        var modelId = "model-x"
    }

    private func install(_ c: Case) -> ModelEntry {
        let id = "char-fac-\(c.name)"
        ids.append(id)
        ProviderConfigStore.shared.removeInstance(id)
        if let key = c.key { ProviderKeychainHelper.saveAPIKey(key, instanceId: id) }
        if let token = c.manualToken { ProviderKeychainHelper.saveOAuthString(token, instanceId: id, account: "manual-oauth-token") }
        ProviderConfigStore.shared.addInstance(ProviderInstance(
            id: id, label: c.name, providerType: c.type, credentialType: c.credential,
            customBaseURL: c.base, appendV1Suffix: c.appendV1, customUserAgent: c.userAgent, azureMode: c.azure))
        return ModelEntry(providerInstanceId: id, model: LLMModel(id: c.modelId, displayName: c.modelId, provider: c.name))
    }

    private func describe(_ provider: Any?) -> String {
        switch provider {
        case nil: return "nil"
        case let p as OpenAIAgentProvider: return "OpenAIAgent>" + describe(p.provider)
        case let p as AnthropicAgentProvider: return "AnthropicAgent>" + describe(p.provider)
        case let p as GeminiAgentProvider: return "GeminiAgent>" + describe(p.provider)
        case let p as OpenAIProvider:
            let headers = p.extraHeaders.keys.sorted().map { k -> String in
                let v = p.extraHeaders[k] ?? ""
                return "\(k)=\(v == SenkoUserAgent.default ? "<SenkoUA>" : v)"
            }.joined(separator: ",")
            return "OpenAI(base=\(p.customBaseURL ?? "nil") v1=\(p.appendV1Suffix) oauth=\(p.isOAuth) responses=\(p.forceResponsesAPI) chat=\(p.usesChatCompletionsAPI) orCompat=\(p.useOpenRouterCompat) mistral=\(p.isMistral) azure=\(p.isAzure) instance=\(p.providerInstanceId.map { _ in "set" } ?? "nil") account=\(p.codexAccountId ?? "nil") managed=\(p.managedTokenProvider != nil) headers=[\(headers)])"
        case let p as AnthropicProvider:
            return "Anthropic(claudeCode=\(p.isClaudeCode) official=\(p.isOfficialAnthropicEndpoint) betas=\(p.betaHeaders?.joined(separator: ",") ?? "nil"))"
        case let p as GeminiProvider:
            return "Gemini(project=\(p.gcpProjectID ?? "nil"))"
        case is RetiredGoogleProvider: return "RetiredGoogle"
        case is AppleAgentProvider:
            return "Apple"
        default:
            return "\(type(of: provider!))"
        }
    }

    private func row(_ c: Case) async -> String {
        let entry = install(c)
        var factory: String
        do { factory = describe(try await LLMProviderFactory.makeProvider(for: entry)) }
        catch { factory = "throws \(error)" }
        let agent = describe(await AIChatViewModel.makeAgentProvider(for: entry))
        var llm: String
        do { llm = describe(try await AIChatViewModel.makeLLMProvider(for: entry)) }
        catch { llm = "throws \(error)" }
        return "## \(c.name)\n factory: \(factory)\n agent:   \(agent)\n llm:     \(llm)"
    }

    func testConstructionMatrix() async {
        // Any discovery or token call made during construction fails fast.
        CharHTTPStub.activate { _, _ in .fail(.notConnectedToInternet) }
        let cases: [Case] = [
            Case(name: "anthropic-key", type: .anthropic, credential: .apiKey),
            Case(name: "anthropic-key-relay", type: .anthropic, credential: .apiKey, base: "https://relay.example/v1", userAgent: "Relay/1"),
            Case(name: "anthropic-nokey", type: .anthropic, credential: .apiKey, key: nil),
            Case(name: "anthropic-manual", type: .anthropic, credential: .oauth, key: nil, manualToken: "tok"),
            Case(name: "anthropic-oauth", type: .anthropic, credential: .oauth, key: nil),
            Case(name: "gemini-key", type: .gemini, credential: .apiKey),
            Case(name: "openai-key", type: .openAI, credential: .apiKey),
            Case(name: "openai-mistral", type: .openAI, credential: .apiKey, base: "https://api.mistral.ai/v1"),
            Case(name: "openai-azure-ua", type: .openAI, credential: .apiKey, base: "https://x.openai.azure.com", userAgent: "UA/2", azure: true),
            Case(name: "openai-manual", type: .openAI, credential: .oauth, key: nil, manualToken: "tok", base: "https://relay.example"),
            Case(name: "openai-codex", type: .openAI, credential: .oauth, key: nil),
            Case(name: "responses-key-azure", type: .openAIResponses, credential: .apiKey, base: "https://x.openai.azure.com", azure: true),
            Case(name: "responses-codex", type: .openAIResponses, credential: .oauth, key: nil, base: "https://relay.example"),
            Case(name: "openrouter-key", type: .openRouter, credential: .apiKey),
            Case(name: "openrouter-custom", type: .openRouter, credential: .apiKey, base: "https://gw.example/api"),
            Case(name: "xai-key", type: .xAI, credential: .apiKey),
            Case(name: "xai-custom", type: .xAI, credential: .apiKey, base: "https://grok.example/v1", appendV1: true),
            Case(name: "xai-oauth", type: .xAI, credential: .oauth, key: nil),
            Case(name: "kimi-key", type: .kimiCode, credential: .apiKey),
            Case(name: "kimi-oauth", type: .kimiCode, credential: .oauth, key: nil),
            Case(name: "antigravity", type: .antigravity, credential: .oauth, key: nil),
            Case(name: "apple", type: .apple, credential: .apiKey, key: nil),
            Case(name: "unsupported", type: .unsupported, credential: .apiKey),
        ]
        var rows: [String] = []
        for c in cases { rows.append(await row(c)) }
        let missing = ModelEntry(providerInstanceId: "char-fac-missing", model: LLMModel(id: "m", displayName: "m", provider: "x"))
        var factory = ""
        do { factory = describe(try await LLMProviderFactory.makeProvider(for: missing)) } catch { factory = "throws \(error)" }
        var llm = ""
        do { llm = describe(try await AIChatViewModel.makeLLMProvider(for: missing)) } catch { llm = "throws \(error)" }
        rows.append("## missing-instance\n factory: \(factory)\n agent:   \(describe(await AIChatViewModel.makeAgentProvider(for: missing)))\n llm:     \(llm)")
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            ## anthropic-key
             factory: Anthropic(claudeCode=false official=true betas=nil)
             agent:   AnthropicAgent>Anthropic(claudeCode=false official=true betas=nil)
             llm:     Anthropic(claudeCode=false official=true betas=nil)
            ## anthropic-key-relay
             factory: Anthropic(claudeCode=false official=false betas=nil)
             agent:   AnthropicAgent>Anthropic(claudeCode=false official=false betas=nil)
             llm:     Anthropic(claudeCode=false official=false betas=nil)
            ## anthropic-nokey
             factory: Anthropic(claudeCode=false official=true betas=nil)
             agent:   AnthropicAgent>Anthropic(claudeCode=false official=true betas=nil)
             llm:     throws noCredentials
            ## anthropic-manual
             factory: Anthropic(claudeCode=false official=true betas=nil)
             agent:   AnthropicAgent>Anthropic(claudeCode=false official=true betas=nil)
             llm:     Anthropic(claudeCode=false official=true betas=nil)
            ## anthropic-oauth
             factory: Anthropic(claudeCode=true official=true betas=oauth-2025-04-20)
             agent:   AnthropicAgent>Anthropic(claudeCode=true official=true betas=oauth-2025-04-20)
             llm:     Anthropic(claudeCode=true official=true betas=oauth-2025-04-20)
            ## gemini-key
             factory: Gemini(project=nil)
             agent:   GeminiAgent>Gemini(project=nil)
             llm:     Gemini(project=nil)
            ## openai-key
             factory: OpenAI(base=nil v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=set account=nil managed=false headers=[User-Agent=<SenkoUA>])
             agent:   OpenAIAgent>OpenAI(base=nil v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=set account=nil managed=false headers=[User-Agent=<SenkoUA>])
             llm:     OpenAI(base=nil v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
            ## openai-mistral
             factory: OpenAI(base=https://api.mistral.ai/v1 v1=true oauth=false responses=false chat=true orCompat=true mistral=true azure=false instance=set account=nil managed=false headers=[User-Agent=<SenkoUA>])
             agent:   OpenAIAgent>OpenAI(base=https://api.mistral.ai/v1 v1=true oauth=false responses=false chat=true orCompat=true mistral=true azure=false instance=set account=nil managed=false headers=[User-Agent=<SenkoUA>])
             llm:     OpenAI(base=https://api.mistral.ai/v1 v1=true oauth=false responses=false chat=true orCompat=true mistral=true azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
            ## openai-azure-ua
             factory: OpenAI(base=https://x.openai.azure.com v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=true instance=set account=nil managed=false headers=[User-Agent=UA/2])
             agent:   OpenAIAgent>OpenAI(base=https://x.openai.azure.com v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=true instance=set account=nil managed=false headers=[User-Agent=UA/2])
             llm:     OpenAI(base=https://x.openai.azure.com v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=UA/2])
            ## openai-manual
             factory: OpenAI(base=https://relay.example v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=set account=nil managed=false headers=[User-Agent=<SenkoUA>])
             agent:   OpenAIAgent>OpenAI(base=https://relay.example v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=set account=nil managed=false headers=[User-Agent=<SenkoUA>])
             llm:     OpenAI(base=https://relay.example v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
            ## openai-codex
             factory: OpenAI(base=nil v1=true oauth=true responses=false chat=false orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
             agent:   OpenAIAgent>OpenAI(base=nil v1=true oauth=true responses=false chat=false orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
             llm:     OpenAI(base=nil v1=true oauth=true responses=false chat=false orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
            ## responses-key-azure
             factory: OpenAI(base=https://x.openai.azure.com v1=true oauth=false responses=true chat=false orCompat=false mistral=false azure=true instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
             agent:   OpenAIAgent>OpenAI(base=https://x.openai.azure.com v1=true oauth=false responses=true chat=false orCompat=false mistral=false azure=true instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
             llm:     OpenAI(base=https://x.openai.azure.com v1=true oauth=false responses=true chat=false orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
            ## responses-codex
             factory: OpenAI(base=https://relay.example v1=true oauth=true responses=true chat=false orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
             agent:   OpenAIAgent>OpenAI(base=https://relay.example v1=true oauth=true responses=true chat=false orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
             llm:     OpenAI(base=https://relay.example v1=true oauth=true responses=true chat=false orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
            ## openrouter-key
             factory: OpenAI(base=https://openrouter.ai/api v1=true oauth=false responses=false chat=true orCompat=true mistral=false azure=false instance=nil account=nil managed=false headers=[HTTP-Referer=https://senko.computer,User-Agent=<SenkoUA>,X-Title=Senko App])
             agent:   OpenAIAgent>OpenAI(base=https://openrouter.ai/api v1=true oauth=false responses=false chat=true orCompat=true mistral=false azure=false instance=nil account=nil managed=false headers=[HTTP-Referer=https://senko.computer,User-Agent=<SenkoUA>,X-Title=Senko App])
             llm:     OpenAI(base=https://openrouter.ai/api v1=true oauth=false responses=false chat=true orCompat=true mistral=false azure=false instance=nil account=nil managed=false headers=[HTTP-Referer=https://senko.computer,User-Agent=<SenkoUA>,X-Title=Senko App])
            ## openrouter-custom
             factory: OpenAI(base=https://gw.example/api v1=false oauth=false responses=false chat=true orCompat=true mistral=false azure=false instance=nil account=nil managed=false headers=[HTTP-Referer=https://senko.computer,User-Agent=<SenkoUA>,X-Title=Senko App])
             agent:   OpenAIAgent>OpenAI(base=https://gw.example/api v1=false oauth=false responses=false chat=true orCompat=true mistral=false azure=false instance=nil account=nil managed=false headers=[HTTP-Referer=https://senko.computer,User-Agent=<SenkoUA>,X-Title=Senko App])
             llm:     OpenAI(base=https://gw.example/api v1=false oauth=false responses=false chat=true orCompat=true mistral=false azure=false instance=nil account=nil managed=false headers=[HTTP-Referer=https://senko.computer,User-Agent=<SenkoUA>,X-Title=Senko App])
            ## xai-key
             factory: OpenAI(base=https://api.x.ai/v1 v1=false oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
             agent:   OpenAIAgent>OpenAI(base=https://api.x.ai/v1 v1=false oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
             llm:     OpenAI(base=https://api.x.ai/v1 v1=false oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
            ## xai-custom
             factory: OpenAI(base=https://grok.example/v1 v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
             agent:   OpenAIAgent>OpenAI(base=https://grok.example/v1 v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
             llm:     OpenAI(base=https://grok.example/v1 v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
            ## xai-oauth
             factory: OpenAI(base=https://api.x.ai/v1 v1=false oauth=true responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
             agent:   OpenAIAgent>OpenAI(base=https://api.x.ai/v1 v1=false oauth=true responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
             llm:     OpenAI(base=https://api.x.ai/v1 v1=false oauth=true responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
            ## kimi-key
             factory: OpenAI(base=https://api.kimi.com/coding v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
             agent:   OpenAIAgent>OpenAI(base=https://api.kimi.com/coding v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
             llm:     OpenAI(base=https://api.kimi.com/coding v1=true oauth=false responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[User-Agent=<SenkoUA>])
            ## kimi-oauth
             factory: OpenAI(base=https://api.kimi.com/coding v1=true oauth=true responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
             agent:   OpenAIAgent>OpenAI(base=https://api.kimi.com/coding v1=true oauth=true responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
             llm:     OpenAI(base=https://api.kimi.com/coding v1=true oauth=true responses=false chat=true orCompat=false mistral=false azure=false instance=nil account=nil managed=false headers=[])
            ## antigravity
             factory: RetiredGoogle
             agent:   RetiredGoogle
             llm:     RetiredGoogle
            ## apple
             factory: Apple
             agent:   Apple
             llm:     Apple
            ## unsupported
             factory: throws voiceOnlyProvider
             agent:   AnthropicAgent>Anthropic(claudeCode=false official=true betas=nil)
             llm:     throws noCredentials
            ## missing-instance
             factory: throws noInstance
             agent:   AnthropicAgent>Anthropic(claudeCode=false official=true betas=nil)
             llm:     throws noCredentials
            """#, "factory-matrix")
    }

    // MARK: Gap 12 — built-in thinking rules listed for an instance

    func testBuiltInRulesForDisplay() {
        var rows: [String] = []
        let bases: [(String, String?, [String])] = [
            ("openrouter", "https://openrouter.ai/api", []),
            ("ark", "https://ark.cn-beijing.volces.com/api/v3", ["deepseek-v3-1"]),
            ("mistral", "https://api.mistral.ai/v1", ["magistral-medium"]),
            ("dashscope", "https://dashscope.aliyuncs.com/compatible-mode/v1", ["qwen3-max", "glm-4.6"]),
        ]
        for (name, base, models) in bases {
            let entry = install(Case(name: "rules-\(name)", type: .openAI, credential: .apiKey, base: base))
            for m in models {
                _ = ProviderConfigStore.shared.addEntry(ModelEntry(providerInstanceId: entry.providerInstanceId,
                                                                   model: LLMModel(id: m, displayName: m, provider: name)))
            }
            let rules = ThinkingRuleResolver.builtInRulesForDisplay(instanceId: entry.providerInstanceId)
            rows.append("## \(name) models=\(models)\n" + rules.map { " \($0.label) | \($0.scope.persistedKind):\($0.scope.persistedPattern ?? "*")" }.joined(separator: "\n"))
        }
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            ## openrouter models=[]
             openrouter | allModels:*
             openai-native | modelPattern:o1*
             openai-native | modelPattern:o3*
             openai-native | modelPattern:o4*
             openai-native | modelPattern:gpt-5*
             openai-native | modelPattern:gpt-4*
             qwen-root-only | modelPattern:*qwen*
             deepseek-v4-official | modelPattern:*deepseek-v4*
             openai-compatible-default | allModels:*
            ## ark models=["deepseek-v3-1"]
             unified-gateway(ark|azure|venice) | allModels:*
             openai-compatible-default | allModels:*
            ## mistral models=["magistral-medium"]
             mistral-official | allModels:*
             openai-compatible-default | allModels:*
            ## dashscope models=["qwen3-max", "glm-4.6"]
             qwen-dashscope | modelPattern:*qwen*
             openai-compatible-default | allModels:*
            """#, "factory-builtin-rules")
    }
}
