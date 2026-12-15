import Combine
import SwiftUI
import UIKit

extension Notification.Name {
    /// Text metrics changed (message or app scale, or the system text size):
    /// anything that cached rendered text at the old size must rebuild it.
    static let fontSettingsMessageBaseChanged = Notification.Name("fontSettingsMessageBaseChanged")
}

/// A step the user picks on top of the system text size, stored as its raw value.
/// Local adjustments are independent of the system's accessibility category.
enum FontScaleLevel: Int, CaseIterable {
    case xSmall = -2
    case small = -1
    case `default` = 0
    case medium = 1
    case large = 2
    case extraLarge = 3

    var multiplier: CGFloat { [0.88, 0.94, 1, 1.06, 1.12, 1.21][rawValue + 2] }

    /// The system size moved by this many steps along the native list, held
    /// at either end. A size outside the list starts from the default (index 3).
    func adjusted(_ systemSize: DynamicTypeSize) -> DynamicTypeSize {
        let categories = DynamicTypeSize.nativeCategories.map(\.0)
        let current = categories.firstIndex(of: systemSize) ?? 3
        return categories[min(categories.count - 1, max(0, current + rawValue))]
    }
}

/// The three text-size preferences: chat input, message text and the rest of the app.
/// Persists each preference and publishes invalidation after its new metrics exist.
@MainActor
final class FontSettings: ObservableObject {
    static let shared = FontSettings()
    static let messageBaseChangedNotification = Notification.Name.fontSettingsMessageBaseChanged

    private enum Key {
        static let chatInput = "fontSettings.chatInputScale"
        static let messageBase = "fontSettings.messageBaseScale"
        static let appBase = "fontSettings.appBaseScale"
    }

    /// The composer only; it reads the value live, so nothing is invalidated.
    @Published var chatInputScale: FontScaleLevel {
        didSet { write(chatInputScale, was: oldValue, key: Key.chatInput, invalidates: false) }
    }
    @Published var messageBaseScale: FontScaleLevel {
        didSet { write(messageBaseScale, was: oldValue, key: Key.messageBase, invalidates: true) }
    }
    @Published var appBaseScale: FontScaleLevel {
        didSet { write(appBaseScale, was: oldValue, key: Key.appBase, invalidates: true) }
    }
    @Published private(set) var systemCategory: UIContentSizeCategory
    private let defaults: UserDefaults
    private let notificationCenter: NotificationCenter
    private var subscriptions = Set<AnyCancellable>()
    /// Set while `resetToDefaults` runs: writes record a pending invalidation
    /// instead of posting, so one reset posts at most once.
    private var batchedInvalidation: Bool?

    init(defaults: UserDefaults = .standard,
         notificationCenter: NotificationCenter = .default,
         systemCategory: UIContentSizeCategory? = nil) {
        self.defaults = defaults
        self.notificationCenter = notificationCenter
        self.systemCategory = systemCategory ?? UIApplication.shared.preferredContentSizeCategory
        chatInputScale = Self.stored(Key.chatInput, in: defaults)
        messageBaseScale = Self.stored(Key.messageBase, in: defaults)
        appBaseScale = Self.stored(Key.appBase, in: defaults)
        notificationCenter.publisher(for: UIContentSizeCategory.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                let category = notification.userInfo?[UIContentSizeCategory.newValueUserInfoKey] as? UIContentSizeCategory
                self?.updateSystemCategory(category ?? UIApplication.shared.preferredContentSizeCategory)
            }
            .store(in: &subscriptions)
    }

    var isModified: Bool {
        chatInputScale != .default || messageBaseScale != .default || appBaseScale != .default
    }

    /// Back to the system size everywhere, with a single invalidation (none
    /// if nothing that invalidates changed).
    func resetToDefaults() {
        batchedInvalidation = false
        chatInputScale = .default
        messageBaseScale = .default
        appBaseScale = .default
        let invalidate = batchedInvalidation == true
        batchedInvalidation = nil
        if invalidate { notifyTypographyChanged() }
    }

    func scaledChatInput(_ size: CGFloat) -> CGFloat { systemScaled(size) * chatInputScale.multiplier }
    func scaledMessage(_ size: CGFloat) -> CGFloat { systemScaled(size) * messageBaseScale.multiplier }
    func scaledApp(_ size: CGFloat) -> CGFloat { systemScaled(size, category: appCategory) }

    /// The text size the app's views draw at: the system size moved by the app's own step, as `appFontScale()`
    /// applies it to SwiftUI. UIKit measurements of chrome text use it to agree with what SwiftUI draws.
    var appCategory: UIContentSizeCategory {
        UIContentSizeCategory(senkoSize: appBaseScale.adjusted(DynamicTypeSize(senkoCategory: systemCategory)))
    }

    /// A missing or unknown stored value reads as the default and stays as stored.
    private static func stored(_ key: String, in defaults: UserDefaults) -> FontScaleLevel {
        FontScaleLevel(rawValue: defaults.integer(forKey: key)) ?? .default
    }

    /// The one write path for the three preferences: persist, then invalidate
    /// rendered text if the level really moved and the preference affects it.
    private func write(_ level: FontScaleLevel, was previous: FontScaleLevel, key: String, invalidates: Bool) {
        defaults.set(level.rawValue, forKey: key)
        guard invalidates, level != previous else { return }
        if batchedInvalidation != nil {
            batchedInvalidation = true
        } else {
            notifyTypographyChanged()
        }
    }

    private func systemScaled(_ size: CGFloat, category: UIContentSizeCategory? = nil) -> CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(
            for: size,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: category ?? systemCategory)
        )
    }

    private func updateSystemCategory(_ category: UIContentSizeCategory) {
        guard category != systemCategory else { return }
        systemCategory = category
        notifyTypographyChanged()
    }

    /// Posted on the next main-queue turn, once the published values (and so
    /// the new metrics) are visible to whoever re-measures.
    private func notifyTypographyChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.notificationCenter.post(name: Self.messageBaseChangedNotification, object: nil)
        }
    }
}
