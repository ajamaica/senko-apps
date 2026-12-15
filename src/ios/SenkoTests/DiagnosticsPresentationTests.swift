import Foundation
import XCTest
@testable import Senko

final class DiagnosticsPresentationTests: XCTestCase {
    func testJSONDisplayDecodesOnlyRealStrings() {
        XCTAssertEqual(auditDisplayJSON(#""line\n\"quote\"\\""#), "line\n\"quote\"\\")
        XCTAssertEqual(auditDisplayJSON(#""""#), "")
        XCTAssertEqual(auditDisplayJSON(#""\uD83D\uDE42""#), "🙂")
        for raw in ["false", "42", "null", #"{"a":1}"#, #"["x"]"#, "\"broken", #""bad\q""#] {
            XCTAssertEqual(auditDisplayJSON(raw), raw)
        }
        XCTAssertEqual(auditDisplayJSON(""), "—")
    }

    func testTabNormalization() {
        XCTAssertEqual(diagnosticsTab("config-audit"), "config-audit")
        for raw in ["logs", "crashes", "unknown", ""] { XCTAssertEqual(diagnosticsTab(raw), "logs") }
    }

    func testCalendarYesterdayAcrossSpringAndFallDSTAndBuckets() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        func at(_ text: String) -> Date { formatter.date(from: text)! }
        let spring = at("2026-03-09 00:30:00")
        for text in ["2026-03-08 01:30:00", "2026-03-08 23:59:00"] {
            XCTAssertEqual(auditAge(at(text), now: spring, calendar: calendar), .yesterday)
        }
        let fall = at("2026-11-02 00:30:00")
        for text in ["2026-11-01 00:01:00", "2026-11-01 23:59:00"] {
            XCTAssertEqual(auditAge(at(text), now: fall, calendar: calendar), .yesterday)
        }
        XCTAssertEqual(auditAge(at("2026-10-31 23:59:00"), now: fall, calendar: calendar), .date)
        XCTAssertEqual(auditAge(spring.addingTimeInterval(1), now: spring, calendar: calendar), .now)
        let noon = at("2026-03-09 12:00:00")
        for (seconds, expected) in [(59, AuditAge.now), (60, .minutes(1)), (3599, .minutes(59)), (3600, .hours(1))] {
            XCTAssertEqual(auditAge(noon.addingTimeInterval(-Double(seconds)), now: noon, calendar: calendar), expected)
        }
        XCTAssertEqual(auditAge(at("2026-03-07 23:59:00"), now: spring, calendar: calendar), .date)
    }

    @MainActor func testInventoryUsesOneOwnerSnapshotAndRetainsOrderAndEveryVisibleLog() async {
        let model = LogManagementViewModel(list: {
            [("crash-a.log", URL(fileURLWithPath: "/fixture/crash-a.log"), Date(timeIntervalSince1970: 3), 5, "crash"),
             ("minis-old.log", URL(fileURLWithPath: "/fixture/minis-old.log"), Date(timeIntervalSince1970: 2), 2, "running"),
             ("other.log", URL(fileURLWithPath: "/fixture/other.log"), Date(timeIntervalSince1970: 1), 3, "other")]
        })
        await model.load()
        XCTAssertEqual(model.totalSize, 10)
        XCTAssertEqual(model.logFiles.map(\.name), ["crash-a.log", "minis-old.log", "other.log"])
        XCTAssertEqual(model.runningFiles.map(\.name), ["minis-old.log", "other.log"])
        XCTAssertEqual(model.crashFiles.map(\.name), ["crash-a.log"])
        XCTAssertFalse(model.loading)
    }

    @MainActor func testOlderAndCancelledInventoryLoadsCannotPublish() async {
        let listing = SuspendedInventory()
        let model = LogManagementViewModel(list: { listing.list() })
        let first = Task { await model.load() }
        let started = await listing.waitUntilStarted()
        XCTAssertTrue(started, "Detached listing did not start within two seconds")
        guard started else { listing.release(); await first.value; return }
        await model.load()
        XCTAssertEqual(model.logFiles.map(\.name), ["new.log"])
        listing.release()
        await first.value
        XCTAssertEqual(model.logFiles.map(\.name), ["new.log"])

        let cancelledListing = SuspendedInventory()
        let cancelledModel = LogManagementViewModel(list: { cancelledListing.list() })
        let cancelled = Task { await cancelledModel.load() }
        let cancellationStarted = await cancelledListing.waitUntilStarted()
        XCTAssertTrue(cancellationStarted)
        cancelled.cancel()
        cancelledListing.release()
        await cancelled.value
        XCTAssertTrue(cancelledModel.logFiles.isEmpty)
        XCTAssertFalse(cancelledModel.loading)
    }

    @MainActor func testConfirmedRevertsRejectDuplicatesAndQueueResultsWhileTabIsAbsent() async {
        let bridge = SuspendedAuditBridge()
        let state = AuditRevertState(bridge: { await bridge.call($0) })
        let initialCalls = await bridge.callIDs()
        XCTAssertTrue(initialCalls.isEmpty)
        let first = state.confirm(id: "A")!
        XCTAssertNil(state.confirm(id: "A"))
        let second = state.confirm(id: "B")!
        XCTAssertEqual(state.pending, ["A", "B"])
        let ready = await bridge.waitUntilReady(count: 2)
        XCTAssertTrue(ready, "Bridge did not start both calls within two seconds")
        guard ready else { await bridge.finishAll(); await first.value; await second.value; return }
        await bridge.finish("A", .init(ok: false, reason: "policy denied: exact reason\nkeep this"))
        await first.value
        XCTAssertEqual(state.pending, ["B"])
        await bridge.finish("B", .init(ok: true, reason: nil))
        await second.value
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.result?.entryID, "A")
        XCTAssertEqual(state.result?.outcome.reason, "policy denied: exact reason\nkeep this")
        state.acknowledge()
        XCTAssertEqual(state.result?.entryID, "B")
        XCTAssertEqual(state.result?.outcome.ok, true)
        state.acknowledge()
        XCTAssertNil(state.result)
        state.acknowledge()
        XCTAssertNil(state.result)
        let calls = await bridge.callIDs()
        XCTAssertEqual(Set(calls), ["A", "B"])
        XCTAssertEqual(calls.count, 2)
    }
}

private final class SuspendedInventory: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var calls = 0
    private var started = false

    func list() -> [(name: String, url: URL, date: Date, size: Int64, type: String)] {
        let first = lock.withLock { calls += 1; started = true; return calls == 1 }
        if first { _ = gate.wait(timeout: .now() + 5) }
        let name = first ? "old.log" : "new.log"
        return [(name, URL(fileURLWithPath: "/fixture/\(name)"), Date(), 1, "running")]
    }
    func release() { gate.signal() }
    func waitUntilStarted() async -> Bool {
        for _ in 0..<2000 {
            if lock.withLock({ started }) { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return false
    }
}

private actor SuspendedAuditBridge {
    private var finished = false
    private var calls: [String] = []
    private var waits: [String: CheckedContinuation<AuditRevertOutcome, Never>] = [:]
    func call(_ id: String) async -> AuditRevertOutcome {
        guard !finished else { return .init(ok: false, reason: "test cleanup") }
        calls.append(id)
        return await withCheckedContinuation { waits[id] = $0 }
    }
    func callIDs() -> [String] { calls }
    func finish(_ id: String, _ outcome: AuditRevertOutcome) { waits.removeValue(forKey: id)?.resume(returning: outcome) }
    func finishAll() {
        finished = true
        let pending = waits.values
        waits.removeAll()
        for continuation in pending { continuation.resume(returning: .init(ok: false, reason: "test cleanup")) }
    }
    func waitUntilReady(count: Int) async -> Bool {
        for _ in 0..<2000 {
            if waits.count == count { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return false
    }
}
