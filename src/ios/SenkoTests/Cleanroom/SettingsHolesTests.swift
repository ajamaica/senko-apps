import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The holes of `docs/cleanroom/ios/settings-holes.md` that a test can see: the Appearance screen's text-size rows,
/// its language list, its title and the back-swipe guard, what a changed value reaches, and the export preview's
/// text, summary and bars. Each test names its hole.
///
/// Screens are hosted in windows of the test host with made-up data. Appearance gets its own defaults suite and its
/// own `FontSettings`, except in the two tests that follow a value to other windows: those use the app's own keys
/// and put every one of them back.
///
/// The settings sheet itself is not hosted: its first row asks the managed service for the account as soon as it
/// appears, and a test must not call a real service. The spec lists its two holes under "Not covered by tests".
@MainActor
final class SettingsHolesTests: XCTestCase {
    private var host: ChatScreenHost!
    private var suites: [String] = []
    private var savedDefaults: [String: Any?] = [:]
    private var savedFonts: (FontScaleLevel, FontScaleLevel, FontScaleLevel)?
    private var scratch: [URL] = []

    private static let levels: [(FontScaleLevel, String)] = [
        (.xSmall, "Extra small"), (.small, "Small"), (.default, "Default"),
        (.medium, "Medium"), (.large, "Large"), (.extraLarge, "Extra large"),
    ]
    private static let fontRows = ["Chat Input", "Message Text", "App text"]
    private static let fontKeys = ["fontSettings.chatInputScale", "fontSettings.messageBaseScale", "fontSettings.appBaseScale"]

    /// The language list in the order it is shown: the stored code and the name on the row.
    private static let languages: [(code: String, name: String)] = [
        ("", "System"), ("en", "English"), ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("ja", "日本語"),
        ("ko", "한국어"), ("es", "Español"), ("fr", "Français"), ("de", "Deutsch"), ("ru", "Русский"),
        ("id", "Bahasa Indonesia"), ("ms", "Bahasa Melayu"), ("fil", "Filipino"), ("th", "ไทย"), ("tr", "Türkçe"),
        ("pl", "Polski"), ("ro", "Română"), ("pt-BR", "Português (Brasil)"), ("hi", "हिन्दी"), ("uk", "Українська"),
        ("it", "Italiano"), ("vi", "Tiếng Việt"), ("nl", "Nederlands"), ("ar", "العربية"),
    ]

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        if let savedFonts {
            FontSettings.shared.chatInputScale = savedFonts.0
            FontSettings.shared.messageBaseScale = savedFonts.1
            FontSettings.shared.appBaseScale = savedFonts.2
        }
        savedFonts = nil
        for (key, value) in savedDefaults {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        savedDefaults = [:]
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        suites = []
        for url in scratch { try? FileManager.default.removeItem(at: url) }
        scratch = []
        // Let the appearance observer put every window back before the next test.
        try await Task.sleep(for: .milliseconds(200))
    }

    // MARK: Harness

    private final class Events {
        var log: [String] = []
    }

    private func suite() -> UserDefaults {
        let name = "SettingsHolesTests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func keep(_ keys: [String]) {
        for key in keys where savedDefaults[key] == nil { savedDefaults[key] = .some(UserDefaults.standard.object(forKey: key)) }
    }

    /// An adapter that changes nothing outside `defaults` and `fonts` and writes what it is asked to `events`.
    private func adapter(_ defaults: UserDefaults, fonts: FontSettings? = nil, events: Events = Events(),
                         icon: @escaping () -> String? = { nil }, icons: Bool = true) -> AppearanceSettingsAdapter {
        AppearanceSettingsAdapter(
            defaults: defaults,
            fonts: fonts ?? FontSettings(defaults: defaults, notificationCenter: NotificationCenter(), systemCategory: .large),
            alternateIconName: icon, supportsAlternateIcons: { icons },
            requestIcon: { name, done in events.log.append("icon:\(name ?? "nil")"); done(nil) },
            enqueueCompletion: { $0() },
            suspendForRemount: { events.log.append("suspend") },
            applyLanguage: { events.log.append("apply:\($0 ?? "nil")") })
    }

    private func appearance(_ adapter: AppearanceSettingsAdapter, width: CGFloat = 390, height: CGFloat = 1500,
                            settleFor seconds: TimeInterval = 1.0) -> UIWindow {
        host.host(NavigationStack { AppearanceSettingsView(adapter: adapter) }, width: width, height: height, settleFor: seconds)
    }

    private func nodes(_ window: UIWindow) -> [ChatScreenHost.Node] {
        _ = host.dump(window)   // SwiftUI fills its nodes in after a first walk
        return host.nodes(in: window)
    }

    private func sliders(_ window: UIWindow) -> [ChatScreenHost.Node] {
        nodes(window).filter { $0.traits.contains(.adjustable) && Self.fontRows.contains($0.label) }
    }

    private func buttons(_ label: String, _ window: UIWindow) -> [ChatScreenHost.Node] {
        nodes(window).filter { $0.label == label && $0.traits.contains(.button) }
    }

    private func views<T: UIView>(_ type: T.Type, in root: UIView) -> [T] {
        ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { views(type, in: $0) }
    }

    private func controllers<T: UIViewController>(_ type: T.Type, in root: UIViewController?) -> [T] {
        guard let root else { return [] }
        return ((root as? T).map { [$0] } ?? []) + root.children.flatMap { controllers(type, in: $0) }
    }

    /// Waits, for a bounded time, until `condition` holds.
    private func wait(_ window: UIWindow, upTo seconds: TimeInterval = 4, until condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            host.settle(window, 0.05)
        }
        return condition()
    }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("settings-holes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        scratch.append(folder)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// The window drawn to a bitmap, one pixel per point, read as (red, green, blue) from 0 to 255.
    private struct Picture {
        let width: Int
        let height: Int
        let bytes: [UInt8]
        func at(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            let column = min(max(Int(x.rounded()), 0), width - 1), row = min(max(Int(y.rounded()), 0), height - 1)
            let offset = (row * width + column) * 4
            return [Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2])]
        }
    }

    private func picture(_ window: UIWindow) throws -> Picture {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let cg = try XCTUnwrap(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                              bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return Picture(width: cg.width, height: cg.height, bytes: bytes)
    }

    private func near(_ a: [Int], _ b: [Int], _ tolerance: Int = 6) -> Bool {
        zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    // MARK: Appearance, hole 2: the text-size rows

    /// Hole 2: each of the three rows is a title, a smaller-text button, an adjustable control named after the row
    /// whose value is the level's name, and a larger-text button, in that order.
    func testH2_EachTextSizeRowHasItsTitleTwoStepButtonsAndAnAdjustableControl() {
        let window = appearance(adapter(suite()))
        let all = nodes(window)
        let wanted = Set(Self.fontRows + ["Decrease text size", "Increase text size"])
        let sequence = all.filter { wanted.contains($0.label) }.map { node -> String in
            node.traits.contains(.adjustable) ? "\(node.label)=\(node.value)" : node.traits.contains(.button) ? "[\(node.label)]" : node.label
        }
        XCTAssertEqual(sequence, Self.fontRows.flatMap {
            [$0, "[Decrease text size]", "\($0)=Default", "[Increase text size]"]
        })
    }

    /// Hole 2: a step button moves its own row one level, stores it before the tap returns, and names the new level.
    func testH2_AStepButtonMovesItsRowOneLevelAndStoresItAtOnce() throws {
        let defaults = suite()
        let window = appearance(adapter(defaults))
        for (row, key) in Self.fontKeys.enumerated() {
            let larger = try XCTUnwrap(buttons("Increase text size", window).dropFirst(row).first)
            XCTAssertTrue(larger.object.accessibilityActivate())
            XCTAssertEqual(defaults.object(forKey: key) as? Int, 1, "\(key) is written inside the tap")
            host.settle(window, 0.4)
            XCTAssertEqual(sliders(window).map(\.value), Self.fontRows.indices.map { $0 <= row ? "Medium" : "Default" })
        }
        let smaller = try XCTUnwrap(buttons("Decrease text size", window).dropFirst(1).first)
        XCTAssertTrue(smaller.object.accessibilityActivate())
        XCTAssertTrue(smaller.object.accessibilityActivate())
        XCTAssertEqual(Self.fontKeys.map { defaults.integer(forKey: $0) }, [1, -1, 1])
        host.settle(window, 0.4)
        XCTAssertEqual(sliders(window).map(\.value), ["Medium", "Small", "Medium"])
    }

    /// Hole 2: at the smallest level the smaller-text button is disabled, at the largest the larger-text one; every
    /// level shows its own name.
    func testH2_TheStepButtonsStopAtBothEndsAndEveryLevelIsNamed() throws {
        let defaults = suite()
        let fonts = FontSettings(defaults: defaults, notificationCenter: NotificationCenter(), systemCategory: .large)
        fonts.chatInputScale = .xSmall
        let window = appearance(adapter(defaults, fonts: fonts))
        for (index, (level, name)) in Self.levels.enumerated() {
            fonts.chatInputScale = level
            host.settle(window, 0.05)
            // One walk of the screen serves the three lookups; it is repeated until the row shows the new level.
            var all: [ChatScreenHost.Node] = []
            func slider() -> ChatScreenHost.Node? {
                all.first { $0.traits.contains(.adjustable) && Self.fontRows.contains($0.label) }
            }
            func button(_ label: String) -> ChatScreenHost.Node? {
                all.first { $0.label == label && $0.traits.contains(.button) }
            }
            _ = wait(window) {
                all = self.nodes(window)
                guard let shown = slider(), let smaller = button("Decrease text size"),
                      let larger = button("Increase text size") else { return false }
                let smallerOff = smaller.traits.contains(.notEnabled), largerOff = larger.traits.contains(.notEnabled)
                return shown.value == name && smallerOff == (index == 0) && largerOff == (index == Self.levels.count - 1)
            }
            XCTAssertEqual(slider()?.value, name)
            let smaller = try XCTUnwrap(button("Decrease text size"))
            let larger = try XCTUnwrap(button("Increase text size"))
            XCTAssertEqual(smaller.traits.contains(.notEnabled), index == 0, name)
            XCTAssertEqual(larger.traits.contains(.notEnabled), index == Self.levels.count - 1, name)
        }
        // A disabled button changes nothing.
        _ = try XCTUnwrap(buttons("Increase text size", window).first).object.accessibilityActivate()
        XCTAssertEqual(fonts.chatInputScale, .extraLarge)
        XCTAssertEqual(fonts.messageBaseScale, .default, "the other rows were never touched")
    }

    /// Hole 2: the adjustable control moves one level per increment or decrement and stays at either end.
    func testH2_TheAdjustableControlMovesOneLevelAndStaysAtTheEnds() throws {
        let defaults = suite()
        let fonts = FontSettings(defaults: defaults, notificationCenter: NotificationCenter(), systemCategory: .large)
        let window = appearance(adapter(defaults, fonts: fonts))
        /// The control once the screen shows the level the model holds, so its action starts from that level.
        func control() throws -> NSObject {
            let name = Self.levels.first { $0.0 == fonts.appBaseScale }?.1
            var node: ChatScreenHost.Node?
            _ = wait(window) {
                node = self.sliders(window).last
                return node?.value == name
            }
            return try XCTUnwrap(node).object
        }
        var seen: [FontScaleLevel] = []
        for _ in 0..<5 {
            try control().accessibilityIncrement()
            host.settle(window, 0.05)
            seen.append(fonts.appBaseScale)
        }
        XCTAssertEqual(seen, [.medium, .large, .extraLarge, .extraLarge, .extraLarge])
        XCTAssertEqual(defaults.integer(forKey: "fontSettings.appBaseScale"), 3)
        seen = []
        for _ in 0..<7 {
            try control().accessibilityDecrement()
            host.settle(window, 0.05)
            seen.append(fonts.appBaseScale)
        }
        XCTAssertEqual(seen, [.large, .medium, .default, .small, .xSmall, .xSmall, .xSmall])
        XCTAssertEqual(fonts.chatInputScale, .default)
        XCTAssertEqual(fonts.messageBaseScale, .default)
    }

    /// Hole 2: the title sits 6 above a row of a 48-wide button, 12 of space, the 48-high control, 12 of space and
    /// another 48-wide button; each button's letter is in the middle of its 48 by 48 area.
    func testH2_ARowIsATitleOverTwo48PointButtonsAroundTheControl() throws {
        let window = appearance(adapter(suite()))
        let all = nodes(window)
        let title = try XCTUnwrap(all.first { $0.label == "Chat Input" && !$0.traits.contains(.adjustable) }).frame
        let smaller = try XCTUnwrap(all.first { $0.label == "Decrease text size" }).frame
        let control = try XCTUnwrap(all.first { $0.label == "Chat Input" && $0.traits.contains(.adjustable) }).frame
        let larger = try XCTUnwrap(all.first { $0.label == "Increase text size" }).frame
        // A button's element is its letter; the letter is centred in the button's 48 by 48 frame.
        XCTAssertEqual(control.height, 48, accuracy: 0.5)
        XCTAssertEqual(control.minY - title.maxY, 6, accuracy: 0.5)
        XCTAssertEqual(smaller.midX, title.minX + 24, accuracy: 0.5, "the smaller button starts at the title's edge")
        XCTAssertEqual(control.minX, title.minX + 48 + 12, accuracy: 0.5)
        XCTAssertEqual(larger.midX, control.maxX + 12 + 24, accuracy: 0.5)
        XCTAssertEqual(smaller.midY, control.midY, accuracy: 0.5)
        XCTAssertEqual(larger.midY, control.midY, accuracy: 0.5)
        XCTAssertLessThan(smaller.height, larger.height, "the first letter is the smaller one")
        // The control takes the width the two buttons leave: the row ends where the title's row ends.
        let header = try XCTUnwrap(all.first { $0.label == "Font Size" }).frame
        XCTAssertEqual(larger.midX + 24, header.maxX - (title.minX - header.minX), accuracy: 0.5)
    }

    /// Hole 2: the control draws a white thumb over the current level's mark, with the track tinted up to it and
    /// plain after it; the six marks divide the control's width into five equal parts.
    func testH2_TheControlDrawsItsThumbAtTheLevelAndFillsUpToIt() throws {
        let defaults = suite()
        let fonts = FontSettings(defaults: defaults, notificationCenter: NotificationCenter(), systemCategory: .large)
        let window = appearance(adapter(defaults, fonts: fonts), width: 700)
        window.overrideUserInterfaceStyle = .light
        for (index, (level, name)) in Self.levels.enumerated() {
            fonts.messageBaseScale = level
            host.settle(window, 0.5)
            let node = try XCTUnwrap(sliders(window).first { $0.label == "Message Text" })
            XCTAssertEqual(node.value, name)
            let frame = window.convert(node.frame, from: nil)
            let image = try picture(window)
            func mark(_ step: Int) -> CGFloat { frame.minX + frame.width * CGFloat(step) / 5 }
            for step in 0..<6 {
                let colour = image.at(mark(step), frame.midY)
                XCTAssertEqual(near(colour, [255, 255, 255], 3), step == index, "\(name): mark \(step) is \(colour)")
            }
            // Between two marks only the track is drawn: tinted before the thumb, plain after it.
            let between = (0..<5).map { image.at((mark($0) + mark($0 + 1)) / 2, frame.midY) }
            let tinted = Array(between.prefix(index)), plain = Array(between.suffix(5 - index))
            for colour in tinted { XCTAssertTrue(near(colour, tinted[0]), "\(name): tinted track \(between)") }
            for colour in plain { XCTAssertTrue(near(colour, plain[0]), "\(name): plain track \(between)") }
            if let a = tinted.first, let b = plain.first { XCTAssertFalse(near(a, b, 12), "\(name): \(a) against \(b)") }
            if let a = tinted.first { XCTAssertTrue(near(a, [170, 66, 29], 8), "\(name): the tint is the settings accent, got \(a)") }
            // Above and below the 4-point track, between marks, the row's own background shows.
            let above = image.at((mark(0) + mark(1)) / 2, frame.midY - 8)
            XCTAssertTrue(near(above, image.at((mark(3) + mark(4)) / 2, frame.midY + 8)), "\(name): the track is thin")
        }
    }

    // MARK: Appearance, hole 1: icon choices and the language list

    /// Hole 1: the icon choices carry a name, a hint and a picture each, and the kept grid shows them in order.
    func testH1_TheIconChoicesKeepTheirNamesHintsAndOrder() throws {
        let events = Events()
        let window = appearance(adapter(suite(), events: events, icon: { "AppIcon-Dark" }))
        // The colour theme tiles above the icons include one named "Senko" too.
        let choices = nodes(window).filter {
            ["Senko", "Light", "Dark"].contains($0.label) && $0.traits.contains(.button) && !($0.object is UIView)
                && !$0.identifier.hasPrefix("appearance.colorTheme.")
        }
        XCTAssertEqual(choices.map(\.label), ["Senko", "Light", "Dark"])
        XCTAssertEqual(choices.map { $0.object.accessibilityHint ?? "" }, ["Cat mascot", "Always light", "Always dark"])
        XCTAssertEqual(choices.map { $0.traits.contains(.selected) }, [false, false, true])
        XCTAssertTrue(choices[1].object.accessibilityActivate())
        XCTAssertEqual(events.log, ["icon:AppIcon-Light"])
        for name in ["AlternateIcons/AppIcon-Senko", "AlternateIcons/AppIcon-Light", "AlternateIcons/AppIcon-Dark"] {
            XCTAssertNotNil(UIImage(named: name), name)
        }
    }

    /// Hole 1: the language page lists the 24 choices in their fixed order, each under its own name, and a tap
    /// hands that row's code on.
    func testH1_TheLanguageListKeepsItsOrderNamesAndCodes() throws {
        let defaults = suite()
        let events = Events()
        let window = appearance(adapter(defaults, events: events), height: 1700)
        XCTAssertTrue(try languageRow(window).object.accessibilityActivate())
        XCTAssertTrue(wait(window) { self.languageButtons(window).count == Self.languages.count }, "the language page opens")
        defaults.removeObject(forKey: "pendingSettingsReopen")
        // The rows read for one check are the ones tapped next: nothing changes in between.
        var rows = languageButtons(window)
        XCTAssertEqual(rows.map { self.name(of: $0) }, Self.languages.map(\.name))
        for (index, language) in Self.languages.enumerated().reversed() {
            events.log = []
            let row = try XCTUnwrap(rows.indices.contains(index) ? rows[index] : nil, language.name)
            XCTAssertTrue(row.object.accessibilityActivate())
            XCTAssertEqual(events.log, ["suspend", "apply:\(language.code.isEmpty ? "nil" : language.code)"], language.name)
            XCTAssertEqual(defaults.string(forKey: "appLanguage"), language.code, language.name)
            XCTAssertEqual(defaults.string(forKey: "pendingSettingsReopen"), "appearance")
            defaults.removeObject(forKey: "pendingSettingsReopen")
            host.settle(window, 0.05)
            var ticked: [String] = []
            _ = wait(window) {
                rows = self.languageButtons(window)
                ticked = rows.filter { $0.label != self.name(of: $0) || $0.traits.contains(.selected) }.map { self.name(of: $0) }
                return ticked == [language.name]
            }
            XCTAssertEqual(ticked, [language.name], "the tick follows the stored code")
        }
    }

    /// Hole 1: every code in the list has its localisation folder in the app, or choosing it would silently fall
    /// back to the system language.
    func testH1_EveryLanguageCodeHasItsLocalisationInTheApp() {
        for language in Self.languages where !language.code.isEmpty {
            XCTAssertNotNil(Bundle.main.path(forResource: language.code, ofType: "lproj"), language.code)
        }
    }

    /// Hole 1: the Language row on Appearance shows the stored code's own name, and "System" for no code or one
    /// the list does not have.
    func testH1_TheLanguageRowShowsTheStoredCodesName() throws {
        for (code, name) in [("", "System"), ("ja", "日本語"), ("pt-BR", "Português (Brasil)"), ("xx", "System")] {
            let defaults = suite()
            defaults.set(code, forKey: "appLanguage")
            let window = appearance(adapter(defaults), settleFor: 0.2)
            var found: ChatScreenHost.Node?
            _ = wait(window) {
                found = try? self.languageRow(window)
                return found.map { ($0.label + " " + $0.value).contains(name) } ?? false
            }
            let row = try XCTUnwrap(found, "\(code): no Language row")
            XCTAssertTrue((row.label + " " + row.value).contains(name), "\(code): \(row.label) | \(row.value)")
        }
    }

    private func languageRow(_ window: UIWindow) throws -> ChatScreenHost.Node {
        try XCTUnwrap(nodes(window).first { $0.label.hasPrefix("Language") && $0.traits.contains(.button) })
    }

    private func languageButtons(_ window: UIWindow) -> [ChatScreenHost.Node] {
        let names = Set(Self.languages.map(\.name))
        return nodes(window).filter { $0.traits.contains(.button) && names.contains(self.name(of: $0)) }
    }

    /// A row's name without the tick the selected row adds to its label.
    private func name(of node: ChatScreenHost.Node) -> String {
        node.label.components(separatedBy: ", ").first ?? node.label
    }

    // MARK: Appearance, holes 3 and 4: title and the back swipe

    /// Hole 3: the screen is titled "Appearance" with a small title.
    func testH3_TheScreenIsTitledAppearanceInline() throws {
        let window = appearance(adapter(suite()), height: 844)
        let bar = try XCTUnwrap(views(UINavigationBar.self, in: window).first)
        XCTAssertEqual(bar.topItem?.title, "Appearance")
        XCTAssertEqual(bar.topItem?.largeTitleDisplayMode, .never)
    }

    /// Holes 3 and 4: while Appearance is on screen its navigation controller's back swipe is off, so a sideways
    /// drag belongs to the text-size control; it is on again whenever the screen is not in the window.
    func testH3_H4_TheBackSwipeIsOffOnlyWhileAppearanceIsOnScreen() throws {
        let navigation = UINavigationController(rootViewController: UIViewController())
        let window = host.host(Embedded(controller: navigation), width: 390, height: 844)
        let swipe = try XCTUnwrap(navigation.interactivePopGestureRecognizer)
        XCTAssertTrue(swipe.isEnabled)

        let screen = UIHostingController(rootView: AppearanceSettingsView(adapter: adapter(suite())))
        navigation.pushViewController(screen, animated: false)
        XCTAssertTrue(wait(window) { !swipe.isEnabled }, "off once Appearance is in the window")

        navigation.pushViewController(UIViewController(), animated: false)
        XCTAssertTrue(wait(window) { swipe.isEnabled }, "on again under a screen pushed over Appearance")
        navigation.popViewController(animated: false)
        XCTAssertTrue(wait(window) { !swipe.isEnabled }, "off again when Appearance comes back")
        navigation.popViewController(animated: false)
        XCTAssertTrue(wait(window) { swipe.isEnabled }, "on again after leaving")

        // Known bug kept: leaving turns the swipe on even when something else had turned it off before.
        swipe.isEnabled = false
        navigation.pushViewController(UIHostingController(rootView: AppearanceSettingsView(adapter: adapter(suite()))), animated: false)
        host.settle(window, 0.5)
        XCTAssertFalse(swipe.isEnabled)
        navigation.popViewController(animated: false)
        XCTAssertTrue(wait(window) { swipe.isEnabled })
    }

    /// Hole 4: inside a `NavigationStack`, as in the app, the swipe that is turned off is that stack's own.
    func testH4_TheBackSwipeOfTheEnclosingStackIsTheOneTurnedOff() throws {
        let window = appearance(adapter(suite()), height: 844)
        let stacks = controllers(UINavigationController.self, in: window.rootViewController)
        XCTAssertFalse(stacks.isEmpty)
        XCTAssertTrue(wait(window) { stacks.contains { $0.interactivePopGestureRecognizer?.isEnabled == false } })
    }

    private struct Embedded: UIViewControllerRepresentable {
        let controller: UIViewController
        func makeUIViewController(context: Context) -> UIViewController { controller }
        func updateUIViewController(_ controller: UIViewController, context: Context) {}
    }

    // MARK: Review focus 4: a changed value reaches every window

    /// Review focus 4: the theme control stores 0, 1 or 2 under `appearanceMode` at once; every open window takes
    /// the style, a window opened later takes it too, and so does a value written while nobody is on the screen.
    func testFocus4_AThemeChoiceIsStoredAtOnceAndReachesEveryWindow() throws {
        keep(["appearanceMode"])
        UserDefaults.standard.removeObject(forKey: "appearanceMode")
        let screen = appearance(adapter(.standard, fonts: FontSettings(defaults: suite(), notificationCenter: NotificationCenter(),
                                                                       systemCategory: .large)), height: 844)
        let second = host.host(Color.clear, width: 390, height: 300)
        XCTAssertTrue(wait(screen) { screen.overrideUserInterfaceStyle == .unspecified && second.overrideUserInterfaceStyle == .unspecified },
                      "with nothing stored a window that shows follows the system")
        let control = try XCTUnwrap(views(UISegmentedControl.self, in: screen).first)
        XCTAssertEqual((0..<control.numberOfSegments).map { control.titleForSegment(at: $0) ?? "" }, ["System", "Light", "Dark"])

        for (segment, style) in [(2, UIUserInterfaceStyle.dark), (1, .light), (0, .unspecified), (2, .dark)] {
            control.selectedSegmentIndex = segment
            control.sendActions(for: .valueChanged)
            XCTAssertEqual(UserDefaults.standard.object(forKey: "appearanceMode") as? Int, segment, "stored inside the tap")
            XCTAssertTrue(wait(screen) { screen.overrideUserInterfaceStyle == style && second.overrideUserInterfaceStyle == style },
                          "segment \(segment) reaches both windows")
        }
        let later = host.host(Color.clear, width: 390, height: 300)
        XCTAssertTrue(wait(later) { later.overrideUserInterfaceStyle == .dark }, "a window opened afterwards starts dark")

        // Written by something other than the screen (the config tool, a second window's sheet, the app in the
        // background): the same observer applies it and the mounted control follows.
        UserDefaults.standard.set(1, forKey: "appearanceMode")
        XCTAssertTrue(wait(screen) { [screen, second, later].allSatisfy { $0.overrideUserInterfaceStyle == .light } })
        XCTAssertTrue(wait(screen) { control.selectedSegmentIndex == 1 })
    }

    /// Review focus 4 through hole 2: one step on "App text" is stored at once under the app's own key and moves
    /// the text size of every window that follows the app's text size, with no relaunch.
    func testFocus4_AnAppTextStepReachesEveryWindowAtOnce() throws {
        keep(Self.fontKeys)
        let shared = FontSettings.shared
        savedFonts = (shared.chatInputScale, shared.messageBaseScale, shared.appBaseScale)
        shared.resetToDefaults()
        var first: [DynamicTypeSize] = [], second: [DynamicTypeSize] = []
        let one = host.host(SizeProbe { first.append($0) }.appFontScale(), width: 200, height: 200)
        let two = host.host(SizeProbe { second.append($0) }.appFontScale(), width: 200, height: 200)
        let system = try XCTUnwrap(first.last)
        XCTAssertEqual(second.last, system)

        let screen = appearance(adapter(suite(), fonts: shared))
        let larger = try XCTUnwrap(buttons("Increase text size", screen).last)
        XCTAssertTrue(larger.object.accessibilityActivate())
        XCTAssertEqual(UserDefaults.standard.object(forKey: "fontSettings.appBaseScale") as? Int, 1)
        XCTAssertEqual(shared.chatInputScale, .default)
        XCTAssertEqual(shared.messageBaseScale, .default)
        let expected = FontScaleLevel.medium.adjusted(system)
        XCTAssertTrue(wait(one) { first.last == expected && second.last == expected }, "\(first) \(second)")
        _ = two
    }

    private struct SizeProbe: View {
        let report: (DynamicTypeSize) -> Void
        @Environment(\.dynamicTypeSize) private var size
        var body: some View {
            Color.clear.onChange(of: size, initial: true) { _, value in report(value) }
        }
    }

    // MARK: Export preview

    /// Hole 8: the sheet is titled "Export Preview" with a small title.
    func testH8_TheSheetIsTitledExportPreviewInline() throws {
        let window = host.host(ExportPreviewSheet(fileURL: nil, summary: nil), width: 390, height: 844, settleFor: 1.0)
        let bar = try XCTUnwrap(views(UINavigationBar.self, in: window).first)
        XCTAssertEqual(bar.topItem?.title, "Export Preview")
        XCTAssertEqual(bar.topItem?.largeTitleDisplayMode, .never)
    }

    /// Hole 7: the row of actions has 12 points above and below it and reaches down to the safe area.
    func testH7_TheActionRowHasTwelvePointsAboveAndBelow() throws {
        let text = try file("Made-up chat.txt", Data("Hello from a made-up chat".utf8))
        let window = host.host(ExportPreviewSheet(fileURL: text, summary: nil), width: 390, height: 844, settleFor: 1.0)
        let all = nodes(window)
        let actions = ["Copy", "Share", "Save to Files"].compactMap { label in all.first { $0.label == label && $0.traits.contains(.button) } }
        XCTAssertEqual(actions.count, 3)
        let size = try XCTUnwrap(all.first { $0.label == ExportPreviewText.size(of: text) })
        let row = actions.map { window.convert($0.frame, from: nil) }
        // Each action is as tall as its own label; the row is as tall as the tallest.
        let top = try XCTUnwrap(row.map(\.minY).min()), bottom = try XCTUnwrap(row.map(\.maxY).max())
        XCTAssertEqual(top - window.convert(size.frame, from: nil).maxY, 12, accuracy: 0.75)
        XCTAssertEqual(window.bounds.maxY - window.safeAreaInsets.bottom - bottom, 12, accuracy: 0.75)
    }

    /// Hole 9: one chat's export is shown as its text, starting 12 points inside the sheet, under the bar.
    func testH9_OneChatsExportIsShownAsItsText() throws {
        let content = "Hello from a made-up chat\nSecond line"
        let text = try file("Made-up chat.txt", Data(content.utf8))
        let window = host.host(ExportPreviewSheet(fileURL: text, summary: nil), width: 390, height: 844, settleFor: 1.0)
        XCTAssertTrue(wait(window) { self.nodes(window).contains { $0.label == content } }, "the text replaces the spinner")
        let shown = try XCTUnwrap(nodes(window).first { $0.label == content && $0.traits.contains(.staticText) })
        let frame = window.convert(shown.frame, from: nil)
        let bar = try XCTUnwrap(views(UINavigationBar.self, in: window).first)
        XCTAssertEqual(frame.minX, window.safeAreaInsets.left + 12, accuracy: 0.5)
        XCTAssertEqual(frame.minY, bar.convert(bar.bounds, to: window).maxY + 12, accuracy: 0.5)
        XCTAssertLessThanOrEqual(frame.maxX, window.bounds.maxX - window.safeAreaInsets.right - 12 + 0.5)
    }

    /// Hole 10: several chats' export is shown as six named values in a fixed order, 16 points inside the sheet
    /// and 14 apart.
    func testH10_SeveralChatsExportIsShownAsSixNamedValues() throws {
        let earliest = Date(timeIntervalSince1970: 1_700_000_000), latest = Date(timeIntervalSince1970: 1_700_090_000)
        let summary = ExportSummary(format: "JSON", sessionCount: 4, totalMessages: 120, attachmentCount: 3,
                                    earliest: earliest, latest: latest, fileSizeBytes: 1_234_567)
        let window = host.host(ExportPreviewSheet(fileURL: nil, summary: summary), width: 390, height: 844, settleFor: 1.0)
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let expected = [
            "Format", "JSON", "Sessions", "4", "Messages", "120",
            "Time range", "\(formatter.string(from: earliest)) ~ \(formatter.string(from: latest))",
            "Attachments", "3", "Estimated size", ExportPreviewText.byteCount(1_234_567),
        ]
        let texts = nodes(window).filter { expected.contains($0.label) && $0.traits.contains(.staticText) }
        XCTAssertEqual(texts.map(\.label), expected)
        let names = stride(from: 0, to: texts.count, by: 2).map { window.convert(texts[$0].frame, from: nil) }
        let values = stride(from: 1, to: texts.count, by: 2).map { window.convert(texts[$0].frame, from: nil) }
        let bar = try XCTUnwrap(views(UINavigationBar.self, in: window).first)
        XCTAssertEqual(names[0].minY, bar.convert(bar.bounds, to: window).maxY + 16, accuracy: 0.5)
        for (name, value) in zip(names, values) {
            XCTAssertEqual(name.minX, window.safeAreaInsets.left + 16, accuracy: 0.5)
            XCTAssertEqual(value.maxX, window.bounds.maxX - window.safeAreaInsets.right - 16, accuracy: 0.5)
        }
        let bottoms = zip(names, values).map { max($0.maxY, $1.maxY) }
        for (bottom, lower) in zip(bottoms, names.dropFirst()) {
            XCTAssertEqual(lower.minY - bottom, 14, accuracy: 0.5)
        }

        let bare = host.host(ExportPreviewSheet(fileURL: nil, summary: ExportSummary(format: "Plain Text", sessionCount: 2)),
                             width: 390, height: 844, settleFor: 1.0)
        let labels = nodes(bare).filter { $0.traits.contains(.staticText) }.map(\.label)
        XCTAssertEqual(labels.filter { ["Plain Text", "2", "0", "—", ExportPreviewText.byteCount(0)].contains($0) },
                       ["Plain Text", "2", "0", "—", "0", ExportPreviewText.byteCount(0)])
    }
}
