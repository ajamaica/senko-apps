import Foundation
import XCTest
@testable import Senko

/// Host-only service boundaries let these tests prove refresh and credential
/// isolation without accessing a real account or backend configuration.
@MainActor
final class ManagedTransportTests: XCTestCase {
    override func setUp() async throws {
        SenkoManaged.baseURL = URL(string: "https://managed.test")
        SenkoSessionStore.shared.refreshes = []
        SenkoSessionStore.shared.signOutCount = 0
        HostMemory.available = 1_073_741_824
    }
    override func tearDown() async throws {
        CharHTTPStub.deactivate()
        SenkoManaged.baseURL = URL(string: "https://managed.test")
        HostMemory.available = 1_073_741_824
    }

    private func managed() -> OpenAIProvider {
        let provider = OpenAIProvider(apiKey: "", customBaseURL: SenkoManaged.baseURL?.absoluteString)
        provider.managedTokenProvider = { "initial-managed-token" }
        return provider
    }

    func testManaged401RefreshesOnceBeforeStreaming() async throws {
        nonisolated(unsafe) let provider = managed()
        CharHTTPStub.activate([.json(401, "expired"), .sse([
            #"data: {"choices":[{"delta":{"content":"Ready"}}]}"# + "\n\n",
            "data: [DONE]\n\n",
        ])])
        let result = try await provider.sendMessage(messages: [], systemPrompt: nil, maxTokens: 5, temperature: nil)
        XCTAssertEqual(result.text, "Ready")
        XCTAssertEqual(CharHTTPStub.captured.map { $0.header("Authorization") }, ["Bearer initial-managed-token", "Bearer refreshed-managed-token"])
        XCTAssertEqual(SenkoSessionStore.shared.refreshes, [true])
        XCTAssertEqual(SenkoSessionStore.shared.signOutCount, 0)
    }

    func testManagedSecond401SignsOutAndDoesNotRetryAgain() async {
        nonisolated(unsafe) let provider = managed()
        CharHTTPStub.activate([.json(401, "expired"), .json(401, "still expired")])
        do {
            _ = try await provider.streamRaw(body: [:], isResponsesAPI: false)
            XCTFail("Expected sign-in requirement")
        } catch { guard case SenkoAccountError.signInRequired = error else { return XCTFail("Unexpected: \(error)") } }
        XCTAssertEqual(CharHTTPStub.captured.count, 2)
        XCTAssertEqual(SenkoSessionStore.shared.refreshes, [true])
        XCTAssertEqual(SenkoSessionStore.shared.signOutCount, 1)
    }

    func testManagedOverridesNeverReadCredentialsOrSendRequests() async {
        let mutations: [(OpenAIProvider) -> Void] = [
            { $0.customBaseURL = "https://untrusted.example" },
            { $0.absoluteEndpointOverride = "/other" },
            { $0.imagePathOverride = "/other" },
            { $0.isAzure = true },
            { $0.appendV1Suffix = false },
            { $0.forceResponsesAPI = true },
            { $0.extraHeaders = ["X-Other": "other"] },
        ]
        CharHTTPStub.activate([.json(200, "{}")])
        for mutate in mutations {
            nonisolated(unsafe) let provider = managed()
            provider.managedTokenProvider = { XCTFail("Must validate destination before reading credentials"); return "secret" }
            mutate(provider)
            do {
                _ = try await provider.streamMessage(messages: [], systemPrompt: nil, maxTokens: 5, temperature: nil)
                XCTFail("Expected destination rejection")
            } catch { guard case SenkoAccountError.unavailable = error else { return XCTFail("Unexpected: \(error)") } }
        }
        XCTAssertTrue(CharHTTPStub.captured.isEmpty)
    }

    func testMissingManagedBaseNeverReadsCredentials() async {
        SenkoManaged.baseURL = nil
        nonisolated(unsafe) let provider = managed()
        provider.managedTokenProvider = { XCTFail("An absent managed backend must not read credentials"); return "secret" }
        CharHTTPStub.activate([.json(200, "{}")])
        do {
            _ = try await provider.streamRaw(body: [:], isResponsesAPI: false)
            XCTFail("Expected rejection")
        } catch { guard case SenkoAccountError.unavailable = error else { return XCTFail("Unexpected: \(error)") } }
        XCTAssertTrue(CharHTTPStub.captured.isEmpty)
    }

    func testProviderNamesAndDefaultProperties() {
        let key = OpenAIProvider(apiKey: "key")
        let oauth = OpenAIProvider(oauthTokenProvider: { "token" })
        XCTAssertEqual(key.name, "OpenAI")
        XCTAssertEqual(oauth.name, "OpenAI")
        XCTAssertEqual(key.model.id, "gpt-4o-mini")
        XCTAssertEqual(key.managedMaxOutputTokens, 4096)
        XCTAssertTrue(oauth.appendV1Suffix)
        XCTAssertFalse(oauth.forceResponsesAPI)
    }

    func testLowMemoryRejectsLargeRequestBeforeNetwork() async {
        HostMemory.available = 1_000_000
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key")
        CharHTTPStub.activate([.json(200, "{}")])
        do {
            _ = try await provider.rawPassthroughRequest(endpoint: "jobs", method: "POST", headers: [:],
                bodyObject: ["text": String(repeating: "a", count: 4 * 1024 * 1024)])
            XCTFail("Expected memory guard")
        } catch { XCTAssertTrue(error.localizedDescription.lowercased().contains("memory"), error.localizedDescription) }
        XCTAssertTrue(CharHTTPStub.captured.isEmpty)
    }

    func testHardSizeLimitRejectsBeforeNetwork() async {
        nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key")
        CharHTTPStub.activate([.json(200, "{}")])
        do {
            _ = try await provider.rawPassthroughRequest(endpoint: "jobs", method: "POST", headers: [:],
                bodyObject: ["text": String(repeating: "a", count: 27 * 1024 * 1024)])
            XCTFail("Expected size guard")
        } catch { XCTAssertTrue(error.localizedDescription.contains("32"), error.localizedDescription) }
        XCTAssertTrue(CharHTTPStub.captured.isEmpty)
    }

    func testManagedErrorMessagesDoNotRevealUpstreamDetails() {
        let provider = managed()
        let samples: [(Int, String, String)] = [
            (402, "", "subscription"), (401, "", "reconnect"), (403, "", "access"),
            (429, "quota_exceeded", "remaining Senko allowance"),
            (429, "service_quota_exceeded", "shared daily capacity"),
            (429, "too_many_requests", "other requests"), (429, "unknown", "limiting requests"),
        ]
        for (status, code, expected) in samples {
            let error = provider.mapHTTPError(statusCode: status, body: "{\"error\":{\"code\":\"\(code)\",\"message\":\"private upstream detail\"}}")
            XCTAssertTrue(error.localizedDescription.lowercased().contains(expected.lowercased()), error.localizedDescription)
            XCTAssertFalse(error.localizedDescription.contains("private upstream detail"))
        }
    }
}
