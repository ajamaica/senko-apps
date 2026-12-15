import XCTest
@testable import Senko

final class ProviderDiscoveryCatalogTests: XCTestCase {
    func testEndpointDecorationSnapshots() async throws {
        var observed: [String] = []
        for base in ["https://relay.test/root/v1?x=1#f", "https://relay.test/root/v1///", "https://relay.test/v1/models?x=1", "https://relay.test/a b/", ""] {
            for append in [true, false] {
                var requestURL = ""
                let dependencies = ModelDiscoveryDependencies(transport: { request in
                    requestURL = request.url!.absoluteString
                    return (Data(#"{"data":[],"models":[]}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }, cache: .init(load: { _ in nil }, save: { _, _ in }), enrich: { $0 })
                for provider in ["openai", "anthropic", "gemini"] {
                    switch provider {
                    case "openai": _ = try await OpenAIModelsAPI.fetchModels(apiKey: "key", baseURL: base, appendV1Suffix: append, dependencies: dependencies)
                    case "anthropic": _ = try await AnthropicModelsAPI.fetchModels(apiKey: "key", baseURL: base, appendV1Suffix: append, dependencies: dependencies)
                    default: _ = try await GeminiModelsAPI.fetchModels(apiKey: "key", customBaseURL: base, dependencies: dependencies)
                    }
                    observed.append("ENDPOINT " + provider + " " + String(append) + " " + base + " -> " + requestURL)
                }
            }
        }
        XCTAssertEqual(observed.joined(separator: "\n"), #"""
        ENDPOINT openai true https://relay.test/root/v1?x=1#f -> https://relay.test/root/v1/v1/models?x=1#f
        ENDPOINT anthropic true https://relay.test/root/v1?x=1#f -> https://relay.test/root/v1/v1/models?x=1&limit=512#f
        ENDPOINT gemini true https://relay.test/root/v1?x=1#f -> https://relay.test/root/v1/models?x=1#f
        ENDPOINT openai false https://relay.test/root/v1?x=1#f -> https://relay.test/root/v1/models?x=1#f
        ENDPOINT anthropic false https://relay.test/root/v1?x=1#f -> https://relay.test/root/v1/models?x=1&limit=512#f
        ENDPOINT gemini false https://relay.test/root/v1?x=1#f -> https://relay.test/root/v1/models?x=1#f
        ENDPOINT openai true https://relay.test/root/v1/// -> https://relay.test/root/v1/models
        ENDPOINT anthropic true https://relay.test/root/v1/// -> https://relay.test/root/v1/models?limit=512
        ENDPOINT gemini true https://relay.test/root/v1/// -> https://relay.test/root/v1/models
        ENDPOINT openai false https://relay.test/root/v1/// -> https://relay.test/root/v1/models
        ENDPOINT anthropic false https://relay.test/root/v1/// -> https://relay.test/root/v1/models?limit=512
        ENDPOINT gemini false https://relay.test/root/v1/// -> https://relay.test/root/v1/models
        ENDPOINT openai true https://relay.test/v1/models?x=1 -> https://relay.test/v1/models/v1/models?x=1
        ENDPOINT anthropic true https://relay.test/v1/models?x=1 -> https://relay.test/v1/models/v1/models?x=1&limit=512
        ENDPOINT gemini true https://relay.test/v1/models?x=1 -> https://relay.test/v1/models/models?x=1
        ENDPOINT openai false https://relay.test/v1/models?x=1 -> https://relay.test/v1/models/models?x=1
        ENDPOINT anthropic false https://relay.test/v1/models?x=1 -> https://relay.test/v1/models/models?x=1&limit=512
        ENDPOINT gemini false https://relay.test/v1/models?x=1 -> https://relay.test/v1/models/models?x=1
        ENDPOINT openai true https://relay.test/a b/ -> https://relay.test/a%20b/v1/models
        ENDPOINT anthropic true https://relay.test/a b/ -> https://relay.test/a%20b/v1/models?limit=512
        ENDPOINT gemini true https://relay.test/a b/ -> https://relay.test/a%20b/models
        ENDPOINT openai false https://relay.test/a b/ -> https://relay.test/a%20b/models
        ENDPOINT anthropic false https://relay.test/a b/ -> https://relay.test/a%20b/models?limit=512
        ENDPOINT gemini false https://relay.test/a b/ -> https://relay.test/a%20b/models
        ENDPOINT openai true  -> /v1/models
        ENDPOINT anthropic true  -> /v1/models?limit=512
        ENDPOINT gemini true  -> /models
        ENDPOINT openai false  -> /models
        ENDPOINT anthropic false  -> /models?limit=512
        ENDPOINT gemini false  -> /models
        """#)
    }

    func testBuiltInCatalogSnapshot() throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(String(decoding: try encoder.encode(XAIModelsAPI.allModels), as: UTF8.self), #"[{"displayName":"Grok 4.5","id":"grok-4.5","provider":"xAI"},{"displayName":"Grok 4.3","id":"grok-4.3","provider":"xAI"},{"displayName":"Grok 4.20 Reasoning","id":"grok-4.20-0309-reasoning","provider":"xAI"},{"displayName":"Grok 4.20","id":"grok-4.20-0309-non-reasoning","provider":"xAI"},{"displayName":"Grok 4.20 Multi-Agent","id":"grok-4.20-multi-agent-0309","provider":"xAI"},{"displayName":"Grok Build 0.1","id":"grok-build-0.1","provider":"xAI"},{"displayName":"Grok 3 Mini","id":"grok-3-mini","provider":"xAI"},{"displayName":"Grok 3 Mini Fast","id":"grok-3-mini-fast","provider":"xAI"},{"displayName":"Grok Composer 2.5 Fast","id":"grok-composer-2.5-fast","provider":"xAI"},{"displayName":"Grok 4 Fast","id":"grok-4-fast","provider":"xAI"},{"displayName":"Grok 4 Fast (Non-Reasoning)","id":"grok-4-fast-non-reasoning","provider":"xAI"},{"displayName":"Grok Code Fast 1","id":"grok-code-fast-1","provider":"xAI"}]"#)
        XCTAssertEqual(String(decoding: try encoder.encode(KimiModelsAPI.allModels), as: UTF8.self), #"[{"displayName":"Kimi K3","id":"kimi-k3","provider":"Kimi"},{"displayName":"Kimi K2","id":"kimi-k2","provider":"Kimi"}]"#)
        XCTAssertEqual(KimiModelsAPI.defaultModelId, "kimi-k3")
    }
}
