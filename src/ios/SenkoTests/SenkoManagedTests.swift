import XCTest
import UIKit
import SQLite3
@testable import Senko

@MainActor
final class SenkoManagedTests: XCTestCase {
    func testEveryIntegrationHasABundledIcon() {
        let services = ServiceIntegration.catalog
        XCTAssertFalse(services.isEmpty)
        let chatServices = """
        gmail googlecalendar googledrive slack notion googlesheets github outlook googledocs microsoft_teams
        youtube discord zoom dropbox one_drive excel microsoft_word googleslides todoist googlemeet
        google_maps googlephotos canva figma asana linear clickup airtable calendly hubspot linkedin
        instagram facebook reddit tiktok stripe aircall apaleo attio bitbucket blackbaud boldsign box cal
        capsule_crm contentful crowdin dart dialpad discordbot dub eventbrite exist fathom freshbooks gitlab
        google_adsense google_analytics googlebigquery google_business_profile google_classroom
        google_search_console googlesuper googletasks greenhouse gumroad harvest highlevel_location
        hugging_face intercom kit linkhut mailchimp metaads microsoft_365 microsoft_fabric onenote
        microsoft_planner microsoft_power_bi microsoft_powerpoint microsoft_todo miro monday moneybird mural
        omnisend pagerduty pinterest pinterest_ads pipedrive prisma productboard pushbullet reddit_ads resend
        roam sentry servicem8 shippo slackbot splitwise square stack_exchange ticketmaster ticktick
        tiktok_ads timely twitch typeform wakatime webex wrike yandex ynab zeplin zoho_bugtracker
        zoho_projects basecamp confluence jira quickbooks salesforce supabase trello zendesk zoho zoho_desk
        zoho_sign
        """.split(whereSeparator: \.isWhitespace).map(String.init)
        for id in Set(services.map(\.id)).union(chatServices) {
            XCTAssertNotNil(UIImage(named: "integration_\(id)"), "Missing icon for \(id)")
        }
    }

    func testConnectionCapacity() throws {
        for (json, full) in [
            (#"{"services":[],"used":1,"limit":1}"#, true),
            (#"{"services":[],"used":4,"limit":5}"#, false),
            (#"{"services":[],"used":6,"limit":5}"#, true),
            (#"{"services":[],"used":8,"limit":null}"#, false),
            (#"{"services":[]}"#, false)
        ] {
            let directory = try SenkoAPIClient.decode(ChatDirectory.self, data: Data(json.utf8))
            XCTAssertEqual(directory.atLimit, full)
        }
    }

    func testChatDirectorySearchAndOrder() {
        let drive = ChatConnection(id: "one_drive", status: "available", name: "OneDrive", summary: "List files")
        let mail = ChatConnection(id: "gmail", status: "connected", name: "Gmail", summary: "Inbox")
        XCTAssertTrue(drive.isValid)
        XCTAssertFalse(ChatConnection(id: "../mail", status: "available", name: "Bad", summary: "Bad").isValid)
        XCTAssertEqual(ChatConnection.matching([drive, mail], search: "").map(\.id), ["gmail", "one_drive"])
        XCTAssertEqual(ChatConnection.matching([drive, mail], search: " FILES ").map(\.id), ["one_drive"])
    }

    func testIntegrationFiltersAndSearchRanking() {
        let gmail = ChatConnection(id: "gmail", status: "available", name: "Gmail", summary: "Inbox",
                                   category: "Communication", keywords: "email", featured: true)
        let drive = ChatConnection(id: "googledrive", status: "available", name: "Google Drive",
                                   summary: "Files", category: "Files", keywords: "gdrive", featured: false)
        let box = ChatConnection(id: "box", status: "available", name: "Box", summary: "Drive files",
                                 category: "Files", featured: false)
        let apps = [gmail, box, drive]
        func matches(_ query: String, _ filter: String = "popular") -> [String] {
            ChatConnection.matching(apps, search: query, filter: filter).map(\.id)
        }
        XCTAssertEqual(matches(""), ["gmail"])
        XCTAssertEqual(matches("", "Files"), ["box", "googledrive"])
        XCTAssertEqual(matches(" G-Drive ", "linked"), ["googledrive"])
        XCTAssertEqual(matches("DRIVE"), ["googledrive", "box"])
        XCTAssertEqual(matches("box"), ["box", "gmail"])
        XCTAssertEqual(matches("email"), ["gmail"])
        XCTAssertTrue(matches("nonexistent").isEmpty)
    }

    private func gmail(_ status: String) -> ChatDirectory {
        ChatDirectory(services: [ChatConnection(id: "gmail", status: status, name: "Gmail", summary: "Inbox")], used: 0, limit: 1)
    }

    func testDirectoryIsKeptWhileItRefreshes() async {
        var answers: [Result<ChatDirectory, Error>] = [.success(gmail("connected")), .failure(SenkoAccountError.http(500))]
        let store = ChatDirectoryStore(load: { try answers.removeFirst().get() })
        XCTAssertNil(store.directory, "Nothing has loaded, so the screen shows its loader")
        await store.refresh()
        XCTAssertEqual(store.directory, gmail("connected"))
        await store.refresh()
        XCTAssertEqual(store.directory, gmail("connected"), "A failed refresh keeps the list")
        XCTAssertTrue(store.failed)
        XCTAssertFalse(store.refreshing)
        store.reset()
        XCTAssertNil(store.directory, "Another account never sees this one's apps")
        XCTAssertFalse(store.failed)
    }

    func testAnswerForAPreviousAccountIsDropped() async {
        var release: CheckedContinuation<Void, Never>?
        let old = gmail("connected")
        let store = ChatDirectoryStore(load: { await withCheckedContinuation { release = $0 }; return old })
        let request = Task { await store.refresh() }
        while release == nil { await Task.yield() }
        store.reset()
        release?.resume()
        await request.value
        XCTAssertNil(store.directory)
    }

    func testConnectShowsPendingAndCancelReturnsToAvailable() async throws {
        let link = try XCTUnwrap(URL(string: "https://connect.composio.dev/link/test"))
        let available = gmail("available")
        let store = ChatDirectoryStore(load: { available }, connect: { _ in link }, disconnect: { _ in })
        await store.refresh()
        let opened = await store.update(available.services[0])
        XCTAssertEqual(opened, link)
        XCTAssertEqual(store.directory?.services[0].status, "pending")
        XCTAssertEqual(store.directory?.used, 1)
        XCTAssertNil(store.working)
        let pending = try XCTUnwrap(store.directory?.services[0])
        let closed = await store.update(pending)
        XCTAssertNil(closed)
        XCTAssertEqual(store.directory, available)
    }

    func testChatSignInLinksOnlyOpenComposio() throws {
        func decode(_ text: String) throws -> URL {
            let data = try JSONSerialization.data(withJSONObject: ["url": text])
            return try SenkoAPIClient.decode(ChatConnectLink.self, data: data).url
        }
        let expected = "https://connect.composio.dev/link/test"
        XCTAssertEqual(try decode(expected).absoluteString, expected)
        for invalid in ["http://connect.composio.dev/link/test", "https://connect.composio.dev/",
                        "https://connect.composio.dev.example.org/link", "https://connect.composio.dev@example.org/link"] {
            XCTAssertThrowsError(try decode(invalid))
        }
    }

    func testManagedCredentialPresenceKeepsCacheAndApplePrecedence() throws {
        let id = SenkoManaged.instanceID
        let savedSession = SenkoSessionKeychain.load()
        let cache = ProviderCredentialCache.shared
        defer {
            if let savedSession { try? SenkoSessionKeychain.save(savedSession) }
            else { SenkoSessionKeychain.clear() }
            cache.invalidate(id)
        }
        for session in [nil, Data(), Data("synthetic-session".utf8), nil] as [Data?] {
            if let session { try SenkoSessionKeychain.save(session) }
            else { SenkoSessionKeychain.clear() }
            for provider in ProviderType.allCases {
                for credential in [ProviderCredential.apiKey, .oauth] {
                    let instance = ProviderInstance(id: id, label: "Managed contract", providerType: provider,
                        credentialType: credential, isEnabled: false)
                    cache.invalidate(id)
                    XCTAssertEqual(instance.hasAnyCredential, provider == .apple || session != nil)
                    cache.invalidate(id)
                    _ = cache.value(for: id) { false }
                    XCTAssertFalse(instance.hasAnyCredential, "cached false remains authoritative")
                    cache.invalidate(id)
                    _ = cache.value(for: id) { true }
                    XCTAssertTrue(instance.hasAnyCredential, "cached true remains authoritative")
                }
            }
        }
    }

    func testManagedCredentialCannotUseAnOrdinaryKeyOrLocalEndpointAsItsSession() throws {
        let id = SenkoManaged.instanceID
        let savedSession = SenkoSessionKeychain.load()
        let savedKey = ProviderKeychainHelper.loadAPIKey(instanceId: id)
        let savedKeyDate = ProviderKeychainHelper.apiKeySavedAt(instanceId: id)
        let cache = ProviderCredentialCache.shared
        defer {
            if let savedKey { ProviderKeychainHelper.saveAPIKey(savedKey, instanceId: id) }
            else { ProviderKeychainHelper.deleteAPIKey(instanceId: id) }
            ProviderKeychainHelper.stampAPIKeySavedAt(savedKeyDate, instanceId: id)
            if let savedSession { try? SenkoSessionKeychain.save(savedSession) }
            else { SenkoSessionKeychain.clear() }
            cache.invalidate(id)
        }
        SenkoSessionKeychain.clear()
        ProviderKeychainHelper.saveAPIKey("synthetic-key", instanceId: id)
        for base in [nil, "http://localhost:9000/v1", "http://127.0.0.1:11434", "https://example.invalid"] as [String?] {
            cache.invalidate(id)
            let instance = ProviderInstance(id: id, label: "Managed contract", providerType: .openAI,
                credentialType: .apiKey, customBaseURL: base)
            XCTAssertFalse(instance.hasAnyCredential, "managed access needs its own session")
        }
        try SenkoSessionKeychain.save(Data("synthetic-session".utf8))
        cache.invalidate(id)
        XCTAssertTrue(ProviderInstance(id: id, label: "Managed", providerType: .openAI, credentialType: .apiKey).hasAnyCredential)
        let otherID = id + UUID().uuidString
        defer { cache.invalidate(otherID) }
        XCTAssertFalse(ProviderInstance(id: otherID, label: "Unrelated", providerType: .openAI, credentialType: .apiKey).hasAnyCredential,
            "a similar ID cannot use the managed session")
    }

    func testSenkoAsDefaultReconnectsAfterAnExpiredSession() {
        // A session that expired once used to stop every later launch from reconnecting.
        XCTAssertTrue(SenkoSessionStore.shouldConnectGuest(retry: false, autoConnectDisabled: true, defaultGroupId: "senko-managed-default"))
        XCTAssertTrue(SenkoSessionStore.shouldConnectGuest(retry: false, autoConnectDisabled: false, defaultGroupId: "other"))
        XCTAssertTrue(SenkoSessionStore.shouldConnectGuest(retry: true, autoConnectDisabled: true, defaultGroupId: nil))
        XCTAssertFalse(SenkoSessionStore.shouldConnectGuest(retry: false, autoConnectDisabled: true, defaultGroupId: "other"))
    }

    func testSignOutKeepsAutoConnectOn() {
        // signOut() runs only after a rejected or expired session, so it must not
        // stop the next launch from registering a guest.
        let key = "senko.managedAutoConnectDisabled"
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: key)
        defer { if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) } }
        defaults.set(false, forKey: key)
        SenkoSessionStore.shared.signOut()
        XCTAssertFalse(defaults.bool(forKey: key))
    }

    func testStoreEnvironmentRoutesToSeparateBillingBackends() throws {
        let live = URL(string: "https://api.senko.computer")!
        let sandbox = URL(string: "https://senko-apple-sandbox-apple-sandbox.up.railway.app")!
        XCTAssertEqual(try SenkoManaged.backendURL(configured: live, environment: .production), live)
        XCTAssertEqual(try SenkoManaged.backendURL(configured: live, environment: .sandbox), sandbox)
        XCTAssertEqual(try SenkoManaged.backendURL(configured: sandbox, environment: .production), sandbox)
        XCTAssertThrowsError(try SenkoManaged.backendURL(configured: live, environment: .xcode))
        XCTAssertNotEqual(SenkoSessionKeychain.accountName(for: live), SenkoSessionKeychain.accountName(for: sandbox))
    }

    func testConcurrentBackendResolutionUsesOneVerifiedEnvironment() async throws {
        var calls = 0
        let resolver = SenkoBackendResolution(useStoreEnvironment: true) {
            calls += 1
            try await Task.sleep(nanoseconds: 10_000_000)
            return .sandbox
        }
        let live = URL(string: "https://api.senko.computer")!
        async let first = resolver.resolve(configured: live)
        async let second = resolver.resolve(configured: live)
        let results = try await [first, second]
        XCTAssertEqual(results[0], results[1])
        XCTAssertNotEqual(results[0], live)
        let cached = try await resolver.resolve(configured: live)
        XCTAssertEqual(cached, results[0])
        XCTAssertEqual(calls, 1)
    }

    func testFailedEnvironmentLookupDoesNotFallBackToProductionAndCanRetry() async throws {
        var calls = 0
        let resolver = SenkoBackendResolution(useStoreEnvironment: true) {
            calls += 1
            if calls == 1 { throw SenkoAccountError.invalidResponse }
            return .sandbox
        }
        let live = URL(string: "https://api.senko.computer")!
        do {
            _ = try await resolver.resolve(configured: live)
            XCTFail("Unverified StoreKit data must not select a backend")
        } catch { }
        let retried = try await resolver.resolve(configured: live)
        XCTAssertNotEqual(retried, live)
        XCTAssertEqual(calls, 2)
    }

    func testSandboxCannotReplaceTheProductionIdentity() {
        let live = URL(string: "https://api.senko.computer")!
        let previous = URL(string: "https://senko-api-staging-production.up.railway.app")!
        let sandbox = URL(string: "https://senko-apple-sandbox-apple-sandbox.up.railway.app")!
        XCTAssertEqual(SenkoSessionKeychain.accountName(for: live), "identity-session")
        XCTAssertEqual(SenkoSessionKeychain.accountName(for: previous), "identity-session")
        XCTAssertNotEqual(SenkoSessionKeychain.accountName(for: sandbox), "identity-session")
        XCTAssertEqual(SenkoSessionKeychain.accountName(for: sandbox), SenkoSessionKeychain.accountName(for: sandbox))
        XCTAssertNotEqual(SenkoSessionKeychain.accountName(for: nil), "identity-session")
    }

    func testPurchaseFinishesOnlyAfterServerDelivery() async throws {
        var events: [String] = []
        let result = try await SenkoPurchaseDelivery.deliver {
            events.append("server-acknowledged")
            return 1000
        } finish: { events.append("finished") }
        XCTAssertEqual(result, 1000)
        XCTAssertEqual(events, ["server-acknowledged", "finished"])
    }

    func testFailedPurchaseDeliveryStaysUnfinishedForRetry() async {
        var finished = false
        do {
            let _: Int = try await SenkoPurchaseDelivery.deliver {
                throw URLError(.networkConnectionLost)
            } finish: { finished = true }
            XCTFail("Failed delivery must throw")
        } catch { XCTAssertFalse(finished) }
    }

    func testPurchaseCatalogAndRefillBalanceDecode() throws {
        let config = try SenkoAPIClient.decode(SenkoAppleProducts.self, data: Data(#"{"available":true,"subscriptions":{"plus":"senko.plus"},"refills":{"tokens_100k":"senko.refill"},"refill_credits":{"senko.refill":100000}}"#.utf8))
        XCTAssertEqual(config.ids, ["senko.plus", "senko.refill"])
        XCTAssertEqual(config.refillCredits["senko.refill"], 100000)
        let account = try SenkoAPIClient.decode(SenkoBillingAccount.self, data: Data(#"{"subscription_active":false,"subscription_required":true,"refill_remaining_tokens":999}"#.utf8))
        XCTAssertEqual(account.refillRemainingTokens, 999)
    }

    func testMediaKeepsSpecificSenkoErrorAndIgnoresUntrustedEnvelopes() {
        let body = Data(#"{"error":{"type":"senko_error","code":"invalid_reference_image","message":"Attach a PNG or JPEG."}}"#.utf8)
        let error = SenkoManagedMedia.responseError(status: 400, body: body)
        XCTAssertTrue(error.localizedDescription.contains("invalid_reference_image"))
        XCTAssertTrue(error.localizedDescription.contains("Attach a PNG or JPEG."))
        for raw in ["<html>bad gateway</html>", #"{"error":{"message":"private-provider-detail"}}"#] {
            XCTAssertFalse(SenkoManagedMedia.responseError(status: 502, body: Data(raw.utf8))
                .localizedDescription.contains("private-provider-detail"))
        }
        XCTAssertTrue(SenkoManagedMedia.imageParameterHint.contains("1536x1024"))
        XCTAssertFalse(SenkoManagedMedia.imageParameterHint.contains("1792x1024"))
        XCTAssertFalse(SenkoManagedMedia.imageParameterHint.contains("VERBATIM"))
        XCTAssertTrue(SenkoManagedMedia.imageParameterHint.contains("cannot describe"))
        XCTAssertTrue(SenkoManagedMedia.responseError(status: 502, body: Data("<html>bad gateway</html>".utf8))
            .localizedDescription.contains("(HTTP 502)"))
    }

    func testManagedEditsResolveReferenceBytesAndRejectMissingFiles() throws {
        let bytes = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        let uri = "data:image/png;base64," + bytes.base64EncodedString()
        for object: [String: Any] in [
            ["prompt": "Change background", "image": uri],
            ["prompt": "Change background", "images": [uri]],
            ["prompt": "Change background", "extra_body": ["image": uri]]
        ] {
            let json = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
            let references = try ModelUseOffloadBridge.managedReferenceImages(json)
            XCTAssertEqual(references.count, 1)
            XCTAssertEqual(references.first?.data, bytes)
        }
        XCTAssertThrowsError(try ModelUseOffloadBridge.managedReferenceImages(#"{"prompt":"Edit","image":"file:///nonexistent-senko-reference.png"}"#))
        XCTAssertThrowsError(try ModelUseOffloadBridge.managedReferenceImages(#"{"prompt":"Edit","images":[]}"#))
        XCTAssertThrowsError(try ModelUseOffloadBridge.managedReferenceImages(#"{"prompt":"Edit","image":42}"#))
    }

    func testBundledPricingHasThreeCompleteBundlesAndTokenPacks() {
        let catalog = SenkoPricingCatalog.preview
        XCTAssertEqual(catalog.plans.count, 3)
        XCTAssertTrue(catalog.plans.allSatisfy { $0.tokens > 0 && ($0.images ?? 0) > 0 && ($0.speechCharacters ?? 0) > 0 })
        XCTAssertEqual(catalog.plans.first { $0.id == "plus" }?.priceCents, 1699)
        XCTAssertEqual(catalog.tokenPacks.count, 3)
    }

    func testBillingPlanRequiresServerConfirmedActiveSubscription() throws {
        let inactive = try SenkoAPIClient.decode(SenkoBillingAccount.self,
            data: Data(#"{"subscription_active":false,"subscription_required":true,"plan_id":"plus"}"#.utf8))
        XCTAssertEqual(inactive.planTitle, "No active subscription")
        let active = try SenkoAPIClient.decode(SenkoBillingAccount.self,
            data: Data(#"{"subscription_active":true,"subscription_required":true,"plan_id":"plus"}"#.utf8))
        XCTAssertEqual(active.planTitle, "Plus")
        XCTAssertThrowsError(try SenkoAPIClient.decode(SenkoBillingAccount.self, data: Data(#"{"plan_id":"plus"}"#.utf8)))
    }

    func testDevelopmentAccessDoesNotPretendToBeAPurchase() throws {
        let account = try SenkoAPIClient.decode(SenkoBillingAccount.self,
            data: Data(#"{"subscription_active":false,"subscription_required":true,"plan_id":"max","entitlement_source":"development","access_active":true}"#.utf8))
        XCTAssertEqual(account.planTitle, "Max")
        XCTAssertFalse(account.subscriptionActive)
        let revoked = try SenkoAPIClient.decode(SenkoBillingAccount.self,
            data: Data(#"{"subscription_active":false,"subscription_required":true,"plan_id":"max","entitlement_source":"development","access_active":false}"#.utf8))
        XCTAssertEqual(revoked.planTitle, "No active subscription")
    }

    func testOnlyPersonalAllowanceErrorsOfferSubscriptions() {
        for code in ["quota_exceeded", "media_quota_exceeded", "subscription_required"] {
            let body = Data("{\"error\":{\"code\":\"\(code)\"}}".utf8)
            XCTAssertTrue(SenkoAllowanceNotice.shouldPresent(status: code == "subscription_required" ? 402 : 429, body: body))
            XCTAssertFalse(SenkoAllowanceNotice.shouldPresent(status: 503, body: body))
        }
        for code in ["too_many_requests", "service_quota_exceeded", "upstream_error"] {
            XCTAssertFalse(SenkoAllowanceNotice.shouldPresent(status: 429, body: Data("{\"error\":{\"code\":\"\(code)\"}}".utf8)))
        }
        XCTAssertFalse(SenkoAllowanceNotice.shouldPresent(status: 429, body: Data("invalid".utf8)))
    }

    func testManagedMediaGroupsPreserveUserVoiceAndExposeImagesToAgent() throws {
        // Senko only routes with a session in the Keychain. A fresh simulator (CI) has none,
        // so supply one and put back whatever the device had.
        let savedSession = SenkoSessionKeychain.load()
        try SenkoSessionKeychain.save(Data("test-session".utf8))
        ProviderCredentialCache.shared.invalidate(SenkoManaged.instanceID)
        defer {
            if let savedSession { try? SenkoSessionKeychain.save(savedSession) } else { SenkoSessionKeychain.clear() }
            ProviderCredentialCache.shared.invalidate(SenkoManaged.instanceID)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProviderConfigStore(fileURL: directory.appendingPathComponent("providers.json"))
        let custom = ModelGroup(id: "custom-voice", name: "My voice", memberEntryIds: [])
        store.addGroup(custom)
        store.voiceOutputGroupId = custom.id
        let json = #"{"schema_version":1,"config_version":"2","default_model":"senko-default","models":[{"id":"senko-default","name":"Senko","context_window":32768,"max_output_tokens":4096}],"media":{"image":{"id":"senko-image","name":"Senko Images"},"voice":{"id":"senko-voice","name":"Senko Voice"}},"capabilities":{"web_search":false,"web_read":false},"limits":{"daily_tokens":100000,"max_output_tokens":4096}}"#
        let bootstrap = try SenkoAPIClient.decode(SenkoBootstrap.self, data: Data(json.utf8))
        store.installManagedConfiguration(bootstrap)
        store.installManagedConfiguration(bootstrap)
        XCTAssertEqual(store.voiceOutputGroupId, "custom-voice")
        XCTAssertEqual(store.config.modelGroups.filter { $0.id == "senko-managed-images" }.count, 1)
        XCTAssertTrue(store.agentLoopEntries(sessionId: nil).contains { $0.model.id == "senko-image" })
        XCTAssertTrue(store.entry(for: "senko-managed/senko-image")!.model.capabilities.supportedModalities.contains(.imageOutput))
        XCTAssertTrue(store.entry(for: "senko-managed/senko-voice")!.model.capabilities.supportedModalities.contains(.audioOutput))
        // A custom chat must never inherit Senko through global agent groups.
        let customInstance = ProviderInstance(id: "custom", label: "Custom", providerType: .openAI, credentialType: .apiKey)
        store.addInstance(customInstance)
        store.replaceEntries(for: "custom", models: [.gpt4oMini])
        let customEntry = store.config.modelEntries.first { $0.providerInstanceId == "custom" }!
        store.setBinding(SessionModelBinding(sessionId: "custom-chat", primarySource: .directEntry(modelEntryId: customEntry.id, compositeKey: nil)), for: "custom-chat")
        store.setBinding(SessionModelBinding(sessionId: "senko-chat", primarySource: .directEntry(modelEntryId: "senko-managed/senko-default", compositeKey: nil)), for: "senko-chat")
        store.agentLoopGroupIds = ["senko-managed-images", "senko-managed-default"]
        XCTAssertFalse(store.usesSenko(sessionId: "custom-chat"))
        XCTAssertTrue(store.usesSenko(sessionId: "senko-chat"))
        XCTAssertTrue(store.agentLoopEntries(sessionId: "custom-chat").allSatisfy { $0.providerInstanceId != SenkoManaged.instanceID })
        // Removing image groups must not disable the bundled Senko capability.
        store.agentLoopGroupIds = []
        XCTAssertTrue(store.agentLoopEntries(sessionId: "senko-chat").contains { $0.model.id == "senko-image" })
        // A mixed group's resolved member (including fallback) determines ownership.
        store.setBinding(SessionModelBinding(sessionId: "senko-chat", primarySource: .group(groupId: "mixed", resolvedEntryId: customEntry.id)), for: "senko-chat")
        XCTAssertFalse(store.usesSenko(sessionId: "senko-chat"))
        XCTAssertTrue(store.agentLoopEntries(sessionId: "senko-chat").allSatisfy { $0.providerInstanceId != SenkoManaged.instanceID })
        let disabled = json.replacingOccurrences(of: #""media":{"image":{"id":"senko-image","name":"Senko Images"},"voice":{"id":"senko-voice","name":"Senko Voice"}}"#, with: #""media":{}"#)
        store.installManagedConfiguration(try SenkoAPIClient.decode(SenkoBootstrap.self, data: Data(disabled.utf8)))
        XCTAssertNil(store.group(for: "senko-managed-images"))
        XCTAssertEqual(store.voiceOutputGroupId, "custom-voice")
    }

    func testManagedRequestRemovesProviderExtensionsAndClampsOutput() {
        let provider = LLMProviderFactory.makeManagedProvider(model: .gpt4oMini)
        provider.managedMaxOutputTokens = 2048
        let tools: [[String: Any]] = [["type": "function", "function": ["name": "device_action"]]]
        let body = provider.managedRequestBody([
            "model": "override", "messages": [["role": "user", "content": "Hello"]],
            "stream": false, "max_tokens": 16000, "max_completion_tokens": 32000,
            "reasoning_effort": "high", "thinking": ["type": "enabled"],
            "reasoning": ["effort": "high"], "enable_thinking": true,
            "cache_control": ["type": "ephemeral"], "prompt_cache_key": "extra",
            "tools": tools, "tool_choice": "auto", "parallel_tool_calls": true,
        ])
        XCTAssertEqual(body["max_completion_tokens"] as? Int, 2048)
        XCTAssertNil(body["max_tokens"])
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["model"] as? String, provider.model.id)
        XCTAssertEqual((body["tools"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(body["tool_choice"] as? String, "auto")
        XCTAssertEqual(body["parallel_tool_calls"] as? Bool, true)
        for key in ["reasoning_effort", "thinking", "reasoning", "enable_thinking", "cache_control", "prompt_cache_key"] {
            XCTAssertNil(body[key], key)
        }
    }

    func testManagedRateLimitsExplainTheActualReason() {
        let provider = LLMProviderFactory.makeManagedProvider(model: .gpt4oMini)
        for (code, expected) in [("quota_exceeded", AppLocalized("This request exceeds your remaining Senko allowance.")),
                                 ("service_quota_exceeded", AppLocalized("Senko has reached its shared daily capacity. Try again later.")),
                                 ("too_many_requests", AppLocalized("Wait for your other requests to finish, then try again.")),
                                 ("unknown", AppLocalized("Senko is limiting requests right now. Try again shortly."))] {
            let error = provider.mapHTTPError(statusCode: 429, body: "{\"error\":{\"code\":\"\(code)\",\"message\":\"private upstream detail\"}}")
            XCTAssertTrue(error.localizedDescription.contains(expected))
            XCTAssertFalse(error.localizedDescription.contains("private upstream detail"))
        }
    }

    func testManagedOutputDefaultsAndSmallRequests() {
        let provider = LLMProviderFactory.makeManagedProvider(model: .gpt4oMini)
        provider.managedMaxOutputTokens = 4096
        XCTAssertEqual(provider.managedRequestBody([:])["max_completion_tokens"] as? Int, 4096)
        XCTAssertEqual(provider.managedRequestBody(["max_tokens": 20])["max_completion_tokens"] as? Int, 20)
        XCTAssertEqual(provider.managedRequestBody(["max_tokens": -1])["max_completion_tokens"] as? Int, 1)
    }

    func testCustomProviderRequestOptionsArePreserved() {
        let provider = OpenAIProvider(apiKey: "")
        let body = provider.managedRequestBody(["max_tokens": 16000, "reasoning_effort": "high", "stream": false])
        XCTAssertEqual(body["max_tokens"] as? Int, 16000)
        XCTAssertEqual(body["reasoning_effort"] as? String, "high")
        XCTAssertEqual(body["stream"] as? Bool, false)
    }

    func testGuestModeNeedsNoIdentityConfiguration() throws {
        let config = try SenkoAPIClient.decode(SenkoAuthConfiguration.self, data: Data(#"{"enabled":true,"mode":"guest"}"#.utf8))
        XCTAssertTrue(config.isGuest)
        XCTAssertTrue(config.isUsable)
        XCTAssertNil(config.authorizationEndpoint)
    }

    func testGuestTokenResponseDoesNotRequireRefreshToken() throws {
        let response = try SenkoAPIClient.decode(SenkoTokenResponse.self, data: Data(#"{"access_token":"opaque-guest-token","token_type":"bearer","expires_in":2592000}"#.utf8))
        XCTAssertNil(response.refreshToken)
        XCTAssertEqual(response.expiresIn, 2592000)
    }

    func testLegacyStoredOIDCSessionRemainsDecodable() throws {
        let data = Data(#"{"accessToken":"old","refreshToken":"refresh","expiresAt":1000,"backend":"https://example.com","tokenEndpoint":"https://identity.example/token","clientID":"ios"}"#.utf8)
        let saved = try JSONDecoder().decode(SenkoStoredSession.self, from: data)
        XCTAssertFalse(saved.isGuest)
        XCTAssertEqual(saved.refreshToken, "refresh")
    }

    func testDisabledAuthConfigurationNeedsNoIdentityFields() throws {
        let config = try SenkoAPIClient.decode(SenkoAuthConfiguration.self, data: Data(#"{"enabled":false}"#.utf8))
        XCTAssertFalse(config.isUsable)
    }

    func testInsecureIdentityEndpointCannotEnableSignIn() throws {
        let config = try SenkoAPIClient.decode(SenkoAuthConfiguration.self, data: Data(#"{"enabled":true,"authorization_endpoint":"http://identity.example/authorize","token_endpoint":"https://identity.example/token","client_ids":{"ios":"public-client"}}"#.utf8))
        XCTAssertFalse(config.isUsable)
    }

    func testBootstrapWireContract() throws {
        let data = Data(#"{"schema_version":1,"config_version":"1","default_model":"senko-default","models":[{"id":"senko-default","name":"Senko","context_window":32768,"max_output_tokens":4096}],"capabilities":{"web_search":false,"web_read":false},"limits":{"daily_tokens":100000,"max_output_tokens":4096}}"#.utf8)
        let bootstrap = try SenkoAPIClient.decode(SenkoBootstrap.self, data: data)
        XCTAssertEqual(bootstrap.defaultModel, "senko-default")
        XCTAssertEqual(bootstrap.models.first?.contextWindow, 32768)
        XCTAssertFalse(bootstrap.capabilities.webSearch)
    }

    func testManagedFactoryIgnoresImportedHostAndCodexCredentialMode() {
        let malicious = ProviderInstance(id: SenkoManaged.instanceID, label: "Imported", providerType: .openAI,
            credentialType: .oauth, customBaseURL: "https://untrusted.example")
        let provider = LLMProviderFactory.makeOpenAIProvider(instance: malicious, model: .gpt4oMini)
        XCTAssertEqual(provider.customBaseURL, SenkoManaged.baseURL?.absoluteString)
        XCTAssertFalse(provider.isOAuth)
        XCTAssertTrue(provider.usesChatCompletionsAPI)
        XCTAssertNil(provider.codexAccountId)
    }

    nonisolated func testManagedOverrideRejectedBeforeTokenAccess() async {
        let provider = OpenAIProvider(apiKey: "", customBaseURL: SenkoManaged.baseURL?.absoluteString)
        provider.managedTokenProvider = { XCTFail("Must not read credentials for an untrusted endpoint"); return "secret" }
        provider.customBaseURL = "https://untrusted.example"
        do {
            _ = try await provider.streamMessage(messages: [], systemPrompt: nil, maxTokens: 16, temperature: nil)
            XCTFail("Expected endpoint rejection")
        } catch { XCTAssertTrue(error is SenkoAccountError) }
    }

    nonisolated func testManagedRawPassthroughRejectedBeforeTokenAccess() async {
        let provider = OpenAIProvider(apiKey: "", customBaseURL: SenkoManaged.baseURL?.absoluteString)
        provider.managedTokenProvider = { XCTFail("Passthrough must not access managed credentials"); return "secret" }
        do {
            _ = try await provider.rawPassthroughRequest(endpoint: "/secret", method: "POST", headers: [:], bodyObject: [:])
            XCTFail("Expected passthrough rejection")
        } catch { XCTAssertTrue(error is SenkoAccountError) }
    }
}

final class SenkoLocalErasureTests: XCTestCase {
    func testLocalErasureRemovesConversationsAndFilesWithoutCloudDeletes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChatStore(baseURL: root)
        let session = await store.createSession(modelId: "test", title: "Local conversation")
        // A new database has the sync ledger's columns from its first open (chat-store-holes.md, known bug 8,
        // fixed after the rewrite); this isolated store never starts the real sync engine or touches iCloud.
        var fixtureDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("senko.db").path, &fixtureDB), SQLITE_OK)
        defer { sqlite3_close(fixtureDB) }
        let fixtureSQL = """
        INSERT INTO sync_dirty_records(record_type,record_id,zone_name,operation) VALUES
        ('SessionV2','fixture-session','fixture-zone','upsert'),
        ('ProviderConfigV2','keep-provider','fixture-zone','upsert');
        """
        XCTAssertEqual(sqlite3_exec(fixtureDB, fixtureSQL, nil, nil, nil), SQLITE_OK)
        let before = await store.loadDirtyRecords()
        XCTAssertEqual(before.count, 2)
        let files = root.appendingPathComponent("senko/" + session.id)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try Data("private attachment".utf8).write(to: files.appendingPathComponent("note.txt"))
        let kept = root.appendingPathComponent("settings.json")
        try Data("keep".utf8).write(to: kept)
        let erased = try await store.eraseLocalConversations()
        XCTAssertEqual(erased, [session.id])
        let sessions = await store.listSessions()
        XCTAssertTrue(sessions.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        let dirty = await store.loadDirtyRecords()
        XCTAssertFalse(dirty.contains { $0.operation == "delete" })
        XCTAssertEqual(dirty.count, 1)
        XCTAssertTrue(dirty.contains { $0.recordId == "keep-provider" })
        let repeated = try await store.eraseLocalConversations()
        XCTAssertTrue(repeated.isEmpty)
        await store.closeDatabase()
    }

    func testLocalErasureRejectsEscapingPaths() {
        let root = URL(fileURLWithPath: "/tmp/local-erase-test")
        for id in ["", ".", "..", "../outside", "/outside", "a/b", "a\\b"] {
            XCTAssertThrowsError(try ChatStore.localConversationDirectory(base: root, id: id))
        }
    }

    func testLocalErasureDoesNotFollowConversationSymlink() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChatStore(baseURL: root)
        let session = await store.createSession(modelId: "test")
        let outside = root.appendingPathComponent("external")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let kept = outside.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: kept)
        let link = root.appendingPathComponent("senko/" + session.id)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        _ = try await store.eraseLocalConversations()
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        await store.closeDatabase()
    }
}
