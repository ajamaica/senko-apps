import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Senko

@MainActor
final class AppearanceSettingsModelTests: XCTestCase {
    private var names: [String] = []
    private func store() -> UserDefaults {
        let name = "AppearanceSettingsModelTests.\(UUID())"
        names.append(name)
        return UserDefaults(suiteName: name)!
    }
    override func tearDown() async throws {
        await MainActor.run {
            names.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
            names = []
        }
        try await super.tearDown()
    }
    private func make(_ defaults: UserDefaults,
                      icon: @escaping () -> String? = { nil },
                      request: @escaping (String?, @escaping (Error?) -> Void) -> Void = { _, done in done(nil) },
                      enqueue: @escaping (@escaping @MainActor @Sendable () -> Void) -> Void = { $0() },
                      suspend: @escaping () -> Void = {},
                      language: @escaping (String?) -> Void = { _ in }) -> AppearanceSettingsModel {
        AppearanceSettingsModel(adapter: AppearanceSettingsAdapter(
            defaults: defaults,
            fonts: FontSettings(defaults: defaults, notificationCenter: NotificationCenter(), systemCategory: .large),
            alternateIconName: icon, supportsAlternateIcons: { true },
            requestIcon: request, enqueueCompletion: enqueue,
            suspendForRemount: suspend, applyLanguage: language))
    }
    func testMascotPreferenceIsStoredForHome() {
        let d = store()
        var cancelled = 0
        let model = AppearanceSettingsModel(adapter: AppearanceSettingsAdapter(
            defaults: d,
            fonts: FontSettings(defaults: d, notificationCenter: NotificationCenter(), systemCategory: .large),
            alternateIconName: { nil }, supportsAlternateIcons: { true },
            requestIcon: { _, done in done(nil) }, enqueueCompletion: { $0() },
            suspendForRemount: {}, applyLanguage: { _ in },
            cancelMascotRefresh: { cancelled += 1 }))
        model.setShowMascot(true)
        XCTAssertEqual(cancelled, 0)
        model.setShowMascot(false)
        XCTAssertEqual(d.object(forKey: SenkoMascotStore.enabledKey) as? Bool, false)
        XCTAssertEqual(cancelled, 1)
    }
    func testDefaultsAndUnknownValuesAreNotMigrated() {
        let d = store()
        let m = make(d)
        XCTAssertEqual(m.themeMode, 0)
        XCTAssertEqual(m.language, "")
        XCTAssertEqual(m.selectedIconID, 0)
        XCTAssertFalse(m.fonts.isModified)
        d.set(99, forKey: "appearanceMode")
        d.set("unknown", forKey: "appLanguage")
        d.set(99, forKey: "fontSettings.appBaseScale")
        let loaded = make(d)
        XCTAssertEqual(loaded.themeMode, 99)
        XCTAssertEqual(loaded.language, "unknown")
        XCTAssertEqual(loaded.fonts.appBaseScale, .default)
        XCTAssertEqual(d.integer(forKey: "fontSettings.appBaseScale"), 99)
    }
    func testExternalPreferencesRemainVisibleWithoutRunningEffects() {
        let d = store()
        var effects = 0
        let m = make(d, suspend: { effects += 1 }, language: { _ in effects += 1 })
        d.set(2, forKey: "appearanceMode")
        d.set("ja", forKey: "appLanguage")
        XCTAssertEqual(m.themeMode, 2)
        XCTAssertEqual(m.language, "ja")
        XCTAssertEqual(effects, 0)
        m.selectTheme(1)
        XCTAssertEqual(d.integer(forKey: "appearanceMode"), 1)
        XCTAssertEqual(make(d).themeMode, 1)
    }
    func testColourThemeIsStoredAndAppliedWithoutReopeningAppearance() {
        let d = store()
        var events: [String] = []
        let model = AppearanceSettingsModel(adapter: AppearanceSettingsAdapter(
            defaults: d,
            fonts: FontSettings(defaults: d, notificationCenter: NotificationCenter(), systemCategory: .large),
            alternateIconName: { nil }, supportsAlternateIcons: { true },
            requestIcon: { _, done in done(nil) }, enqueueCompletion: { $0() },
            suspendForRemount: { events.append("suspend") }, applyLanguage: { _ in },
            applyColorTheme: { events.append("apply:\($0.rawValue):stored:\(d.integer(forKey: SenkoAppTheme.defaultsKey))") }))
        XCTAssertEqual(model.colorTheme, .senko)
        model.selectColorTheme(.senko)
        XCTAssertEqual(events, [])
        model.selectColorTheme(.terminal)
        // Colours switch before the stored value changes, because that change is what makes the windows draw again.
        // Nothing is rebuilt, so no chat is held and Settings is not asked to open again.
        XCTAssertEqual(events, ["apply:2:stored:0"])
        XCTAssertEqual(d.integer(forKey: SenkoAppTheme.defaultsKey), 2)
        XCTAssertNil(d.string(forKey: "pendingSettingsReopen"))
        XCTAssertEqual(model.colorTheme, .terminal)
        d.set(99, forKey: SenkoAppTheme.defaultsKey)
        XCTAssertEqual(model.colorTheme, .senko)
    }
    func testActualIconAndLegacyMappingsOverrideStoredNumber() {
        let d = store()
        d.set(5, forKey: "appIconMode")
        let cases: [(String?, Int)] = [(nil, 0), ("unknown", 0), ("AppIcon-Light", 1),
            ("AppIcon-LegacyLight", 1), ("AppIcon-Dark", 2), ("AppIcon-LegacyDark", 2), ("AppIcon-Senko", 0)]
        for (name, expected) in cases {
            XCTAssertEqual(make(d, icon: { name }).selectedIconID, expected)
        }
        XCTAssertEqual(d.integer(forKey: "appIconMode"), 5)
    }
    func testIconBusyNoOpAndSuccessWaitForMainCompletion() {
        let d = store()
        var actual: String?
        var complete: ((Error?) -> Void)?
        var queued: [@MainActor () -> Void] = []
        var requests: [String?] = []
        let m = make(d, icon: { actual }, request: { name, done in
            requests.append(name); complete = done
        }, enqueue: { queued.append($0) })
        m.selectIcon(id: 0, name: nil)
        XCTAssertTrue(requests.isEmpty)
        m.selectIcon(id: 2, name: "AppIcon-Dark")
        XCTAssertTrue(m.isChangingIcon)
        m.selectIcon(id: 1, name: "AppIcon-Light")
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(d.object(forKey: "appIconMode"))
        actual = "AppIcon-Dark"
        complete?(nil)
        XCTAssertTrue(m.isChangingIcon)
        XCTAssertEqual(queued.count, 1)
        queued.removeFirst()()
        XCTAssertFalse(m.isChangingIcon)
        XCTAssertNil(m.iconError)
        XCTAssertEqual(d.integer(forKey: "appIconMode"), 2)
        XCTAssertEqual(m.selectedIconID, 2)
    }
    func testIconFailureLeavesPersistenceAndCanBeDismissed() {
        let d = store()
        d.set(1, forKey: "appIconMode")
        var complete: ((Error?) -> Void)?
        let m = make(d, icon: { "AppIcon-Light" }, request: { _, done in complete = done })
        m.selectIcon(id: 2, name: "AppIcon-Dark")
        complete?(NSError(domain: "fixture", code: 1))
        XCTAssertFalse(m.isChangingIcon)
        XCTAssertEqual(m.iconError, "The app icon could not be changed. Please try again.")
        XCTAssertEqual(d.integer(forKey: "appIconMode"), 1)
        XCTAssertEqual(m.selectedIconID, 1)
        m.dismissIconError()
        XCTAssertNil(m.iconError)
    }
    func testLanguageOrderingIncludesSameSelectionAndSystem() {
        let d = store()
        var events: [String] = []
        let m = make(d, suspend: {
            XCTAssertEqual(d.string(forKey: "pendingSettingsReopen"), "appearance")
            events.append("suspend:\(d.string(forKey: "appLanguage") ?? "")")
        }, language: { code in
            XCTAssertEqual(d.string(forKey: "appLanguage"), code ?? "")
            events.append("apply:\(code ?? "system")")
        })
        m.selectLanguage("ja")
        m.selectLanguage("ja")
        m.selectLanguage("")
        XCTAssertEqual(events, ["suspend:", "apply:ja", "suspend:ja", "apply:ja", "suspend:ja", "apply:system"])
        XCTAssertEqual(d.string(forKey: "pendingSettingsReopen"), "appearance")
        XCTAssertEqual(m.language, "")
    }
    func testFontActionsUseExistingPersistenceOwnerAndReset() {
        let d = store()
        let m = make(d)
        m.setFont(.chatInput, .small)
        m.setFont(.message, .large)
        m.setFont(.app, .medium)
        XCTAssertTrue(m.fonts.isModified)
        let loaded = make(d)
        XCTAssertEqual(loaded.fonts.chatInputScale, .small)
        XCTAssertEqual(loaded.fonts.messageBaseScale, .large)
        XCTAssertEqual(loaded.fonts.appBaseScale, .medium)
        m.resetFonts()
        XCTAssertFalse(m.fonts.isModified)
        for key in ["fontSettings.chatInputScale", "fontSettings.messageBaseScale", "fontSettings.appBaseScale"] {
            XCTAssertEqual(d.integer(forKey: key), 0)
        }
    }
    func testStoredIconWriteOccursAfterBusyClears() {
        let d = store()
        d.set(0, forKey: "appIconMode")
        var complete: ((Error?) -> Void)?
        let m = make(d, request: { _, done in complete = done })
        var observed = false
        let subscription = m.$isChangingIcon.dropFirst().sink { busy in
            if !busy {
                observed = true
                XCTAssertEqual(d.integer(forKey: "appIconMode"), 0)
            }
        }
        m.selectIcon(id: 1, name: "AppIcon-Light")
        complete?(nil)
        XCTAssertTrue(observed)
        XCTAssertFalse(m.isChangingIcon)
        XCTAssertEqual(d.integer(forKey: "appIconMode"), 1)
        withExtendedLifetime(subscription) {}
    }

    func testExternalThemeWriteUpdatesTheMountedAppearanceControl() {
        let d = store()
        var effects = 0
        let adapter = AppearanceSettingsAdapter(
            defaults: d,
            fonts: FontSettings(defaults: d, notificationCenter: NotificationCenter(), systemCategory: .large),
            alternateIconName: { nil }, supportsAlternateIcons: { false },
            requestIcon: { _, _ in XCTFail("Unexpected icon request") },
            enqueueCompletion: { $0() },
            suspendForRemount: { effects += 1 }, applyLanguage: { _ in effects += 1 })
        let host = UIHostingController(rootView: NavigationStack {
            AppearanceSettingsView(adapter: adapter)
        })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        func controls(_ view: UIView) -> [UISegmentedControl] {
            (view as? UISegmentedControl).map { [$0] } ?? view.subviews.flatMap(controls)
        }
        func settle(_ selected: Int) -> Bool {
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline {
                window.layoutIfNeeded()
                if controls(host.view).first?.selectedSegmentIndex == selected { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            return false
        }
        XCTAssertTrue(settle(0))
        d.set(2, forKey: "appearanceMode")
        XCTAssertTrue(settle(2))
        d.set(1, forKey: "appearanceMode")
        XCTAssertTrue(settle(1))
        XCTAssertEqual(effects, 0)
    }

}
