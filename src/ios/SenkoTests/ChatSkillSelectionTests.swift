import XCTest
@testable import Senko

@MainActor
final class ChatSkillSelectionTests: XCTestCase {
    @MainActor private final class Fixture {
        var reads: [String: Bool] = [:]
        var writes: [(String, String, Bool)] = []
        var gates: [CheckedContinuation<String, Never>] = []
        func model(session: String? = nil, creator: Bool = true) -> ChatSkillSelection {
            ChatSkillSelection(sessionID: session, createSession: creator ? { await withCheckedContinuation { self.gates.append($0) } } : nil,
                read: { id, _ in self.reads[id] ?? false },
                write: { id, session, enabled in self.reads[id] = enabled; self.writes.append((id, session, enabled)) })
        }
    }
    private func settle(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Expected asynchronous state did not arrive", file: file, line: line)
    }
    func testExistingChatWritesOnlyDistinctSelectedIDsWithoutCreatingAChat() {
        let fixture = Fixture(), model = fixture.model(session: "existing")
        model.apply(ids: ["a", "a", "b"], enabled: true)
        XCTAssertEqual(Set(fixture.writes.map { $0.0 }), ["a", "b"])
        XCTAssertEqual(fixture.writes.count, 2)
        XCTAssertTrue(fixture.writes.allSatisfy { $0.1 == "existing" && $0.2 })
        XCTAssertTrue(fixture.gates.isEmpty)
        XCTAssertFalse(model.resolving)
    }
    func testDraftReadsGlobalDefaultsUntilAnOverrideIsRequested() {
        let fixture = Fixture(), model = fixture.model()
        XCTAssertTrue(model.isEnabled(id: "on", defaultValue: true))
        XCTAssertFalse(model.isEnabled(id: "off", defaultValue: false))
        XCTAssertTrue(fixture.writes.isEmpty)
        XCTAssertTrue(fixture.gates.isEmpty)
    }
    func testDraftSharesOneCreationAndLatestPendingChoiceWins() async {
        let fixture = Fixture(), model = fixture.model()
        model.apply(ids: ["a"], enabled: true)
        model.apply(ids: ["a"], enabled: false)
        model.apply(ids: ["b"], enabled: true)
        XCTAssertFalse(model.isEnabled(id: "a", defaultValue: true))
        XCTAssertTrue(model.isEnabled(id: "b", defaultValue: false))
        await settle { fixture.gates.count == 1 }
        fixture.gates[0].resume(returning: "new-chat")
        await settle { !model.resolving }
        XCTAssertEqual(model.sessionID, "new-chat")
        XCTAssertEqual(fixture.reads, ["a": false, "b": true])
        XCTAssertEqual(fixture.writes.count, 2)
        model.apply(ids: ["c"], enabled: true)
        XCTAssertEqual(fixture.gates.count, 1)
        XCTAssertEqual(fixture.writes.last?.1, "new-chat")
    }
    func testEmptyScopeAndAbsentCreatorDoNotWriteOrCreate() {
        let fixture = Fixture(), model = fixture.model()
        model.apply(ids: [], enabled: true)
        XCTAssertFalse(model.resolving)
        XCTAssertTrue(fixture.gates.isEmpty)
        let unavailable = fixture.model(creator: false)
        unavailable.apply(ids: ["a"], enabled: true)
        XCTAssertFalse(unavailable.isEnabled(id: "a", defaultValue: false))
        XCTAssertFalse(unavailable.resolving)
        XCTAssertTrue(fixture.writes.isEmpty)
    }
    func testCancellationDiscardsPendingWritesEvenWhenCreatorCompletesLate() async {
        let fixture = Fixture(), model = fixture.model()
        model.apply(ids: ["old"], enabled: true)
        await settle { fixture.gates.count == 1 }
        model.cancel()
        model.apply(ids: ["new"], enabled: false)
        await settle { fixture.gates.count == 2 }
        fixture.gates[0].resume(returning: "abandoned")
        fixture.gates[1].resume(returning: "current")
        await settle { !model.resolving }
        XCTAssertEqual(model.sessionID, "current")
        XCTAssertEqual(fixture.writes.count, 1)
        XCTAssertEqual(fixture.writes.first?.0, "new")
        XCTAssertEqual(fixture.writes.first?.1, "current")
        XCTAssertEqual(fixture.writes.first?.2, false)
    }
    func testEmptyCreatedIDDoesNotWriteAndCanBeRetried() async {
        let fixture = Fixture(), model = fixture.model()
        model.apply(ids: ["a"], enabled: true)
        await settle { fixture.gates.count == 1 }
        fixture.gates[0].resume(returning: " \n")
        await settle { !model.resolving }
        XCTAssertNil(model.sessionID)
        XCTAssertTrue(fixture.writes.isEmpty)
        model.apply(ids: ["b"], enabled: true)
        await settle { fixture.gates.count == 2 }
        fixture.gates[1].resume(returning: "valid")
        await settle { !model.resolving }
        XCTAssertEqual(fixture.writes.count, 1)
        XCTAssertEqual(fixture.writes.first?.0, "b")
    }
    func testResolvedChatReadsAuthoritativeExternalOverrides() {
        let fixture = Fixture(), model = fixture.model(session: "existing")
        fixture.reads["skill"] = true
        XCTAssertTrue(model.isEnabled(id: "skill", defaultValue: false))
        fixture.reads["skill"] = false
        XCTAssertFalse(model.isEnabled(id: "skill", defaultValue: true))
    }
}
