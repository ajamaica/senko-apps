import XCTest
@testable import Senko

@MainActor
final class ThinkingRuleSettingsPersistenceTests: XCTestCase {
    func testActualDatabaseCommitReopenPreservesLatestHiddenFieldsAndOrder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("rules.db")
        // The closure's scope releases both database actors before the directory is removed.
        try await exerciseDatabase(url)
        try FileManager.default.removeItem(at: folder)
    }

    private func exerciseDatabase(_ url: URL) async throws {
        let db = try ProviderConfigDB(url: url)
        let instance = UUID().uuidString
        let first = ThinkingRule(kind: .custom, scope: .allModels, wireFormat: .omitEverything, label: "first")
        let original = ThinkingRule(kind: .custom, scope: .allModels,
            wireFormat: .customPath(path: "a", values: [.low: "low", .high: "high"], offValue: "off"), label: "second")
        let firstSaved = await db.upsertThinkingRule(first, instanceId: instance, sortOrder: 0)
        let secondSaved = await db.upsertThinkingRule(original, instanceId: instance, sortOrder: 1)
        XCTAssertTrue(firstSaved && secondSaved)
        var draft = ThinkingRuleDraft(existing: original)
        draft.label = "edited"
        var remote = original
        remote.wireFormat = .customPath(path: "remote", values: [.low: "updated", .high: "high", .ultra: "hidden"], offValue: "remote off")
        remote.reasoningEcho = .init(fieldName: "remote", timing: .afterToolUseOnly)
        let remoteSaved = await db.upsertThinkingRule(remote, instanceId: instance, sortOrder: 1)
        XCTAssertTrue(remoteSaved)
        let saved = await commitThinkingRule(draft, read: { await db.loadThinkingRules(instanceId: instance) },
            write: { await db.upsertThinkingRule($0, instanceId: instance, sortOrder: $1) })
        XCTAssertTrue(saved)
        let reopened = try ProviderConfigDB(url: url)
        let rows = await reopened.loadThinkingRules(instanceId: instance)
        XCTAssertEqual(rows.map(\.id), [first.id, original.id])
        XCTAssertEqual(rows.last?.wireFormat, remote.wireFormat)
        XCTAssertEqual(rows.last?.reasoningEcho, remote.reasoningEcho)
        XCTAssertEqual(rows.last?.label, "edited")
        let deleted = await db.deleteThinkingRule(id: original.id)
        XCTAssertTrue(deleted)
        let resurrection = await commitThinkingRule(draft, read: { await db.loadThinkingRules(instanceId: instance) },
            write: { await db.upsertThinkingRule($0, instanceId: instance, sortOrder: $1) })
        XCTAssertFalse(resurrection)
        let remaining = await reopened.loadThinkingRules(instanceId: instance)
        XCTAssertEqual(remaining.map(\.id), [first.id])
    }

    func testDatabaseNilCoercionAndUnreadableRowsAreOwnersExistingBehavior() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await characterizeOwner(folder.appendingPathComponent("rules.db"))
        try FileManager.default.removeItem(at: folder)
    }

    private func characterizeOwner(_ url: URL) async throws {
        let db = try ProviderConfigDB(url: url)
        let instance = UUID().uuidString
        let nilRule = ThinkingRule(kind: .custom, scope: .allModels, wireFormat: nil, label: "nil")
        let saved = await db.upsertThinkingRule(nilRule, instanceId: instance, sortOrder: 0)
        XCTAssertTrue(saved)
        for (index, json) in ["{\"kind\":\"future-format\"}", "unreadable"].enumerated() {
            let imported = await db.upsertThinkingRuleFromInbound(id: UUID().uuidString, instanceId: instance, sortOrder: index + 1,
                scopeKind: "allModels", scopePattern: nil, wireFormatJson: json, echoField: nil, echoTiming: nil,
                label: "future", createdAt: 1, updatedAt: 1)
            XCTAssertTrue(imported)
        }
        let loaded = await db.loadThinkingRules(instanceId: instance)
        XCTAssertEqual(loaded.map(\.id), [nilRule.id])
        XCTAssertEqual(loaded.first?.wireFormat, .omitEverything)
    }
}
