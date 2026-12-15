import Foundation
import UserNotifications
import XCTest
@testable import Senko

/// Saves the listed UserDefaults keys and puts them back (or removes them)
/// afterwards, so a characterization test can drive the app's real settings
/// on the shared simulator without leaving its own values behind.
final class DefaultsSnapshot {
    private let defaults: UserDefaults
    private var saved: [String: Any?] = [:]

    init(_ keys: [String], defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for key in keys { saved[key] = defaults.object(forKey: key) }
    }

    func restore() {
        for (key, value) in saved {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }
}

/// Reads and restores the app's registered notification categories.
@MainActor
enum CharNotificationCategories {
    static func current() async -> Set<UNNotificationCategory> {
        await UNUserNotificationCenter.current().notificationCategories()
    }

    static func identifiers() async -> Set<String> {
        Set(await current().map(\.identifier))
    }

    /// `setNotificationCategories` is applied asynchronously; poll until the
    /// set the test expects is visible (or give up after ~2 s).
    static func set(_ categories: Set<UNNotificationCategory>) async {
        UNUserNotificationCenter.current().setNotificationCategories(categories)
        let wanted = Set(categories.map(\.identifier))
        for _ in 0..<40 where await identifiers() != wanted {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Waits for categories to settle after a call under test.
    static func settled() async -> Set<String> {
        var last = await identifiers()
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(100))
            let now = await identifiers()
            if now == last { return now }
            last = now
        }
        return last
    }

    static func marker(_ id: String) -> UNNotificationCategory {
        UNNotificationCategory(identifier: id, actions: [], intentIdentifiers: [])
    }
}

/// The keep-alive switches the tests flip, saved and restored on the live
/// singleton (its `didSet`s write UserDefaults).
@MainActor
struct KeepAliveSwitches {
    private let master: Bool
    private let speak: Bool
    private let notifications: Bool
    private let privacy: Bool
    private let snapshot: DefaultsSnapshot

    init() {
        let bka = BackgroundKeepAliveManager.shared
        master = bka.enhancedBackgroundEnabled
        speak = bka.backgroundSpeakEnabled
        notifications = bka.backgroundNotificationsEnabled
        privacy = bka.liveActivityPrivacyMode
        snapshot = DefaultsSnapshot([
            "enhancedBackgroundExecution", "backgroundSpeakEnabled",
            "backgroundNotificationsEnabled", "liveActivityPrivacyMode",
        ])
    }

    func restore() {
        let bka = BackgroundKeepAliveManager.shared
        bka.enhancedBackgroundEnabled = master
        bka.backgroundSpeakEnabled = speak
        bka.backgroundNotificationsEnabled = notifications
        bka.liveActivityPrivacyMode = privacy
        snapshot.restore()
    }
}
