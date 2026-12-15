import CoreLocation
import UIKit
import UserNotifications
import XCTest
@testable import Senko

/// Black-box pins for the keep-alive settings, the eager arming used by the
/// intents, the interruption reminder back-off and the two notification
/// posters (BI spec §3.1, §3.8, §3.9, §6.1, §6.2).
@MainActor
final class KeepAliveCharacterizationTests: XCTestCase {
    private var switches: KeepAliveSwitches!
    private var defaultsSnapshot: DefaultsSnapshot!
    private var categories: Set<UNNotificationCategory> = []
    private var badge = 0

    override func setUp() async throws {
        switches = KeepAliveSwitches()
        defaultsSnapshot = DefaultsSnapshot([
            "enhancedBackgroundRemindInterval", "enhancedBackgroundInterruptionCount", "locationTrackingEnabled",
        ])
        categories = await CharNotificationCategories.current()
        badge = UIApplication.shared.applicationIconBadgeNumber
    }

    override func tearDown() async throws {
        switches.restore()
        defaultsSnapshot.restore()
        BackgroundInterruptionTracker.shared.dismiss()
        UIApplication.shared.applicationIconBadgeNumber = badge
        await CharNotificationCategories.set(categories)
    }

    // MARK: Settings

    func testMasterSwitchTurnsBackgroundAudioOnButNeverOff() {
        let bka = BackgroundKeepAliveManager.shared
        bka.enhancedBackgroundEnabled = false
        bka.backgroundSpeakEnabled = false
        bka.enhancedBackgroundEnabled = true
        XCTAssertTrue(bka.backgroundSpeakEnabled)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "enhancedBackgroundExecution") as? Bool, true)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "backgroundSpeakEnabled") as? Bool, true)
        bka.enhancedBackgroundEnabled = false
        XCTAssertTrue(bka.backgroundSpeakEnabled, "turning the master off leaves background audio alone")
        XCTAssertEqual(UserDefaults.standard.object(forKey: "enhancedBackgroundExecution") as? Bool, false)
    }

    func testEffectiveNeedsBothSwitches() {
        let bka = BackgroundKeepAliveManager.shared
        for (master, speak, effective) in [(false, false, false), (true, false, false), (false, true, false), (true, true, true)] {
            bka.enhancedBackgroundEnabled = master
            bka.backgroundSpeakEnabled = speak
            XCTAssertEqual(bka.enhancedBackgroundEffective, effective, "master=\(master) speak=\(speak)")
        }
    }

    func testSwitchesPersistUnderTheirKeys() {
        let bka = BackgroundKeepAliveManager.shared
        bka.backgroundNotificationsEnabled = false
        XCTAssertEqual(UserDefaults.standard.object(forKey: "backgroundNotificationsEnabled") as? Bool, false)
        bka.liveActivityPrivacyMode = true
        XCTAssertEqual(UserDefaults.standard.object(forKey: "liveActivityPrivacyMode") as? Bool, true)
        let location = bka.locationTrackingEnabled
        bka.locationTrackingEnabled = !location
        XCTAssertEqual(UserDefaults.standard.object(forKey: "locationTrackingEnabled") as? Bool, !location)
        bka.locationTrackingEnabled = location
    }

    func testSurvivalTierWithAudioLegAndWithNothing() {
        let bka = BackgroundKeepAliveManager.shared
        bka.enhancedBackgroundEnabled = false
        bka.backgroundSpeakEnabled = false
        XCTAssertEqual(bka.survivalTier, .short)
        bka.backgroundSpeakEnabled = true
        XCTAssertEqual(bka.survivalTier, .extended(location: false, audio: true),
                       "master off: location leg never counts")
        let status = bka.locationAuthStatus
        if status != .authorizedAlways && status != .authorizedWhenInUse {
            bka.enhancedBackgroundEnabled = true
            bka.backgroundSpeakEnabled = false
            XCTAssertEqual(bka.survivalTier, .short, "master on without location permission is still short")
        }
    }

    // MARK: Eager arming

    func testArmEagerlySkipReasonsAreStableStrings() {
        let bka = BackgroundKeepAliveManager.shared
        let cases: [(Bool, Bool, String)] = [
            (false, false, "enhancedBackgroundEnabled=false;backgroundSpeakEnabled=false"),
            (false, true, "enhancedBackgroundEnabled=false"),
        ]
        for (master, speak, reason) in cases {
            bka.enhancedBackgroundEnabled = master
            bka.backgroundSpeakEnabled = speak
            let sid = "char-arm-\(UUID().uuidString)"
            let result = bka.armEagerlyForShortcut(sessionId: sid, caller: "CharTest")
            XCTAssertFalse(result.armed)
            XCTAssertEqual(result.skipReason, reason)
            XCTAssertFalse(SessionActivityTracker.shared.activeSessions.contains(sid))
        }
        // Master on forces speak on, so "speak off" needs the switch flipped after.
        bka.enhancedBackgroundEnabled = true
        bka.backgroundSpeakEnabled = false
        let sid = "char-arm-\(UUID().uuidString)"
        let result = bka.armEagerlyForShortcut(sessionId: sid, caller: "CharTest")
        XCTAssertFalse(result.armed)
        XCTAssertEqual(result.skipReason, "backgroundSpeakEnabled=false")
        XCTAssertFalse(SessionActivityTracker.shared.activeSessions.contains(sid))
    }

    func testArmEagerlyMarksTheSessionActiveWhenBothSwitchesAreOn() {
        let bka = BackgroundKeepAliveManager.shared
        bka.enhancedBackgroundEnabled = true
        bka.backgroundSpeakEnabled = true
        let sid = "intent-eager:\(UUID().uuidString)"
        defer { SessionActivityTracker.shared.setInactive(sid, source: "char-test") }
        let result = bka.armEagerlyForShortcut(sessionId: sid, caller: "CharTest")
        XCTAssertTrue(result.armed)
        XCTAssertNil(result.skipReason)
        XCTAssertTrue(SessionActivityTracker.shared.activeSessions.contains(sid))
    }

    // MARK: Interruption reminder

    func testReminderBacksOffOneTwoFourEightTenAndCaps() {
        let tracker = BackgroundInterruptionTracker.shared
        UserDefaults.standard.removeObject(forKey: "enhancedBackgroundRemindInterval")
        XCTAssertEqual(tracker.remindInterval, 1, "absent = 1")
        UserDefaults.standard.set(-3, forKey: "enhancedBackgroundRemindInterval")
        XCTAssertEqual(tracker.remindInterval, 1, "non-positive = 1")
        UserDefaults.standard.removeObject(forKey: "enhancedBackgroundRemindInterval")
        var seen: [Int] = []
        for _ in 0..<5 {
            tracker.remindLaterAndDismiss()
            seen.append(UserDefaults.standard.integer(forKey: "enhancedBackgroundRemindInterval"))
        }
        XCTAssertEqual(seen, [2, 4, 8, 10, 10])
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "enhancedBackgroundInterruptionCount"), 0)
        XCTAssertFalse(tracker.showBanner)
    }

    func testBannerShowsOnTheNthInterruptionOnlyWithoutEffectiveKeepAlive() {
        let bka = BackgroundKeepAliveManager.shared
        let tracker = BackgroundInterruptionTracker.shared
        bka.enhancedBackgroundEnabled = false
        bka.backgroundSpeakEnabled = false
        UserDefaults.standard.set(2, forKey: "enhancedBackgroundRemindInterval")
        UserDefaults.standard.set(0, forKey: "enhancedBackgroundInterruptionCount")
        tracker.dismiss()
        // The tracker is shared: an expired background task in another test (ConversationBackgroundBoundaryTests)
        // leaves an interruption pending. A foreground with keep-alive in effect clears it without counting.
        bka.enhancedBackgroundEnabled = true
        bka.backgroundSpeakEnabled = true
        tracker.checkOnForeground()
        bka.enhancedBackgroundEnabled = false
        bka.backgroundSpeakEnabled = false

        tracker.checkOnForeground()
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "enhancedBackgroundInterruptionCount"), 0,
                       "foreground without a recorded interruption counts nothing")
        tracker.recordInterruption()
        tracker.checkOnForeground()
        XCTAssertFalse(tracker.showBanner)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "enhancedBackgroundInterruptionCount"), 1)
        tracker.recordInterruption()
        tracker.checkOnForeground()
        XCTAssertTrue(tracker.showBanner)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "enhancedBackgroundInterruptionCount"), 0)
        tracker.dismiss()

        bka.enhancedBackgroundEnabled = true
        bka.backgroundSpeakEnabled = true
        UserDefaults.standard.set(1, forKey: "enhancedBackgroundRemindInterval")
        tracker.recordInterruption()
        tracker.checkOnForeground()
        XCTAssertFalse(tracker.showBanner, "effective keep-alive never shows the banner")
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "enhancedBackgroundInterruptionCount"), 0)
    }

    // MARK: Shortcut notification poster (§6.1)

    func testShortcutPosterIsSilentWhenTaskNotificationsAreOff() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = false
        await CharNotificationCategories.set([CharNotificationCategories.marker("CHAR_OTHER_CATEGORY")])
        let before = UIApplication.shared.applicationIconBadgeNumber
        ShortcutNotification.post(id: "shortcut-start-char", title: "t", body: "b", sessionId: "char")
        let ids = await CharNotificationCategories.settled()
        XCTAssertEqual(ids, ["CHAR_OTHER_CATEGORY"])
        XCTAssertEqual(UIApplication.shared.applicationIconBadgeNumber, before)
    }

    func testShortcutPosterUsesItsCategoryAndBumpsTheBadge() async {
        BackgroundKeepAliveManager.shared.backgroundNotificationsEnabled = true
        await CharNotificationCategories.set([CharNotificationCategories.marker("CHAR_OTHER_CATEGORY")])
        XCTAssertEqual(ShortcutNotification.categoryId, "SHORTCUT_TASK")
        let before = UIApplication.shared.applicationIconBadgeNumber
        ShortcutNotification.post(id: "shortcut-start-char", title: "t", body: "b", sessionId: "char")
        XCTAssertEqual(UIApplication.shared.applicationIconBadgeNumber, before + 1)
        let ids = await CharNotificationCategories.settled()
        XCTAssertTrue(ids.contains("SHORTCUT_TASK"))
        XCTAssertTrue(ids.contains("CHAR_OTHER_CATEGORY"))
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["shortcut-start-char"])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["shortcut-start-char"])
    }

    // MARK: Background completion poster (§6.2)

    func testCompletionNotSentWhileTheAppWasActiveOrWhenSwitchedOff() async {
        let bka = BackgroundKeepAliveManager.shared
        await CharNotificationCategories.set([CharNotificationCategories.marker("CHAR_OTHER_CATEGORY")])
        let before = UIApplication.shared.applicationIconBadgeNumber
        bka.backgroundNotificationsEnabled = true
        bka.postBackgroundTaskNotification(sessionTitle: "T", responseSummary: "S", sessionId: "char",
                                           isError: false, wasBackground: false)
        bka.backgroundNotificationsEnabled = false
        bka.postBackgroundTaskNotification(sessionTitle: "T", responseSummary: "S", sessionId: "char",
                                           isError: false, wasBackground: true)
        let ids = await CharNotificationCategories.settled()
        XCTAssertEqual(ids, ["CHAR_OTHER_CATEGORY"])
        XCTAssertEqual(UIApplication.shared.applicationIconBadgeNumber, before)
    }

    func testCompletionFromBackgroundUsesItsCategoryAndBumpsTheBadge() async {
        let bka = BackgroundKeepAliveManager.shared
        bka.backgroundNotificationsEnabled = true
        await CharNotificationCategories.set([CharNotificationCategories.marker("CHAR_OTHER_CATEGORY")])
        let before = UIApplication.shared.applicationIconBadgeNumber
        bka.postBackgroundTaskNotification(sessionTitle: "T", responseSummary: "S", sessionId: "char-bg",
                                           isError: true, wasBackground: true)
        XCTAssertEqual(UIApplication.shared.applicationIconBadgeNumber, before + 1)
        let ids = await CharNotificationCategories.settled()
        XCTAssertTrue(ids.contains("BACKGROUND_TASK"))
        XCTAssertTrue(ids.contains("CHAR_OTHER_CATEGORY"))
    }

    // MARK: Elapsed format

    func testElapsedFormatInEnglish() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(BackgroundKeepAliveManager.formatElapsed(59, locale: en), "59s")
        XCTAssertEqual(BackgroundKeepAliveManager.formatElapsed(60, locale: en), "1m")
        XCTAssertEqual(BackgroundKeepAliveManager.formatElapsed(3599, locale: en), "59m 59s")
        XCTAssertEqual(BackgroundKeepAliveManager.formatElapsed(3600, locale: en), "1h")
        XCTAssertEqual(BackgroundKeepAliveManager.formatElapsed(3661, locale: en), "1h 1m")
        XCTAssertEqual(BackgroundKeepAliveManager.formatElapsed(90061, locale: en), "25h 1m")
    }
}
