import XCTest
@testable import Senko

@MainActor
final class ProviderModelLoaderTests: XCTestCase {
    private typealias Loader = ProviderModelLoader
    private final class Harness {
        var key: String? = "key"
        var manual: String?
        var project: String?
        var tokenError: Error?
        var fetchError: Error?
        var models = [LLMModel(id: "live", displayName: "Live", provider: "test")]
        var catalogModels: [LLMModel] = []
        var builtInModels: [LLMModel] = []
        var requests: [Loader.Request] = []
        var events: [String] = []
        var logs: [String] = []
        var loader: Loader {
            Loader(dependencies: .init(apiKey: { id in self.events.append("key:"+id); return self.key },
                manualToken: { id in self.events.append("manual:"+id); return self.manual },
                accessToken: { type, id in
                    self.events.append("token:\(type.rawValue):\(id)")
                    if let error = self.tokenError { throw error }
                    return "managed"
                }, projectID: { type, id in self.events.append("project:\(type.rawValue):\(id)"); return self.project },
                fetch: { request in
                    self.events.append("fetch"); self.requests.append(request)
                    if let error = self.fetchError { throw error }
                    return self.models
                }, apple: { self.events.append("apple"); return self.models },
                codex: { self.events.append("codex"); return self.models },
                builtIn: { type in self.events.append("builtIn:"+type.rawValue); return self.builtInModels },
                enrich: { models in self.events.append("enrich"); return models },
                catalog: { base in self.events.append("catalog:"+base); return self.catalogModels },
                log: { self.logs.append($0) }))
        }
    }
    private struct Failure: LocalizedError { var errorDescription: String? { "unavailable" } }
    private func instance(_ type: ProviderType = .openAI, _ credential: ProviderCredential = .apiKey,
                          base: String? = "https://relay.example", append: Bool = false) -> ProviderInstance {
        ProviderInstance(id: "p", label: "Test", providerType: type, credentialType: credential,
            customBaseURL: base, appendV1Suffix: append, customUserAgent: "  relay-agent  ")
    }
    private func options(base: String? = "https://relay.example", append: Bool = false,
                         ua: String? = "relay-agent") -> Loader.Options {
        .init(baseURL: base, appendV1: append, forceRefresh: true, userAgent: ua)
    }

    func testOfficialNamesOutsideTheHostCannotEnableFallback() async throws {
        for base in ["https://relay.example/api.openai.com", "https://api.openai.com.relay.example",
                     "https://relay.example/?host=chatgpt.com", "https://openrouter.ai@relay.example",
                     "not a URL", "api.openai.com/v1"] {
            let h = Harness(); h.fetchError = Failure(); h.catalogModels = h.models; h.builtInModels = h.models
            let value = instance(base: base)
            XCTAssertTrue(Loader.isThirdParty(value), base)
            do { _ = try await h.loader.fetchWithFallback(value); XCTFail(base) }
            catch ModelRefreshError.modelsDevNoMatch(let warnings) {
                XCTAssertEqual(warnings, ["API fetch failed: unavailable"])
            }
            XCTAssertEqual(h.events, ["key:p", "fetch"])
        }
        for base in [nil, " ", "https://API.OPENAI.COM/v1", "https://chatgpt.com", "https://openrouter.ai/api"] as [String?] {
            XCTAssertFalse(Loader.isThirdParty(instance(base: base)))
        }
    }

    func testAPIKeyRoutesPreserveAllRequestOptions() async throws {
        let cases: [(ProviderType, Loader.Request)] = [
            (.openAI, .openAI("key", options())), (.openAIResponses, .openAI("key", options())),
            (.xAI, .openAI("key", options())), (.kimiCode, .openAI("key", options())),
            (.anthropic, .anthropic(.key("key"), options())),
            (.gemini, .geminiKey("key", baseURL: "https://relay.example", forceRefresh: true)),
            (.openRouter, .openRouter("key", forceRefresh: true))
        ]
        for (type, expected) in cases {
            let h = Harness(); let result = try await h.loader.fetch(instance(type), forceRefresh: true)
            XCTAssertEqual(result, h.models); XCTAssertEqual(h.requests, [expected])
            XCTAssertEqual(h.events, ["key:p", "fetch"])
        }
    }

    func testMissingKeysStopBeforeFallbackButEmptyKeysRemainValid() async throws {
        for type in [ProviderType.openAI, .openAIResponses, .anthropic, .gemini, .openRouter, .xAI, .kimiCode] {
            let h = Harness(); h.key = nil
            do { _ = try await h.loader.fetchWithFallback(instance(type)); XCTFail(type.rawValue) }
            catch ModelRefreshError.noCredential {}
            XCTAssertEqual(h.events, ["key:p"])
            h.key = ""; h.events = []
            _ = try await h.loader.fetch(instance(type))
            XCTAssertEqual(h.events, ["key:p", "fetch"]); XCTAssertEqual(h.requests.count, 1)
        }
    }

    func testManualOAuthRoutesBypassManagedTokensAndAPIKeys() async throws {
        let cases: [(ProviderType, Loader.Request)] = [
            (.openAI, .openAI("", options())), (.xAI, .openAI("", options())),
            (.anthropic, .anthropic(.manual(""), options())),
            (.gemini, .geminiKey("", baseURL: "https://relay.example", forceRefresh: true)),
            (.openRouter, .openRouter("", forceRefresh: true))
        ]
        for (type, expected) in cases {
            let h = Harness(); h.manual = ""; h.key = nil; h.tokenError = Failure()
            _ = try await h.loader.fetch(instance(type, .oauth), forceRefresh: true)
            XCTAssertEqual(h.requests, [expected]); XCTAssertEqual(h.events, ["manual:p", "fetch"])
        }
    }

    func testManagedOAuthOptionsAndProjectReadOrdering() async throws {
        let cases: [(ProviderType, Loader.Request, [String])] = [
            (.anthropic, .anthropic(.managed("managed"), options(ua: nil)), ["manual:p", "token:anthropic:p", "fetch"]),
            (.gemini, .geminiOAuth("managed", project: "", baseURL: "https://relay.example"), ["manual:p", "token:gemini:p", "project:gemini:p", "fetch"]),
            (.antigravity, .antigravity("managed", project: "", forceRefresh: true), ["token:antigravity:p", "project:antigravity:p", "fetch"]),
            (.xAI, .openAI("managed", options(ua: nil)), ["manual:p", "token:xAI:p", "fetch"]),
            (.kimiCode, .openAI("managed", options(ua: nil)), ["token:kimiCode:p", "fetch"])
        ]
        for (type, expected, events) in cases {
            let h = Harness()
            _ = try await h.loader.fetch(instance(type, .oauth), forceRefresh: true)
            XCTAssertEqual(h.requests, [expected]); XCTAssertEqual(h.events, events)
            let failed = Harness(); failed.tokenError = Failure()
            do { _ = try await failed.loader.fetch(instance(type, .oauth)); XCTFail(type.rawValue) } catch is Failure {}
            XCTAssertFalse(failed.events.contains { $0.hasPrefix("project:") || $0 == "fetch" })
        }
    }

    func testProviderDefaultBasesAndSuffixesIgnoreCustomSuffixWhenBaseAbsent() async throws {
        for (type, base, append) in [(ProviderType.xAI, "https://api.x.ai/v1", false), (.kimiCode, "https://api.kimi.com/coding", true)] {
            for suffix in [false, true] {
                let h = Harness()
                _ = try await h.loader.fetch(instance(type, base: " \n ", append: suffix), forceRefresh: true)
                XCTAssertEqual(h.requests, [.openAI("key", options(base: base, append: append, ua: nil))])
            }
        }
    }

    func testStaticCatalogRoutesAvoidCredentialsAndKeepEnrichmentPolicy() async throws {
        let cases: [(ProviderType, ProviderCredential, [String])] = [
            (.apple, .apiKey, ["apple"]), (.apple, .oauth, ["apple"]),
            (.unsupported, .oauth, []), (.unsupported, .apiKey, []),
            (.antigravity, .apiKey, ["builtIn:antigravity", "enrich"]),
            (.openAIResponses, .oauth, ["builtIn:openAIResponses", "enrich"]),
            (.openAI, .oauth, ["manual:p", "codex"])
        ]
        for (type, credential, events) in cases {
            let h = Harness(); h.key = nil; h.tokenError = Failure()
            _ = try await h.loader.fetch(instance(type, credential), forceRefresh: true)
            XCTAssertEqual(h.events, events); XCTAssertTrue(h.requests.isEmpty)
        }
        let h = Harness()
        _ = try await h.loader.fetch(instance(.openRouter, .oauth), forceRefresh: true)
        XCTAssertEqual(h.events, ["manual:p", "key:p", "fetch"])
    }

    func testSuccessfulAPIRetainsDuplicatesAndMetadataWithoutFallback() async throws {
        let h = Harness(); var m = h.models[0]; m.contextWindow = 123; m.reasoningEffortValues = ["low", "high"]
        h.models = [m, m]
        let result = try await h.loader.fetchWithFallback(instance())
        XCTAssertEqual(result.models, [m, m]); XCTAssertEqual(result.source, "api"); XCTAssertEqual(result.warnings, [])
        XCTAssertEqual(h.events, ["key:p", "fetch"]); XCTAssertTrue(h.logs.isEmpty)
    }

    func testEmptyCustomAPIStillUsesItsMatchingCatalogButNeverBuiltIns() async throws {
        let h = Harness(); h.catalogModels = h.models; h.builtInModels = h.models; h.models = []
        let result = try await h.loader.fetchWithFallback(instance())
        XCTAssertEqual(result.source, "models.dev"); XCTAssertEqual(result.models, h.catalogModels)
        XCTAssertEqual(result.warnings, ["API returned empty model list"])
        XCTAssertEqual(h.events, ["key:p", "fetch", "catalog:https://relay.example"])
        h.catalogModels = []; h.events = []
        do { _ = try await h.loader.fetchWithFallback(instance()); XCTFail("Must preserve existing entries") }
        catch ModelRefreshError.modelsDevNoMatch(let warnings) {
            XCTAssertEqual(warnings, ["API returned empty model list", "models.dev: no match for baseURL https://relay.example"])
        }
        XCTAssertFalse(h.events.contains("enrich"))
    }

    func testOfficialFallbackOrderDiagnosticsAndMissingCatalogBase() async throws {
        let h = Harness(); h.fetchError = Failure(); h.builtInModels = h.models
        let result = try await h.loader.fetchWithFallback(instance(base: nil))
        XCTAssertEqual(result.source, "built-in"); XCTAssertEqual(result.models, h.builtInModels)
        XCTAssertEqual(result.warnings, ["API fetch failed: unavailable", "models.dev: no match for baseURL https://api.openai.com"])
        XCTAssertEqual(h.events, ["key:p", "fetch", "catalog:https://api.openai.com", "builtIn:openAI", "enrich"])
        let unsupported = Harness()
        do { _ = try await unsupported.loader.fetchWithFallback(instance(.unsupported, base: nil)); XCTFail() }
        catch ModelRefreshError.modelsDevNoMatch(let warnings) {
            XCTAssertEqual(warnings, ["API returned empty model list", "No base URL resolved, cannot try models.dev"])
        }
        XCTAssertEqual(unsupported.events, ["builtIn:unsupported", "enrich"])
    }

    func testTypedRefreshErrorsPropagateUnmodifiedWithoutFallback() async throws {
        for error in [ModelRefreshError.noCredential, .modelsDevNoMatch(warnings: ["specific"])] {
            let h = Harness(); h.fetchError = error
            do { _ = try await h.loader.fetchWithFallback(instance(base: nil)); XCTFail() }
            catch { XCTAssertEqual(error.localizedDescription, h.fetchError?.localizedDescription) }
            XCTAssertEqual(h.events, ["key:p", "fetch"]); XCTAssertTrue(h.logs.isEmpty)
        }
    }

    func testCancellationRetainsExistingFallbackPolicy() async throws {
        let h = Harness(); h.fetchError = CancellationError(); h.catalogModels = h.models
        let result = try await h.loader.fetchWithFallback(instance(base: nil))
        XCTAssertEqual(result.source, "models.dev")
        XCTAssertEqual(result.warnings, ["API fetch failed: \(CancellationError().localizedDescription)"])
        XCTAssertEqual(h.events, ["key:p", "fetch", "catalog:https://api.openai.com"])
    }
}
