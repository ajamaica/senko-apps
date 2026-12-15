import XCTest
@testable import Senko

@MainActor
final class ThinkingRuleSettingsStoreTests: XCTestCase {
    func testUnavailableStoreReturnsFalse() async {
        let store = ProviderConfigStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertNil(store.db)
        var draft = ThinkingRuleDraft(existing: nil)
        draft.label = "new"
        let success = await commitThinkingRule(draft, read: { await store.thinkingRules(for: "unavailable") },
            write: { await store.saveThinkingRule($0, instanceId: "unavailable", sortOrder: $1) })
        XCTAssertFalse(success)
    }

    func testDisposableStoreSaveReloadAndIdentity() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SENKO_MODEL_SETTINGS_DISPOSABLE"] == "1",
                          "Requires root's dedicated disposable app container")
        try XCTSkipIf(UserDefaults.standard.bool(forKey: "cloudSync.v2.enabled"), "Sync must be inactive")
        let store = ProviderConfigStore.shared
        for _ in 0..<100 where store.db == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(store.db)
        let instance = UUID().uuidString
        var draft = ThinkingRuleDraft(existing: nil)
        draft.label = "Disposable rule"
        let id = draft.saveValue.id
        let saved = await commitThinkingRule(draft, read: { await store.thinkingRules(for: instance) },
            write: { await store.saveThinkingRule($0, instanceId: instance, sortOrder: $1) })
        let rows = await store.thinkingRules(for: instance)
        // Await cleanup of only this test's UUID, even when assertions below fail.
        let deleted = await store.deleteThinkingRule(id: id, instanceId: instance)
        XCTAssertTrue(saved)
        XCTAssertEqual(rows.map(\.id), [id])
        XCTAssertTrue(deleted)
    }
}
