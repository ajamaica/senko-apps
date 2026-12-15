import SwiftUI
import UIKit
import XCTest
@testable import Senko

final class AppDirectionTests: XCTestCase {
    /// The localizations the tests pretend the app ships: today's set has no right-to-left one.
    private static let shipped: Set<String> = ["en", "de", "fr", "ja"]
    private static func ships(_ code: String) -> Bool { shipped.contains(code) }
    private static func withHebrew(_ code: String) -> Bool { ships(code) || code == "he" || code == "ar" }

    func testEmptyFollowsTheSystem() {
        XCTAssertNil(AppDirection.layoutDirection(appLanguage: "", shipsLocalization: Self.ships))
    }

    /// A Hebrew device with no Hebrew localization: iOS resolves English, and Senko must not mirror English text.
    func testHebrewDeviceWithoutHebrewLocalizationIsLeftToRightAndNotForced() {
        XCTAssertNil(AppDirection.layoutDirection(appLanguage: "", shipsLocalization: Self.ships))
        XCTAssertEqual(AppDirection.systemDirection(resolvedLocalization: "en", forcedRightToLeft: false), .leftToRight)
    }

    /// Following the system, the direction is the resolved localization's, not the first preferred language's.
    func testEmptyFollowsTheResolvedLocalization() {
        XCTAssertEqual(AppDirection.systemDirection(resolvedLocalization: "he", forcedRightToLeft: false), .rightToLeft)
        XCTAssertEqual(AppDirection.systemDirection(resolvedLocalization: "ar", forcedRightToLeft: false), .rightToLeft)
        XCTAssertEqual(AppDirection.systemDirection(resolvedLocalization: "de", forcedRightToLeft: false), .leftToRight)
        XCTAssertEqual(AppDirection.systemDirection(resolvedLocalization: nil, forcedRightToLeft: false), .leftToRight)
    }

    /// Xcode's Right-to-Left Pseudolanguage keeps English but mirrors the app.
    func testPseudolanguageIsRightToLeft() {
        XCTAssertEqual(AppDirection.systemDirection(resolvedLocalization: "en", forcedRightToLeft: true), .rightToLeft)
    }

    /// Once Senko ships a right-to-left localization, choosing it forces right-to-left.
    func testShippedRightToLeftLanguageForcesRightToLeft() {
        XCTAssertEqual(AppDirection.layoutDirection(appLanguage: "ar", shipsLocalization: Self.withHebrew), .rightToLeft)
        XCTAssertEqual(AppDirection.layoutDirection(appLanguage: "he", shipsLocalization: Self.withHebrew), .rightToLeft)
    }

    /// Arabic chosen before the app ships it: the text stays English, so nothing is mirrored.
    func testUnshippedRightToLeftLanguageDoesNotForce() {
        XCTAssertNil(AppDirection.layoutDirection(appLanguage: "ar", shipsLocalization: Self.ships))
    }

    /// English chosen in Senko on a right-to-left system: forced left-to-right.
    func testInAppEnglishOnRightToLeftSystemForcesLeftToRight() {
        XCTAssertEqual(AppDirection.layoutDirection(appLanguage: "en", shipsLocalization: Self.ships), .leftToRight)
    }

    func testDirectionChangesWithLanguage() {
        XCTAssertEqual(AppDirection.layoutDirection(appLanguage: "ar", shipsLocalization: Self.withHebrew), .rightToLeft)
        XCTAssertEqual(AppDirection.layoutDirection(appLanguage: "de", shipsLocalization: Self.withHebrew), .leftToRight)
    }

    func testUnknownCodeFollowsTheSystem() {
        XCTAssertNil(AppDirection.layoutDirection(appLanguage: "zz", shipsLocalization: Self.ships))
    }

    /// The real bundle: English and Arabic ship (Arabic forces right-to-left); other right-to-left
    /// languages don't ship, so picking them follows the system.
    func testRealBundleShipsArabicButNotOtherRightToLeftLanguages() {
        XCTAssertTrue(AppDirection.shipsLocalization("en"))
        XCTAssertEqual(AppDirection.layoutDirection(appLanguage: "ar", shipsLocalization: AppDirection.shipsLocalization),
                       .rightToLeft)
        for code in ["he", "fa", "ur"] {
            XCTAssertNil(AppDirection.layoutDirection(appLanguage: code, shipsLocalization: AppDirection.shipsLocalization), code)
        }
    }
}

/// Sheets take their direction from UIKit traits, so `apply` overrides the scene's layout direction trait (RTL tour,
/// 2026-11-09: with Senko's own language right-to-left on an English device, Settings opened left-to-right).
@MainActor
final class AppDirectionSceneTraitTests: XCTestCase {
    private var snapshot: DirectionStateSnapshot?

    override func setUp() async throws {
        snapshot = DirectionStateSnapshot()
    }

    override func tearDown() async throws {
        snapshot?.restore()
    }

    func testApplyOverridesEverySceneAndReachesNewControllers() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        AppDirection.apply(.rightToLeft)
        XCTAssertEqual(scene.traitOverrides.layoutDirection, .rightToLeft)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        controller.updateTraitsIfNeeded()
        XCTAssertEqual(controller.traitCollection.layoutDirection, .rightToLeft)

        AppDirection.apply(.leftToRight)
        XCTAssertEqual(scene.traitOverrides.layoutDirection, .leftToRight)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        controller.updateTraitsIfNeeded()
        XCTAssertEqual(controller.traitCollection.layoutDirection, .leftToRight)
    }

    /// Following the system (Senko's language empty), nothing is forced, so iOS's own direction stands: the resolved
    /// localization's, or Xcode's Right-to-Left Pseudolanguage. After an override, following the system again resets
    /// the proxies and drops the scene's trait override.
    func testFollowingTheSystemLeavesProxiesAndScenesUnforced() throws {
        let scene = try XCTUnwrap(DirectionStateSnapshot.connectedScenes.first)
        AppDirection.apply(.rightToLeft)
        XCTAssertEqual(AppDirection.forced, .rightToLeft)
        XCTAssertEqual(UIView.appearance().semanticContentAttribute, .forceRightToLeft)

        AppDirection.apply(nil)
        XCTAssertNil(AppDirection.forced)
        XCTAssertEqual(AppDirection.current, AppDirection.system)
        XCTAssertFalse(scene.traitOverrides.contains(UITraitLayoutDirection.self))
        XCTAssertEqual(UIView.appearance().semanticContentAttribute, .unspecified)
        XCTAssertEqual(UINavigationBar.appearance().semanticContentAttribute, .unspecified)
        XCTAssertEqual(UIToolbar.appearance().semanticContentAttribute, .unspecified)

        // A window appearing while following the system gets no override either.
        AppDirection.applyTraits(to: scene)
        XCTAssertFalse(scene.traitOverrides.contains(UITraitLayoutDirection.self))
    }

    /// Following the system from the start touches no proxy: a value set elsewhere survives `apply(nil)`.
    func testFollowingTheSystemWithoutAPriorOverrideTouchesNoProxy() {
        AppDirection.apply(nil)
        UIToolbar.appearance().semanticContentAttribute = .forceLeftToRight
        AppDirection.apply(nil)
        XCTAssertEqual(UIToolbar.appearance().semanticContentAttribute, .forceLeftToRight)
    }

    /// The root modifier: an override wins; nil keeps the direction the view inherited.
    func testRootModifierKeepsTheInheritedDirectionWhenFollowing() {
        func seen(_ override: LayoutDirection?, inherited: LayoutDirection) -> LayoutDirection? {
            var seen: LayoutDirection?
            let host = UIHostingController(rootView: DirectionProbe { seen = $0 }
                .appDirection(override)
                .environment(\.layoutDirection, inherited))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            return seen
        }
        XCTAssertEqual(seen(nil, inherited: .rightToLeft), .rightToLeft)
        XCTAssertEqual(seen(nil, inherited: .leftToRight), .leftToRight)
        XCTAssertEqual(seen(.leftToRight, inherited: .rightToLeft), .leftToRight)
        XCTAssertEqual(seen(.rightToLeft, inherited: .leftToRight), .rightToLeft)
    }

    /// A SwiftUI view hosted by its own controller (as a sheet is) reads the scene's direction, not the system's.
    func testHostedSwiftUIReadsTheSceneDirection() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        AppDirection.apply(.rightToLeft)
        var seen: LayoutDirection?
        let host = UIHostingController(rootView: DirectionProbe { seen = $0 })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(seen, .rightToLeft)
    }
}

private struct DirectionProbe: View {
    @Environment(\.layoutDirection) private var direction
    let report: (LayoutDirection) -> Void
    var body: some View { Color.clear.onAppear { report(direction) } }
}
