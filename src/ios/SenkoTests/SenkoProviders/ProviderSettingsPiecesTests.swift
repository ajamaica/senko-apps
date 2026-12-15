import XCTest
@testable import Senko

final class ProviderRowCredentialCacheTests: XCTestCase {
    func testHitsUntilRevisionChangesTTLPassesOrInvalidation() {
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        let cache = ProviderRowCredentialCache(lifetime: 15, now: { clock })
        var probes = 0
        let probe = { () -> ProviderRowCredentialCache.Display in
            probes += 1
            return .init(isConfigured: probes.isMultiple(of: 2), summary: "probe \(probes)")
        }
        XCTAssertEqual(cache.value(for: "a", revision: 1, probe: probe).summary, "probe 1")
        clock += 14.9
        XCTAssertEqual(cache.value(for: "a", revision: 1, probe: probe).summary, "probe 1")
        clock += 0.2
        XCTAssertEqual(cache.value(for: "a", revision: 1, probe: probe).summary, "probe 2", "15 s backstop")
        XCTAssertEqual(cache.value(for: "a", revision: 2, probe: probe).summary, "probe 3", "new auth revision")
        XCTAssertEqual(cache.value(for: "b", revision: 2, probe: probe).summary, "probe 4", "per instance")
        cache.invalidate("a")
        XCTAssertEqual(cache.value(for: "a", revision: 2, probe: probe).summary, "probe 5")
        XCTAssertEqual(cache.value(for: "b", revision: 2, probe: probe).summary, "probe 4")
        cache.invalidateAll()
        XCTAssertEqual(cache.value(for: "b", revision: 2, probe: probe).summary, "probe 6")
    }
}

final class ProviderRowCredentialCacheRaceTests: XCTestCase {
    func testAProbeThatOutlivesAnInvalidationIsNotCached() {
        let cache = ProviderRowCredentialCache()
        let stale = cache.value(for: "a", revision: 1) {
            cache.invalidateAll() // e.g. iCloud Keychain changed while the slow read ran
            return .init(isConfigured: false, summary: "stale")
        }
        XCTAssertEqual(stale.summary, "stale", "the caller still gets its own probe")
        XCTAssertEqual(cache.value(for: "a", revision: 1) { .init(isConfigured: true, summary: "fresh") }.summary, "fresh")
    }

    func testAnOlderRevisionNeverReplacesANewerOne() {
        let cache = ProviderRowCredentialCache()
        _ = cache.value(for: "a", revision: 1) {
            _ = cache.value(for: "a", revision: 2) { .init(isConfigured: true, summary: "rev 2") }
            return .init(isConfigured: false, summary: "rev 1")
        }
        XCTAssertEqual(cache.value(for: "a", revision: 2) { .init(isConfigured: false, summary: "probed again") }.summary, "rev 2")
    }
}

final class VoiceDirectionTests: XCTestCase {
    private func model(_ modalities: ModelModality) -> LLMModel {
        LLMModel(id: "m", displayName: "m", provider: "x", modalityOverride: modalities)
    }

    func testDedicatedVoiceModels() {
        XCTAssertTrue(VoiceDirection.input.isVoiceModel(model([.audioInput, .textOutput])))
        XCTAssertFalse(VoiceDirection.input.isVoiceModel(model([.audioInput, .textInput, .textOutput])))
        XCTAssertFalse(VoiceDirection.input.isVoiceModel(model([.textInput, .textOutput])))
        XCTAssertTrue(VoiceDirection.output.isVoiceModel(model([.textInput, .audioOutput])))
        XCTAssertFalse(VoiceDirection.output.isVoiceModel(model([.textInput, .audioOutput, .textOutput])))
        XCTAssertFalse(VoiceDirection.output.isVoiceModel(model([.audioInput, .audioOutput])), "a speech-to-speech model listens")
        XCTAssertFalse(VoiceDirection.input.filterNote.isEmpty)
        XCTAssertNotEqual(VoiceDirection.input.filterNote, VoiceDirection.output.filterNote)
    }
}

@MainActor
final class GoogleSignInRetirementTests: XCTestCase {
    func testOnlyGoogleSignInProvidersAreRetired() {
        let gemini = ProviderInstance(label: "G", providerType: .gemini, credentialType: .oauth)
        XCTAssertTrue(GoogleSignInRetirement.isRetired(gemini, hasManualToken: false))
        XCTAssertFalse(GoogleSignInRetirement.isRetired(gemini, hasManualToken: true), "a pasted token still works")
        XCTAssertFalse(GoogleSignInRetirement.isRetired(.init(label: "K", providerType: .gemini, credentialType: .apiKey), hasManualToken: false))
        XCTAssertTrue(GoogleSignInRetirement.isRetired(.init(label: "A", providerType: .antigravity, credentialType: .oauth), hasManualToken: true))
        XCTAssertFalse(GoogleSignInRetirement.isRetired(.init(label: "C", providerType: .anthropic, credentialType: .oauth), hasManualToken: false))
    }

    func testReplacementKeepsIdentityAndSettings() {
        let created = Date(timeIntervalSinceReferenceDate: 100)
        let gemini = ProviderInstance(id: "g", label: "Mine", providerType: .gemini, credentialType: .oauth, isEnabled: false,
                                      createdAt: created, customBaseURL: "https://relay.test", appendV1Suffix: false)
        let switched = GoogleSignInRetirement.apiKeyReplacement(for: gemini)
        XCTAssertEqual([switched.id, switched.label], ["g", "Mine"])
        XCTAssertEqual(switched.providerType, .gemini)
        XCTAssertEqual(switched.credentialType, .apiKey)
        XCTAssertFalse(switched.isEnabled)
        XCTAssertEqual(switched.createdAt, created)
        XCTAssertEqual(switched.customBaseURL, "https://relay.test")
        XCTAssertFalse(switched.appendV1Suffix)

        let antigravity = ProviderInstance(id: "a", label: "Cloud", providerType: .antigravity, credentialType: .oauth,
                                           customBaseURL: "https://cloudcode.test", appendV1Suffix: false)
        let moved = GoogleSignInRetirement.apiKeyReplacement(for: antigravity)
        XCTAssertEqual(moved.providerType, .gemini)
        XCTAssertEqual(moved.credentialType, .apiKey)
        XCTAssertNil(moved.customBaseURL, "Antigravity endpoints do not serve the Gemini API")
        XCTAssertTrue(moved.appendV1Suffix)
    }

    func testStandInsRefuseWithTheNotice() async {
        for token in [{ try await GeminiOAuthManager.shared.validAccessToken(instanceId: "x") },
                      { try await AntigravityOAuthManager.shared.validAccessToken(instanceId: "x") }] {
            do {
                _ = try await token()
                XCTFail("expected a refusal")
            } catch {
                // CharEvents reads LLMError even when it does not cast to the test target's copy.
                XCTAssertEqual(CharEvents.error(error), "invalidAPIKey(\(GoogleSignInRetirement.notice))")
            }
        }
        XCTAssertFalse(GeminiOAuthManager.shared.isAuthenticated(instanceId: "x"))
        XCTAssertNil(GeminiOAuthManager.shared.gcpProjectID(instanceId: "x"))
        XCTAssertNil(AntigravityOAuthManager.shared.resolvedBaseURL(instanceId: "x"))
        XCTAssertEqual(GeminiOAuthManager.legacyEmailKey, "com.usesenko.app.gemini-email")
        XCTAssertEqual(GeminiOAuthManager.legacyProjectIDKey, "com.usesenko.app.gemini-gcp-project")
    }

    func testSwitchToAPIKeyDropsTheSignInAndLeavesOtherProvidersAlone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("google-retire-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProviderConfigStore(fileURL: dir.appendingPathComponent("provider-config.json"))
        let retired = "retire-\(UUID().uuidString.prefix(8))", other = "other-\(UUID().uuidString.prefix(8))"
        defer {
            for id in [retired, other] {
                GoogleSignInRetirement.forgetSignIn(instanceId: id)
                ProviderKeychainHelper.deleteAPIKey(instanceId: id)
            }
        }
        store.addInstance(ProviderInstance(id: retired, label: "Old Google", providerType: .gemini, credentialType: .oauth))
        store.addInstance(ProviderInstance(id: other, label: "Other", providerType: .openAI, credentialType: .apiKey))
        ProviderKeychainHelper.saveAPIKey("keep", instanceId: other)
        ProviderKeychainHelper.saveOAuthToken(GeminiTokenStorage(accessToken: "a", refreshToken: "r", expireDate: nil, lastRefresh: nil),
                                              instanceId: retired)
        ProviderKeychainHelper.saveOAuthString("me@example.invalid", instanceId: retired, account: "oauth-email")

        GoogleSignInRetirement.switchToAPIKey(instanceId: retired, store: store)

        XCTAssertEqual(store.instance(for: retired)?.credentialType, .apiKey)
        XCTAssertEqual(store.instance(for: retired)?.label, "Old Google")
        XCTAssertNil(ProviderKeychainHelper.loadOAuthToken(instanceId: retired, as: GeminiTokenStorage.self))
        XCTAssertNil(ProviderKeychainHelper.loadOAuthString(instanceId: retired, account: "oauth-email"))
        XCTAssertEqual(store.instance(for: other)?.credentialType, .apiKey)
        XCTAssertEqual(ProviderKeychainHelper.loadAPIKey(instanceId: other), "keep")
    }

    /// Greptile on #511: the detail screen's endpoint draft must not restore
    /// the Antigravity endpoint that the conversion cleared.
    func testStaleEndpointDraftCannotRestoreTheClearedURL() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("google-endpoint-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProviderConfigStore(fileURL: dir.appendingPathComponent("provider-config.json"))
        let id = "ag-\(UUID().uuidString.prefix(8))"
        defer { GoogleSignInRetirement.forgetSignIn(instanceId: id) }
        store.addInstance(ProviderInstance(id: id, label: "Cloud", providerType: .antigravity, credentialType: .oauth,
                                           customBaseURL: "https://cloudcode.test"))
        let staleDraft = " https://cloudcode.test " // loaded on appear, before the conversion

        GoogleSignInRetirement.switchToAPIKey(instanceId: id, store: store)
        XCTAssertNil(store.instance(for: id)?.customBaseURL)

        let commit = { (setting: ProviderDetailSetting) in
            setting.commit(id: id, read: { store.instance(for: $0) }, write: { store.updateInstance($0) })
        }
        commit(.endpoint(staleDraft)) // on disappear or before Refresh
        XCTAssertNil(store.instance(for: id)?.customBaseURL, "the stale draft is ignored")
        XCTAssertEqual(store.instance(for: id)?.providerType, .gemini)
        XCTAssertEqual(store.instance(for: id)?.credentialType, .apiKey)

        commit(.endpoint(staleDraft))
        XCTAssertEqual(store.instance(for: id)?.customBaseURL, "https://cloudcode.test", "only one write-back is ignored")
        commit(.endpoint("https://relay.test"))
        XCTAssertEqual(store.instance(for: id)?.customBaseURL, "https://relay.test")
    }

    func testEndpointMarkerIsUsedUpByADifferentWrite() {
        let id = "marker-\(UUID().uuidString.prefix(8))"
        ProviderDetailSetting.rememberClearedEndpoint("https://old.test", id: id)
        XCTAssertFalse(ProviderDetailSetting.isStaleEndpointWriteBack(id: id, text: "https://new.test"))
        XCTAssertFalse(ProviderDetailSetting.isStaleEndpointWriteBack(id: id, text: "https://old.test"), "marker cleared by the other write")
        ProviderDetailSetting.rememberClearedEndpoint(nil, id: id)
        ProviderDetailSetting.rememberClearedEndpoint("  ", id: id)
        XCTAssertFalse(ProviderDetailSetting.isStaleEndpointWriteBack(id: id, text: ""))
    }

    func testSavedGeminiTokenBlobStillDecodes() throws {
        let blob = Data(#"{"accessToken":"a","refreshToken":"r","expireDate":10,"lastRefresh":5}"#.utf8)
        let token = try JSONDecoder().decode(GeminiTokenStorage.self, from: blob)
        XCTAssertEqual(token, GeminiTokenStorage(accessToken: "a", refreshToken: "r",
                                                 expireDate: Date(timeIntervalSinceReferenceDate: 10),
                                                 lastRefresh: Date(timeIntervalSinceReferenceDate: 5)))
        XCTAssertTrue(token.isExpired)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(token)) as? [String: Any]
        XCTAssertEqual(encoded?["expireDate"] as? Double, 10)
        XCTAssertEqual(Set(encoded?.keys.map { $0 } ?? []), ["accessToken", "refreshToken", "expireDate", "lastRefresh"])
    }
}
