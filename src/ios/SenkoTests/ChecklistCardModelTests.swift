import XCTest
@testable import Senko

private final class MemoryTickStore: ChecklistTickStoring {
    var data: [String: [Int: Bool]] = [:]
    func overrides(forBody body: String) -> [Int: Bool] { data[body] ?? [:] }
    func set(_ done: Bool, index: Int, body: String) { data[body, default: [:]][index] = done }
}

@MainActor
final class ChecklistCardModelTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/checklist/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func model(_ name: String, store: MemoryTickStore) throws -> ChecklistCardModel {
        let body = try fixture(name)
        return ChecklistCardModel(block: try XCTUnwrap(ChecklistBlock.parse(body)), body: body, store: store)
    }

    func testLocalToggleFlipsAndPersists() async throws {
        let store = MemoryTickStore()
        let m = try model("local.json", store: store)
        XCTAssertEqual(m.done, [false, true, false])
        await m.toggle(0) { _, _ in XCTFail("local ticks must not run commands"); return nil }
        XCTAssertEqual(m.done, [true, true, false])
        XCTAssertEqual(m.doneCount, 2)
        XCTAssertEqual(try model("local.json", store: store).done, [true, true, false])
    }

    func testRemindersToggleRunsCompleteThenUndo() async throws {
        let store = MemoryTickStore()
        let m = try model("valid.json", store: store)
        var calls: [(String, [String])] = []
        let run: (String, [String]) async -> (output: String, exitCode: Int)? = { c, a in calls.append((c, a)); return (output: "{}", exitCode: 0) }
        await m.toggle(0, run: run)
        XCTAssertTrue(m.done[0])
        await m.toggle(0, run: run)
        XCTAssertFalse(m.done[0])
        XCTAssertEqual(calls.map(\.0), ["apple-reminders", "apple-reminders"])
        XCTAssertEqual(calls[0].1, ["complete", "--id", "x-apple-reminder://1"])
        XCTAssertEqual(calls[1].1, ["complete", "--id", "x-apple-reminder://1", "--undo"])
        XCTAssertTrue(m.pending.isEmpty)
        XCTAssertEqual(try model("valid.json", store: store).done[0], false)
    }

    func testRemindersFailureReverts() async throws {
        let store = MemoryTickStore()
        let m = try model("valid.json", store: store)
        await m.toggle(1) { _, _ in nil }
        XCTAssertTrue(m.done[1])  // Eggs was done; the failed --undo reverts to done
        XCTAssertTrue(m.pending.isEmpty)
        XCTAssertTrue(store.data.isEmpty)
    }

    func testReminderItemWithoutIdTicksLocally() async throws {
        let store = MemoryTickStore()
        let m = try model("valid.json", store: store)
        await m.toggle(2) { _, _ in XCTFail("item without id must not run commands"); return nil }
        XCTAssertTrue(m.done[2])
        XCTAssertEqual(store.data.values.first, [2: true])
    }

    func testDateOnlyDueHasNoTime() {
        let due = Date(timeIntervalSince1970: 1_790_000_000)
        let dateOnly = ChecklistFormat.dueText(ChecklistItem(id: nil, title: "a", done: false, due: due, dueDateOnly: true))
        let timed = ChecklistFormat.dueText(ChecklistItem(id: nil, title: "a", done: false, due: due))
        XCTAssertEqual(dateOnly, due.formatted(date: .abbreviated, time: .omitted))
        XCTAssertEqual(timed, due.formatted(date: .abbreviated, time: .shortened))
        XCTAssertNotEqual(dateOnly, timed)
        XCTAssertNil(ChecklistFormat.dueText(ChecklistItem(id: nil, title: "a", done: false, due: nil)))
    }

    func testCardHeights() throws {
        let local = try XCTUnwrap(ChecklistBlock.parse(fixture("local.json")))
        let remote = try XCTUnwrap(ChecklistBlock.parse(fixture("valid.json")))
        XCTAssertEqual(ChecklistAttachment.cardHeight(for: local), 162)
        XCTAssertEqual(ChecklistAttachment.cardHeight(for: remote), 34 + 200 + 48 + 8)
        let many = ChecklistBlock(title: nil, source: nil, list: nil,
                                  items: (0..<15).map { ChecklistItem(id: nil, title: "i\($0)", done: false, due: nil) })
        XCTAssertEqual(ChecklistAttachment.cardHeight(for: many), 550)
    }
}
