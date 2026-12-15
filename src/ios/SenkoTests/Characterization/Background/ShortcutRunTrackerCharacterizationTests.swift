import Foundation
import UserNotifications
import XCTest
@testable import Senko

/// Black-box pins for the Shortcuts pending-run diagnostics (BI spec §7):
/// the persisted UserDefaults records, the foreground orphan scan and the
/// guidance notification's category.
@MainActor
final class ShortcutRunTrackerCharacterizationTests: XCTestCase {
    private let pendingKey = "shortcutDiag.pendingRuns.v1"
    private let notifiedKey = "shortcutDiag.notifiedRuns.v1"
    private var defaultsSnapshot: DefaultsSnapshot!
    private var switches: KeepAliveSwitches!
    private var fixture: SharedSessionFixture!
    private var categories: Set<UNNotificationCategory> = []

    override func setUp() async throws {
        defaultsSnapshot = DefaultsSnapshot([pendingKey, notifiedKey])
        switches = KeepAliveSwitches()
        fixture = SharedSessionFixture()
        categories = await CharNotificationCategories.current()
        UserDefaults.standard.removeObject(forKey: pendingKey)
        UserDefaults.standard.removeObject(forKey: notifiedKey)
    }

    override func tearDown() async throws {
        await fixture.cleanUp()
        switches.restore()
        defaultsSnapshot.restore()
        await CharNotificationCategories.set(categories)
    }

    private func pendingJSON() -> [String: Any]? {
        guard let data = UserDefaults.standard.data(forKey: pendingKey) else { return nil }
        return CharJSON.object(data)
    }

    private func notified() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: notifiedKey) ?? [])
    }

    /// A record as the old code wrote it (default JSONEncoder, Date as seconds
    /// since 2001), keyed by its id.
    private func writeRecord(id: String, intent: String = "SendPromptIntent", sessionId: String,
                             startedAt: Date, master: Bool = false, speak: Bool = false,
                             armed: Bool = false, reason: String? = "enhancedBackgroundEnabled=false;backgroundSpeakEnabled=false") {
        var all = pendingJSON() ?? [:]
        var record: [String: Any] = [
            "id": id, "intent": intent, "sessionId": sessionId,
            "startedAt": startedAt.timeIntervalSinceReferenceDate,
            "enhancedBackgroundEnabled": master, "backgroundSpeakEnabled": speak,
            "eagerKeepAliveArmed": armed,
        ]
        if let reason { record["eagerKeepAliveSkippedReason"] = reason }
        all[id] = record
        UserDefaults.standard.set(try! JSONSerialization.data(withJSONObject: all), forKey: pendingKey)
    }

    // MARK: Record format

    func testMarkPendingWritesOneRecordKeyedByItsId() throws {
        let bka = BackgroundKeepAliveManager.shared
        bka.enhancedBackgroundEnabled = false
        bka.backgroundSpeakEnabled = false
        let before = Date().timeIntervalSinceReferenceDate
        let id = ShortcutRunTracker.markPending(
            intent: "QuickTaskIntent", sessionId: "intent-eager:ABC",
            eagerKeepAliveArmed: false,
            eagerKeepAliveSkippedReason: "enhancedBackgroundEnabled=false;backgroundSpeakEnabled=false")
        let after = Date().timeIntervalSinceReferenceDate

        XCTAssertNotNil(UUID(uuidString: id), "record id is a UUID string")
        let all = try XCTUnwrap(pendingJSON())
        XCTAssertEqual(Array(all.keys), [id])
        let record = try XCTUnwrap(all[id] as? [String: Any])
        XCTAssertEqual(record.keys.sorted(), [
            "backgroundSpeakEnabled", "eagerKeepAliveArmed", "eagerKeepAliveSkippedReason",
            "enhancedBackgroundEnabled", "id", "intent", "sessionId", "startedAt",
        ])
        XCTAssertEqual(record["id"] as? String, id)
        XCTAssertEqual(record["intent"] as? String, "QuickTaskIntent")
        XCTAssertEqual(record["sessionId"] as? String, "intent-eager:ABC")
        XCTAssertEqual(record["enhancedBackgroundEnabled"] as? Bool, false)
        XCTAssertEqual(record["backgroundSpeakEnabled"] as? Bool, false)
        XCTAssertEqual(record["eagerKeepAliveArmed"] as? Bool, false)
        XCTAssertEqual(record["eagerKeepAliveSkippedReason"] as? String,
                       "enhancedBackgroundEnabled=false;backgroundSpeakEnabled=false")
        // Seconds since the 2001 reference date (JSONEncoder's default).
        let started = try XCTUnwrap(record["startedAt"] as? Double)
        XCTAssertGreaterThanOrEqual(started, before - 0.001)
        XCTAssertLessThanOrEqual(started, after + 0.001)
    }

    func testRecordSnapshotsSwitchesAndOmitsANilReason() throws {
        let bka = BackgroundKeepAliveManager.shared
        bka.enhancedBackgroundEnabled = true
        bka.backgroundSpeakEnabled = true
        let id = ShortcutRunTracker.markPending(intent: "FollowUpSessionIntent", sessionId: "s-1",
                                                eagerKeepAliveArmed: true, eagerKeepAliveSkippedReason: nil)
        let record = try XCTUnwrap(pendingJSON()?[id] as? [String: Any])
        XCTAssertEqual(record["enhancedBackgroundEnabled"] as? Bool, true)
        XCTAssertEqual(record["backgroundSpeakEnabled"] as? Bool, true)
        XCTAssertEqual(record["eagerKeepAliveArmed"] as? Bool, true)
        XCTAssertNil(record["eagerKeepAliveSkippedReason"], "nil reason is omitted, not null")
        ShortcutRunTracker.markCompleted(recordId: id, reason: "test")
    }

    func testMarkCompletedRemovesTheRecordAndTheKeyWhenEmpty() {
        let a = ShortcutRunTracker.markPending(intent: "SendPromptIntent", sessionId: "a",
                                               eagerKeepAliveArmed: false, eagerKeepAliveSkippedReason: nil)
        let b = ShortcutRunTracker.markPending(intent: "RetryRunIntent", sessionId: "b",
                                               eagerKeepAliveArmed: false, eagerKeepAliveSkippedReason: nil)
        XCTAssertEqual(Set((pendingJSON() ?? [:]).keys), [a, b])
        ShortcutRunTracker.markCompleted(recordId: "not-a-record", reason: "x")
        XCTAssertEqual(pendingJSON()?.count, 2, "unknown id is a no-op")
        ShortcutRunTracker.markCompleted(recordId: a, reason: "async.done")
        XCTAssertEqual(Array((pendingJSON() ?? [:]).keys), [b])
        ShortcutRunTracker.markCompleted(recordId: b, reason: "waitForResult.done")
        XCTAssertNil(UserDefaults.standard.object(forKey: pendingKey), "key removed when no records remain")
    }

    func testRecordWrittenByTheOldCodeIsReadBack() {
        // Fixture captured from the current encoder's shape; a rewrite must keep decoding it.
        let json = """
        {"0F0E0D0C-0000-4000-8000-000000000001":{"id":"0F0E0D0C-0000-4000-8000-000000000001",\
        "intent":"SendPromptIntent","sessionId":"sess-fixture","startedAt":\(Date().timeIntervalSinceReferenceDate - 5),\
        "enhancedBackgroundEnabled":true,"backgroundSpeakEnabled":false,"eagerKeepAliveArmed":false,\
        "eagerKeepAliveSkippedReason":"backgroundSpeakEnabled=false"}}
        """
        UserDefaults.standard.set(Data(json.utf8), forKey: pendingKey)
        // Reading = completing by id removes exactly that record.
        ShortcutRunTracker.markCompleted(recordId: "0F0E0D0C-0000-4000-8000-000000000001", reason: "fixture")
        XCTAssertNil(UserDefaults.standard.object(forKey: pendingKey))
    }

    // MARK: Foreground scan

    func testScanDropsRecordsOlderThan24HoursSilently() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = false
        writeRecord(id: "stale-1", sessionId: "intent-eager:x", startedAt: Date().addingTimeInterval(-24 * 3600 - 60))
        UserDefaults.standard.set(["stale-1"], forKey: notifiedKey)
        await ShortcutRunTracker.checkPendingOnForeground()
        XCTAssertNil(UserDefaults.standard.object(forKey: pendingKey))
        XCTAssertNil(UserDefaults.standard.object(forKey: notifiedKey), "stale ids are un-notified; empty key removed")
    }

    func testScanTreatsPlaceholderSessionAsUnverifiedAndNotifiesOnce() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = false
        writeRecord(id: "orphan-1", sessionId: "intent-eager:\(UUID().uuidString)", startedAt: Date().addingTimeInterval(-60))
        await ShortcutRunTracker.checkPendingOnForeground()
        XCTAssertNil(UserDefaults.standard.object(forKey: pendingKey), "record cleared after the scan")
        XCTAssertEqual(notified(), ["orphan-1"], "id remembered as notified even when the post is suppressed")
        // A second scan has nothing to do and keeps the notified set.
        await ShortcutRunTracker.checkPendingOnForeground()
        XCTAssertEqual(notified(), ["orphan-1"])
    }

    func testScanSilentlyClearsARunWhoseSessionAnsweredAfterItStarted() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = false
        let sid = await fixture.makeSession(title: "Answered")
        let started = Date().addingTimeInterval(-30)
        await fixture.append([
            SessionRows.user(sid, "hello", at: started.timeIntervalSince1970),
            // 1 s before startedAt is inside the 2 s tolerance.
            SessionRows.assistant(sid, "Here is the answer", at: started.timeIntervalSince1970 + 1),
        ])
        writeRecord(id: "verified-1", sessionId: sid, startedAt: started.addingTimeInterval(2))
        await ShortcutRunTracker.checkPendingOnForeground()
        XCTAssertNil(UserDefaults.standard.object(forKey: pendingKey))
        XCTAssertEqual(notified(), [], "verified completion is cleared without guidance")
    }

    func testScanDoesNotCountRepliesThatAreTooOldErroredBlankOrBridge() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = false
        let started = Date().addingTimeInterval(-30)
        let t = started.timeIntervalSince1970

        let old = await fixture.makeSession(title: "Old reply")
        await fixture.append([SessionRows.assistant(old, "Earlier answer", at: t - 3)])

        let errored = await fixture.makeSession(title: "Errored")
        var bad = SessionRows.assistant(errored, "partial", at: t + 1)
        bad.errorInfo = "boom"
        await fixture.append([bad])

        let blank = await fixture.makeSession(title: "Blank")
        await fixture.append([SessionRows.assistant(blank, "   \n", at: t + 1)])

        let bridge = await fixture.makeSession(title: "Bridge")
        await fixture.append([SessionRows.assistant(bridge, RawMessage.internalBridgeTexts[0], at: t + 1)])

        let empty = await fixture.makeSession(title: "No messages")

        let ids = ["old", "errored", "blank", "bridge", "empty"]
        for (id, sid) in zip(ids, [old, errored, blank, bridge, empty]) {
            writeRecord(id: id, sessionId: sid, startedAt: started)
        }
        await ShortcutRunTracker.checkPendingOnForeground()
        XCTAssertNil(UserDefaults.standard.object(forKey: pendingKey))
        XCTAssertEqual(notified(), Set(ids))
    }

    func testScanTreatsAStillActiveSessionAsUnverified() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = false
        let sid = await fixture.makeSession(title: "Running")
        let started = Date().addingTimeInterval(-30)
        await fixture.append([SessionRows.assistant(sid, "Answer", at: started.timeIntervalSince1970 + 1)])
        writeRecord(id: "active-1", sessionId: sid, startedAt: started)
        SessionActivityTracker.shared.setActive(sid, source: "char-test")
        defer { SessionActivityTracker.shared.setInactive(sid, source: "char-test") }
        await ShortcutRunTracker.checkPendingOnForeground()
        XCTAssertEqual(notified(), ["active-1"])
    }

    // MARK: Guidance category

    func testGuidanceRegistersItsCategoryWithoutWipingOthers() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = true
        await CharNotificationCategories.set([CharNotificationCategories.marker("CHAR_OTHER_CATEGORY")])
        writeRecord(id: "guidance-1", sessionId: "intent-eager:\(UUID().uuidString)", startedAt: Date().addingTimeInterval(-60))
        await ShortcutRunTracker.checkPendingOnForeground()
        let ids = await CharNotificationCategories.settled()
        XCTAssertTrue(ids.contains("SHORTCUT_KEEPALIVE_GUIDANCE"))
        XCTAssertTrue(ids.contains("CHAR_OTHER_CATEGORY"))
    }

    func testGuidanceSuppressedWhenTaskNotificationsAreOff() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = false
        await CharNotificationCategories.set([CharNotificationCategories.marker("CHAR_OTHER_CATEGORY")])
        writeRecord(id: "quiet-1", sessionId: "intent-eager:\(UUID().uuidString)", startedAt: Date().addingTimeInterval(-60))
        await ShortcutRunTracker.checkPendingOnForeground()
        let ids = await CharNotificationCategories.settled()
        XCTAssertEqual(ids, ["CHAR_OTHER_CATEGORY"], "a suppressed post touches no categories")
    }
}
