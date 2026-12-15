import XCTest
import CryptoKit
@testable import Senko

// The native test target also compiles LLMError.swift for OAuth tests. Qualify
// error patterns so they match the app module that owns discovery.
final class ModelDiscoveryTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 1234567)
    private let sample = LLMModel(id: "cached", displayName: "Cached", provider: "Test")

    private final class Fixture {
        var requests: [URLRequest] = []
        var cached: [LLMModel]?
        var saved: [[LLMModel]] = []
        var loads: [String] = []
        var enrichments: [[LLMModel]] = []
        var responses: [(String, Int)] = []
        var failures = 0
        var nonHTTP = false
        var dependencies: ModelDiscoveryDependencies {
            ModelDiscoveryDependencies(
                transport: { request in
                    self.requests.append(request)
                    if self.failures > 0 { self.failures -= 1; throw CancellationError() }
                    let (body, status) = self.responses.removeFirst()
                    let response: URLResponse = self.nonHTTP
                        ? URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
                        : HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
                    return (Data(body.utf8), response)
                },
                cache: ModelDiscoveryCache(load: { credential in
                    self.loads.append(credential); return self.cached
                }, save: { models, _ in self.saved.append(models); self.cached = models }),
                enrich: { models in self.enrichments.append(models); return models.map {
                    var copy = $0; copy.contextWindow = 123; return copy
                } })
        }
    }

    func testDiskCacheLegacySchemaHashExpirationAndEmpty() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var time = now
        let cache = ModelDiscoveryCache.disk(directory: root, now: { time })
        cache.save([sample], "secret")
        let hash = SHA256.hash(data: Data("secret".utf8)).map { String(format: "%02x", $0) }.joined()
        let file = root.appendingPathComponent(hash + ".json")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [hash + ".json"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["models", "date"])
        XCTAssertEqual(json["date"] as? Double, now.timeIntervalSinceReferenceDate)
        XCTAssertEqual(cache.load("secret"), [sample])
        time = now.addingTimeInterval(7 * 86400 - 0.01)
        XCTAssertNotNil(cache.load("secret"))
        time = now.addingTimeInterval(7 * 86400)
        XCTAssertNil(cache.load("secret"))
        time = now.addingTimeInterval(-100)
        XCTAssertEqual(cache.load("secret"), [sample])
        cache.save([], "secret")
        XCTAssertEqual(cache.load("secret"), [])
        try Data("broken".utf8).write(to: file)
        XCTAssertNil(cache.load("secret"))
        XCTAssertNil(cache.load("other"))
        // Older entries omit all optional capability fields.
        try Data("{\"models\":[{\"id\":\"old\",\"displayName\":\"Old\",\"provider\":\"Test\"}],\"date\":\(time.timeIntervalSinceReferenceDate)}".utf8).write(to: file)
        XCTAssertEqual(cache.load("secret")?.first?.id, "old")
    }

    func testAnthropicCacheAndForceEmptySuccess() async throws {
        let f = Fixture(); f.cached = []
        let hit = try await AnthropicModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies)
        XCTAssertEqual(hit, []); XCTAssertTrue(f.requests.isEmpty)
        f.responses = [("{\"data\":[]}", 200)]
        let result = try await AnthropicModelsAPI.fetchModels(apiKey: "k", forceRefresh: true, dependencies: f.dependencies)
        XCTAssertEqual(result, []); XCTAssertEqual(f.saved, [[]]); XCTAssertEqual(f.enrichments, [[]])
        XCTAssertEqual(f.requests.count, 1)
    }

    func testAnthropicParentOrderCancellationAndAuthentication() async throws {
        let f = Fixture(); f.failures = 3
        f.responses = [("{\"data\":[{\"id\":\"a\",\"display_name\":\"A\"},{\"id\":\"gpt-4\"},{}]}", 200)]
        let models = try await AnthropicModelsAPI.fetchModels(bearerToken: "token", baseURL: "https://example.test/a/b/c/v1///", userAgent: "agent", dependencies: f.dependencies)
        XCTAssertEqual(f.requests.map { $0.url!.path }, ["/a/b/c/v1/models", "/a/b/v1/models", "/a/v1/models", "/v1/models"])
        XCTAssertEqual(models.map(\.displayName), ["A", modelDisplayName(from: "gpt-4")])
        XCTAssertEqual(models.map(\.contextWindow), [123, 123])
        for request in f.requests {
            XCTAssertEqual(request.url?.query, "limit=512")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "token")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "agent")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
            XCTAssertNil(request.value(forHTTPHeaderField: "anthropic-beta"))
        }
        XCTAssertEqual(f.enrichments.count, 1)
    }

    func testAnthropicOtherAuthAndNoV1() async throws {
        let key = Fixture(); key.responses = [("{\"data\":[]}", 200)]
        _ = try await AnthropicModelsAPI.fetchModels(apiKey: "k", baseURL: "https://example.test/v1///", appendV1Suffix: false, userAgent: "ua", dependencies: key.dependencies)
        XCTAssertEqual(key.requests[0].url?.path, "/v1/models")
        XCTAssertEqual(key.requests[0].value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertNil(key.requests[0].value(forHTTPHeaderField: "Authorization"))
        let oauth = Fixture(); oauth.responses = [("{\"data\":[]}", 200)]
        _ = try await AnthropicModelsAPI.fetchModels(oauthToken: "o", dependencies: oauth.dependencies)
        XCTAssertEqual(oauth.requests[0].value(forHTTPHeaderField: "anthropic-beta"), "oauth-2025-04-20")
        XCTAssertEqual(oauth.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer o")
        XCTAssertNil(oauth.requests[0].value(forHTTPHeaderField: "x-api-key"))
        XCTAssertNil(oauth.requests[0].value(forHTTPHeaderField: "User-Agent"))
    }

    /// A body outside the documented error shape is not shown; the documented message is.
    func testAnthropicHTTPErrorShowsTheDocumentedMessageOnlyAndNonHTTP() async {
        for (body, expected) in [(String(repeating: "a", count: 50), ""), (String(repeating: "b", count: 51), ""),
                                 (#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, ": invalid x-api-key")] {
            let f = Fixture(); f.responses = [(body, 401)]
            do { _ = try await AnthropicModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies); XCTFail() }
            catch Senko.LLMError.providerError(let message) {
                XCTAssertEqual(message, "Failed to fetch models (401)\(expected)")
            } catch { XCTFail("\(error)") }
        }
        let f = Fixture(); f.responses = [("bad", 200)]; f.nonHTTP = true
        do { _ = try await AnthropicModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies); XCTFail() }
        catch Senko.LLMError.providerError(let message) { XCTAssertEqual(message, "Failed to fetch models (0)") }
        catch { XCTFail("\(error)") }
    }

    func testGeminiQueryAuthFilteringAndEnrichment() async throws {
        let body = "{\"models\":[{\"name\":\"models/xmodels/y\",\"supportedGenerationMethods\":[\"generateContent\"]},{\"name\":\"skip\",\"supportedGenerationMethods\":[\"embedContent\"]},{\"name\":\"z\",\"displayName\":\"Z\",\"supportedGenerationMethods\":[\"generateContent\"]}]}"
        let key = Fixture(); key.responses = [(body, 200)]
        let models = try await GeminiModelsAPI.fetchModels(apiKey: "k &?", customBaseURL: "https://example.test/v1?old=yes", dependencies: key.dependencies)
        XCTAssertEqual(models.map(\.id), ["xy", "z"])
        XCTAssertEqual(models.map(\.displayName), ["xy", "Z"])
        XCTAssertEqual(models.map(\.provider), ["Google", "Google"])
        XCTAssertEqual(key.requests[0].url?.query, "old=yes")
        XCTAssertEqual(key.requests[0].value(forHTTPHeaderField: "x-goog-api-key"), "k &?")
        XCTAssertNil(key.requests[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(key.requests[0].httpMethod, "GET")
        XCTAssertEqual(key.saved, [models])
        let oauth = Fixture(); oauth.responses = [(body, 200)]
        _ = try await GeminiModelsAPI.fetchModels(oauthToken: "o", customBaseURL: "https://example.test/v1?old=yes", dependencies: oauth.dependencies)
        XCTAssertEqual(oauth.requests[0].url?.query, "old=yes")
        XCTAssertEqual(oauth.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer o")
    }

    func testGeminiOAuthFallbackCloudCodeAndInvalidURL() async throws {
        let f = Fixture(); f.failures = 1
        let fallback = try await GeminiModelsAPI.fetchModels(oauthToken: "o", dependencies: f.dependencies)
        XCTAssertEqual(fallback.map(\.id), LLMModel.allGemini.map(\.id))
        XCTAssertEqual(f.enrichments, [LLMModel.allGemini]); XCTAssertTrue(f.saved.isEmpty)
        let cloud = Fixture()
        let builtins = try await GeminiModelsAPI.fetchModels(oauthToken: "o", gcpProjectID: "unused", dependencies: cloud.dependencies)
        XCTAssertEqual(builtins, LLMModel.allGemini); XCTAssertTrue(cloud.enrichments.isEmpty); XCTAssertTrue(cloud.loads.isEmpty)
        cloud.cached = [sample]
        let custom = try await GeminiModelsAPI.fetchModels(oauthToken: "o", gcpProjectID: "unused", customBaseURL: "https://example.test", dependencies: cloud.dependencies)
        XCTAssertEqual(custom, [sample]); XCTAssertTrue(cloud.requests.isEmpty)
        let invalid = Fixture()
        do { _ = try await GeminiModelsAPI.fetchModels(oauthToken: "o", customBaseURL: "http://[", dependencies: invalid.dependencies); XCTFail() }
        catch Senko.LLMError.providerError(let message) { XCTAssertTrue(message.hasPrefix("Invalid Gemini base URL:")) }
        XCTAssertTrue(invalid.enrichments.isEmpty)
    }

    func testAntigravityEndpointOrderEmptyRetryAndSortedDictionary() async throws {
        let f = Fixture(); f.failures = 1
        f.responses = [("{\"models\":[]}", 200), ("{\"models\":{\"z\":{},\"a\":{\"displayName\":\"A\"}}}", 200)]
        let result = try await AntigravityModelsAPI.fetchModels(oauthToken: "t", projectID: "unused", dependencies: f.dependencies, baseURLs: ["https://one.test", "https://two.test", "https://three.test"])
        XCTAssertEqual(result.map(\.id), ["a", "z"])
        XCTAssertEqual(result.map(\.displayName), ["A", "z"])
        XCTAssertEqual(f.requests.map { $0.url!.host! }, ["one.test", "two.test", "three.test"])
        XCTAssertEqual(f.enrichments.count, 2)
        for request in f.requests {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/v1internal:fetchAvailableModels")
            XCTAssertEqual(request.httpBody, Data("{}".utf8))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "antigravity/1.107.0 darwin/arm64")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Client-Name"), "antigravity")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Client-Version"), "1.107.0")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-client"), "gl-node/18.18.2 fire/0.8.6 grpc/1.10.x")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        }
    }

    func testAntigravityArrayOrderAndForcedCacheFallback() async throws {
        let f = Fixture(); f.responses = [("{\"models\":[{\"name\":\"models/zmodels/q\"},{\"modelId\":\"a\"},{}]}", 200)]
        let models = try await AntigravityModelsAPI.fetchModels(oauthToken: "t", projectID: "p", dependencies: f.dependencies, baseURLs: ["https://one.test"])
        XCTAssertEqual(models.map(\.id), ["zq", "a"])
        f.failures = 1
        let cached = try await AntigravityModelsAPI.fetchModels(oauthToken: "t", projectID: "different", forceRefresh: true, dependencies: f.dependencies, baseURLs: ["https://one.test"])
        XCTAssertEqual(cached, models); XCTAssertEqual(f.saved.count, 1)
        f.cached = nil; f.responses = [("{}", 200)]
        let builtins = try await AntigravityModelsAPI.fetchModels(oauthToken: "t", projectID: "", dependencies: f.dependencies, baseURLs: ["https://one.test"])
        XCTAssertEqual(builtins, LLMModel.allAntigravity)
        XCTAssertEqual(f.enrichments.count, 1)
    }

    func testOpenRouterOptionalCapabilitiesOrderAndHeaders() async throws {
        let f = Fixture(); f.responses = [("""
        {"data":[{"id":"z","architecture":{"input_modalities":["IMAGE_INPUT","pdf","Audio","video_input"],"output_modalities":["image_output","AUDIO_OUTPUT","video"]},"context_length":1000,"top_provider":{"max_completion_tokens":100},"supported_parameters":["reasoning"]},{"id":"a","name":"A","supported_parameters":[]},{"id":"b"},{}]}
        """, 200)]
        let models = try await OpenRouterModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies)
        XCTAssertEqual(models.map(\.id), ["z", "a", "b"])
        XCTAssertEqual(models.map(\.displayName), [modelDisplayName(from: "z"), "A", modelDisplayName(from: "b")])
        XCTAssertEqual(models[0].modalityOverride, [.textInput, .textOutput, .imageInput, .pdfInput, .audioInput, .videoInput, .imageOutput, .audioOutput, .videoOutput])
        XCTAssertNil(models[1].modalityOverride)
        XCTAssertEqual(f.enrichments[0][0].contextWindow, 1000)
        XCTAssertEqual(models[0].maxOutputTokens, 100)
        XCTAssertNil(models[1].maxOutputTokens)
        XCTAssertEqual(models.map(\.supportsReasoning), [true, false, nil])
        let request = f.requests[0]
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/models")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        XCTAssertEqual(request.value(forHTTPHeaderField: "HTTP-Referer"), "https://senko.computer")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Title"), "Senko App")
        XCTAssertEqual(f.saved, [models])
    }

    func testMalformedWholeArraysAndNonObjectJSON() async throws {
        for body in ["{\"data\":[{\"id\":\"a\"},3]}", "[]"] {
            let a = Fixture(); a.responses = [(body, 200)]
            do { _ = try await AnthropicModelsAPI.fetchModels(apiKey: "k", dependencies: a.dependencies); XCTFail() }
            catch Senko.LLMError.decodingError(let error) { XCTAssertEqual((error as NSError).domain, "ModelsAPI"); XCTAssertEqual(error.localizedDescription, "Missing data array") }
            let o = Fixture(); o.responses = [(body, 200)]
            do { _ = try await OpenRouterModelsAPI.fetchModels(apiKey: "k", dependencies: o.dependencies); XCTFail() }
            catch Senko.LLMError.decodingError(let error) { XCTAssertEqual((error as NSError).domain, "OpenRouterModelsAPI"); XCTAssertEqual(error.localizedDescription, "Missing data array in response") }
        }
        for body in ["{\"models\":[{\"name\":\"a\"},3]}", "[]", "invalid"] {
            let g = Fixture(); g.responses = [(body, 200)]
            _ = try await GeminiModelsAPI.fetchModels(oauthToken: "o", dependencies: g.dependencies)
            XCTAssertEqual(g.enrichments, [LLMModel.allGemini])
            let a = Fixture(); a.responses = [(body, 200)]
            let result = try await AntigravityModelsAPI.fetchModels(oauthToken: "o", projectID: "", dependencies: a.dependencies, baseURLs: ["https://one.test"])
            XCTAssertEqual(result, LLMModel.allAntigravity)
            XCTAssertTrue(a.enrichments.isEmpty)
        }
    }

    func testGeminiAndOpenRouterErrorClassificationAndLengths() async {
        for status in [401, 403, 500] {
            let body = String(repeating: "x", count: 600)
            for provider in ["Gemini", "OpenRouter"] {
                let f = Fixture(); f.responses = [(body, status)]
                do {
                    if provider == "Gemini" { _ = try await GeminiModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies) }
                    else { _ = try await OpenRouterModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies) }
                    XCTFail()
                } catch Senko.LLMError.invalidAPIKey(let detail) {
                    XCTAssertTrue([401, 403].contains(status)); XCTAssertEqual(detail, "\(provider) HTTP \(status)")
                } catch Senko.LLMError.providerError(let message) {
                    XCTAssertEqual(status, 500); XCTAssertEqual(message, "Failed to fetch \(provider) models (HTTP 500)")
                } catch { XCTFail("\(error)") }
            }
        }
    }

    func testAnthropicStopsAfterFourAttemptsAndThrowsLastError() async {
        let f = Fixture()
        f.responses = [("bad", 500), ("[]", 200), (#"{"data":[{},3]}"#, 200), ("last", 403)]
        do {
            _ = try await AnthropicModelsAPI.fetchModels(apiKey: "k", baseURL: "https://example.test/a/b/c/d/e", dependencies: f.dependencies)
            XCTFail()
        } catch Senko.LLMError.providerError(let message) {
            XCTAssertEqual(message, "Failed to fetch models (403)")
        } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(f.requests.map { $0.url!.path }, ["/a/b/c/d/e/v1/models", "/a/b/c/d/v1/models", "/a/b/c/v1/models", "/a/b/v1/models"])
        XCTAssertTrue(f.saved.isEmpty); XCTAssertTrue(f.enrichments.isEmpty)
    }

    func testGeminiInvalidKeyURLAndTrailingModelsSuffix() async throws {
        let invalid = Fixture()
        do {
            _ = try await GeminiModelsAPI.fetchModels(apiKey: "k", customBaseURL: "http://[", dependencies: invalid.dependencies)
            XCTFail()
        } catch Senko.LLMError.providerError(let message) {
            XCTAssertTrue(message.hasPrefix("Invalid Gemini base URL:"))
        }
        XCTAssertTrue(invalid.requests.isEmpty); XCTAssertTrue(invalid.enrichments.isEmpty)
        let suffix = Fixture(); suffix.responses = [(#"{"models":[]}"#, 200)]
        _ = try await GeminiModelsAPI.fetchModels(apiKey: "k", customBaseURL: "https://example.test/v1/models///", dependencies: suffix.dependencies)
        XCTAssertEqual(suffix.requests[0].url?.path, "/v1/models")
        XCTAssertEqual(suffix.saved, [[]])
        let malformed = Fixture(); malformed.responses = [(#"{"models":[{},3]}"#, 200)]
        do {
            _ = try await GeminiModelsAPI.fetchModels(apiKey: "k", dependencies: malformed.dependencies)
            XCTFail()
        } catch Senko.LLMError.decodingError(let error) {
            XCTAssertEqual((error as NSError).domain, "GeminiModelsAPI")
            XCTAssertEqual(error.localizedDescription, "Missing models array in response")
        }
        XCTAssertTrue(malformed.enrichments.isEmpty)
    }

    func testNonHTTPResponseUsesProviderSpecificDefaultStatus() async {
        for provider in ["Gemini", "OpenRouter"] {
            let f = Fixture(); f.nonHTTP = true; f.responses = [("body", 200)]
            do {
                if provider == "Gemini" { _ = try await GeminiModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies) }
                else { _ = try await OpenRouterModelsAPI.fetchModels(apiKey: "k", dependencies: f.dependencies) }
                XCTFail()
            } catch Senko.LLMError.providerError(let message) {
                XCTAssertEqual(message, "Failed to fetch \(provider) models (HTTP -1)")
            } catch { XCTFail("Unexpected error: \(error)") }
        }
    }


    func testPublicAdaptersUseOriginalCredentialOnlyCacheDirectories() async throws {
        // Public defaults are exercised without substituting adapter source. Block
        // requests carrying this test credential if a wiring regression misses cache.
        URLProtocol.registerClass(DiscoveryNoNetworkProtocol.self)
        defer { URLProtocol.unregisterClass(DiscoveryNoNetworkProtocol.self) }
        let credential = "discovery-wiring-" + UUID().uuidString
        let digest = SHA256.hash(data: Data(credential.utf8)).map { String(format: "%02x", $0) }.joined()
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let names = ["models-cache", "gemini-models-cache", "antigravity-models-cache", "openrouter-models-cache"]
        let directories = names.map { root.appendingPathComponent("com.usesenko.app." + $0) }
        defer { for directory in directories { try? FileManager.default.removeItem(at: directory.appendingPathComponent(digest + ".json")) } }
        for directory in directories { ModelDiscoveryCache.disk(directory: directory).save([sample], credential) }
        var results: [[LLMModel]] = []
        results.append(try await AnthropicModelsAPI.fetchModels(apiKey: credential, baseURL: "https://example.test/a"))
        results.append(try await AnthropicModelsAPI.fetchModels(bearerToken: credential, baseURL: "https://example.test/b"))
        results.append(try await AnthropicModelsAPI.fetchModels(oauthToken: credential))
        results.append(try await GeminiModelsAPI.fetchModels(apiKey: credential))
        results.append(try await GeminiModelsAPI.fetchModels(oauthToken: credential))
        results.append(try await GeminiModelsAPI.fetchModels(oauthToken: credential, gcpProjectID: "unused", customBaseURL: "https://example.test"))
        results.append(try await AntigravityModelsAPI.fetchModels(oauthToken: credential, projectID: "unused"))
        results.append(try await OpenRouterModelsAPI.fetchModels(apiKey: credential))
        XCTAssertEqual(results, Array(repeating: [sample], count: 8))
        let cloud = try await GeminiModelsAPI.fetchModels(oauthToken: credential, gcpProjectID: "unused")
        XCTAssertEqual(cloud, LLMModel.allGemini)
        XCTAssertEqual(AntigravityModelsAPI.fetchModelsBuiltIn(), LLMModel.allAntigravity)
        XCTAssertEqual(OpenRouterModelsAPI.normalizeModality("IMAGE_INPUT"), "image")
    }

    func testEveryProviderHonorsEmptyCacheAndForceRefresh() async throws {
        typealias Fetch = (Bool, ModelDiscoveryDependencies) async throws -> [LLMModel]
        let fetches: [Fetch] = [
            { force, deps in try await AnthropicModelsAPI.fetchModels(apiKey: "key", forceRefresh: force, dependencies: deps) },
            { force, deps in try await GeminiModelsAPI.fetchModels(apiKey: "key", forceRefresh: force, dependencies: deps) },
            { force, deps in try await GeminiModelsAPI.fetchModels(oauthToken: "key", forceRefresh: force, dependencies: deps) },
            { force, deps in try await AntigravityModelsAPI.fetchModels(oauthToken: "key", projectID: "", forceRefresh: force, dependencies: deps, baseURLs: ["https://one.test"]) },
            { force, deps in try await OpenRouterModelsAPI.fetchModels(apiKey: "key", forceRefresh: force, dependencies: deps) }
        ]
        let body = #"{"data":[],"models":[{"name":"models/new","supportedGenerationMethods":["generateContent"]}]}"#
        for fetch in fetches {
            let f = Fixture(); f.cached = []
            let hit = try await fetch(false, f.dependencies)
            XCTAssertEqual(hit, []); XCTAssertEqual(f.loads, ["key"])
            XCTAssertTrue(f.requests.isEmpty); XCTAssertTrue(f.enrichments.isEmpty)
            f.responses = [(body, 200)]
            _ = try await fetch(true, f.dependencies)
            XCTAssertEqual(f.requests.count, 1); XCTAssertEqual(f.loads, ["key"])
            XCTAssertEqual(f.saved.count, 1); XCTAssertEqual(f.enrichments.count, 1)
        }
    }

    func testAntigravityForcedFallbackStillExpiresDiskCache() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var time = now
        let cache = ModelDiscoveryCache.disk(directory: root, now: { time })
        cache.save([sample], "key")
        let f = Fixture()
        var dependencies = f.dependencies; dependencies.cache = cache
        f.failures = 1
        let valid = try await AntigravityModelsAPI.fetchModels(oauthToken: "key", projectID: "", forceRefresh: true, dependencies: dependencies, baseURLs: ["https://one.test"])
        XCTAssertEqual(valid, [sample])
        time = now.addingTimeInterval(7 * 86400)
        f.failures = 1
        let expired = try await AntigravityModelsAPI.fetchModels(oauthToken: "key", projectID: "", forceRefresh: true, dependencies: dependencies, baseURLs: ["https://one.test"])
        XCTAssertEqual(expired, LLMModel.allAntigravity)
        XCTAssertTrue(f.enrichments.isEmpty)
    }

    func testOptionalCapabilityCollectionsRemainStrict() async throws {
        let f = Fixture()
        f.responses = [(#"{"data":[{"id":"x","architecture":{"input_modalities":["image",4],"output_modalities":["audio",{}]},"supported_parameters":["reasoning",4]}]}"#, 200)]
        let models = try await OpenRouterModelsAPI.fetchModels(apiKey: "key", dependencies: f.dependencies)
        XCTAssertNil(models[0].modalityOverride)
        XCTAssertNil(models[0].supportsReasoning)
        XCTAssertNil(f.enrichments[0][0].contextWindow)
        let g = Fixture()
        g.responses = [(#"{"models":[{"name":"x","supportedGenerationMethods":["generateContent",4]}]}"#, 200)]
        let empty = try await GeminiModelsAPI.fetchModels(apiKey: "key", dependencies: g.dependencies)
        XCTAssertEqual(empty, []); XCTAssertEqual(g.saved, [[]])
    }

}


private final class DiscoveryNoNetworkProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.absoluteString.contains("discovery-wiring-") == true ||
            request.allHTTPHeaderFields?.values.contains(where: { $0.contains("discovery-wiring-") }) == true
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTFail("Public adapter unexpectedly missed seeded discovery cache")
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}
