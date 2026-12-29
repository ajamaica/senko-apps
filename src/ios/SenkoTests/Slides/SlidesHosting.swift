import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Known noise: `model.create` and the first commands run the Rust engine through `sd_call`, which blocks the
/// calling (user-initiated) thread on the engine's own default-QoS thread, so the Thread Performance Checker prints
/// "priority inversion" warnings against `model.create` / `insertTextBox`. That is the frozen DeckSession/engine
/// boundary (the same call the app makes), not the helper; it is not fixable here.
///
/// Hosting for the Slides view tests: a DeckModel on a new presentation in its own Documents test folder (the same
/// `officeDocumentsTestFolder` default the UI tests pass), views in real windows, and SheetsRibbonTests' tree walk.
@MainActor
final class SlidesHosting {
    private(set) var windows: [UIWindow] = []
    private let folder = "slides-unit-\(UUID().uuidString)"
    private var models: [DeckModel] = []

    private var scene: UIWindowScene?

    /// Waits (up to 10 s) for the test host's active window scene, preferring the key window's, as SheetsRibbonTests does.
    func waitForScene() async throws {
        for attempt in 0..<100 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            scene = scenes.first { $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow) }
                ?? scenes.first { $0.activationState == .foregroundActive }
                // A system alert or a simulator that isn't drawing leaves the scene inactive; windows still host there.
                ?? (attempt >= 20 ? scenes.first { $0.activationState == .foregroundInactive } : nil)
            if let scene { return await Self.waitForIdentifiers(in: scene) }
            try await Task.sleep(for: .milliseconds(100))
        }
        _ = try XCTUnwrap(scene, "the test host's window scene connects")
    }

    /// UIKit loads its accessibility support a moment after the first `init` of a run asks for it, and a view made sooner
    /// never gets its identifier: tries new ones until one has it (up to 5 s).
    private static func waitForIdentifiers(in scene: UIWindowScene) async {
        for _ in 0..<50 where !awake {
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: TextField("", text: .constant("")).accessibilityIdentifier("hosting.awake"))
            window.isHidden = false
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(100))
            func named(_ view: UIView) -> Bool { identifier(view) == "hosting.awake" || view.subviews.contains(where: named) }
            awake = named(window)
            window.isHidden = true
        }
    }

    private var restoreAccessibility: (() -> Void)?
    private static var awake = false

    init() {
        UserDefaults.standard.set(folder, forKey: "officeDocumentsTestFolder")
        // Hosted unit tests don't start XCUITest's accessibility automation; without it SwiftUI exposes no accessibility
        // nodes (as SheetsRibbonTests does; a private API, tests only).
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        if let handle = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL),
           let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") {
            let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
            let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
            let previous = enabled()
            enable(1)
            restoreAccessibility = { enable(previous); dlclose(handle) }
        }
    }

    func tearDown() async {
        defer { restoreAccessibility?(); restoreAccessibility = nil }
        for model in models where model.snapshot != nil { await model.back() }
        for window in windows {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        windows = []
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(folder))
        UserDefaults.standard.removeObject(forKey: "officeDocumentsTestFolder")
    }

    /// A new presentation; `textBox` also inserts (and so selects) a text box holding "Text".
    func model(textBox: Bool = false) async throws -> DeckModel {
        let model = DeckModel()
        models.append(model)
        await model.create("Ribbon")
        XCTAssertNil(model.error)
        XCTAssertNotNil(model.snapshot)
        if textBox {
            await model.insertTextBox("Text")
            XCTAssertNil(model.error)
        }
        return model
    }

    /// `safeArea: false` lays the view out edge to edge, so a widths-exact check doesn't depend on the device's insets
    /// (iPhone Duo puts an 84-point side rail inset on every window). A `NavigationStack` in the view, or a view added to
    /// the window, still has the window's: `insets` sets those, for a test that means one screen (`.duoFolded`, `.zero`)
    /// whatever simulator runs it. `makeWindow`: a window of the test's own kind.
    func host<V: View>(_ view: V, width: CGFloat, height: CGFloat = 700, typeSize: DynamicTypeSize = .large,
                       safeArea: Bool = true, insets: UIEdgeInsets? = nil,
                       makeWindow: ((UIWindowScene) -> UIWindow)? = nil) -> UIWindow {
        // In the test host's window scene: SwiftUI builds no accessibility tree for a scene-less window (call waitForScene() in setUp).
        guard let scene else {
            XCTFail("no active window scene: call waitForScene() first")
            return UIWindow()
        }
        let window = makeWindow?(scene) ?? ScreenWindow.make(in: scene, insets: insets)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let controller = UIHostingController(rootView: view.dynamicTypeSize(typeSize))
        if !safeArea { controller.safeAreaRegions = [] }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        windows.append(window)
        settle(window)
        if let insets {
            // On a phone UIKit adds its status bar's height for a window's root controller, whatever the window says.
            let given = controller.view.safeAreaInsets
            controller.additionalSafeAreaInsets = UIEdgeInsets(top: insets.top - given.top, left: insets.left - given.left,
                                                               bottom: insets.bottom - given.bottom, right: insets.right - given.right)
            settle(window)
            XCTAssertEqual(controller.view.safeAreaInsets, insets, "the view has the insets the test names")
        }
        return window
    }

    /// Screenshot passes: draws `window` to `<SENKO_SHOT_DIR>/<name>.png` (TEST_RUNNER_SENKO_SHOT_DIR), light and then
    /// dark (`<name>-dark.png`); nothing without the variable.
    func shot(_ window: UIWindow, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for (style, suffix) in [(UIUserInterfaceStyle.light, ""), (.dark, "-dark")] {
            window.overrideUserInterfaceStyle = style
            settle(window, turns: 6)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try? image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)\(suffix).png"))
        }
        window.overrideUserInterfaceStyle = .unspecified
        settle(window, turns: 2)
    }

    func settle(_ window: UIWindow, turns: Int = 8) {
        for _ in 0..<turns {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.layoutIfNeeded()
        }
    }

    static func identifier(_ object: NSObject) -> String? {
        object.responds(to: Selector(("accessibilityIdentifier"))) ? object.value(forKey: "accessibilityIdentifier") as? String : nil
    }

    func elements(in window: UIWindow) -> [NSObject] {
        var found: [NSObject] = []
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 60 else { return }
            found.append(object)
            if let view = object as? UIView { view.subviews.forEach { walk($0, depth + 1) } }
            for child in object.accessibilityElements ?? [] { if let child = child as? NSObject { walk(child, depth + 1) } }
        }
        walk(window, 0)
        return found
    }

    func element(_ id: String, in window: UIWindow) -> NSObject? { elements(in: window).first { Self.identifier($0) == id } }

    func ids(in window: UIWindow) -> Set<String> { Set(elements(in: window).compactMap(Self.identifier)) }
}

/// A window with the safe area a test gives it, and with a rail on it the Duo's first slot, on any simulator.
final class ScreenWindow: UIWindow {
    private var insets = UIEdgeInsets.zero
    override var safeAreaInsets: UIEdgeInsets { insets }

    /// A plain window without `insets`, unless SENKO_HOST_INSETS (TEST_RUNNER_SENKO_HOST_INSETS, "top,left,bottom,right")
    /// has another screen's: "47,0,34,0" runs a class as on an iPhone with a notch and no side rail. On a Duo simulator
    /// UIKit's own bars and a `NavigationStack` still keep off the real rail.
    static func make(in scene: UIWindowScene, insets: UIEdgeInsets?) -> UIWindow {
        let sides = ProcessInfo.processInfo.environment["SENKO_HOST_INSETS"]?.split(separator: ",").compactMap { Double($0) } ?? []
        let screen = sides.count == 4 ? UIEdgeInsets(top: sides[0], left: sides[1], bottom: sides[2], right: sides[3]) : nil
        guard let insets = insets ?? screen else { return UIWindow(windowScene: scene) }
        let window = ScreenWindow(windowScene: scene)
        window.insets = insets
        // UIKit reckons the side rail's first slot from the screen it is on. For a window with square corners it finds no
        // room above that slot, and `WindowMetrics.sideRailSlot` takes the one it knows, measured on the Duo.
        window.cornerConfiguration = .uniformCorners(radius: .fixed(0))
        return window
    }
}

extension UIEdgeInsets {
    /// iPhone Duo folded: the side rail and the home indicator.
    static let duoFolded = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)
}
