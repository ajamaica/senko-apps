import Foundation
import os
import SwiftUI
import UIKit

/// Resolves the window's layout direction from Senko's in-app language.
///
/// Two cases. Senko's own language (`appLanguage`) is set to a localization the app ships: Senko forces that
/// language's direction everywhere (SwiftUI root environment, UIKit appearance proxies, scene traits), since iOS laid
/// the app out for the system language. Otherwise Senko follows the system and forces nothing, so iOS's own resolution
/// stands: it lays the app out in the direction of the localization it picked from the ones the app ships (English on a
/// Hebrew device until Senko ships Hebrew, so English text is never mirrored), and Xcode's Right-to-Left
/// Pseudolanguage (`-AppleTextDirection YES -NSForceRightToLeftWritingDirection YES`) still mirrors the app.
enum AppDirection {
    /// The direction Senko's own language forces, or nil to follow the system. `appLanguage` is the `appLanguage`
    /// setting ("" follows the system); `shipsLocalization` says whether the app has an lproj for a code, as
    /// `Bundle.setLanguage` requires before it switches the text.
    static func layoutDirection(appLanguage: String, shipsLocalization: (String) -> Bool) -> LayoutDirection? {
        guard !appLanguage.isEmpty, shipsLocalization(appLanguage) else { return nil }
        return direction(of: appLanguage)
    }

    /// The direction iOS lays the app out in when Senko follows the system: that of the localization iOS resolved
    /// for the app (`Bundle.main.preferredLocalizations.first`), not of the device's first preferred language, which
    /// the app may not ship; right-to-left under the pseudolanguage (`forcedRightToLeft`).
    static func systemDirection(resolvedLocalization: String?, forcedRightToLeft: Bool) -> LayoutDirection {
        if forcedRightToLeft { return .rightToLeft }
        return direction(of: resolvedLocalization ?? "en")
    }

    /// Whether the app bundle has an lproj for `code` (what `Bundle.setLanguage` switches to).
    static func shipsLocalization(_ code: String) -> Bool {
        Bundle.main.path(forResource: code, ofType: "lproj") != nil
    }

    /// The running app's system direction (see `systemDirection(resolvedLocalization:forcedRightToLeft:)`).
    static var system: LayoutDirection {
        systemDirection(
            resolvedLocalization: Bundle.main.preferredLocalizations.first,
            forcedRightToLeft: UserDefaults.standard.bool(forKey: "NSForceRightToLeftWritingDirection")
        )
    }

    private static func direction(of code: String) -> LayoutDirection {
        Locale.Language(identifier: code).characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }

    private struct State {
        var current: LayoutDirection = .leftToRight
        var forced: LayoutDirection?
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    /// The effective direction last applied (the forced one, else the system's): what UIKit-rendered text falls back
    /// to where it has no direction of its own (`alignParagraphsToContent(otherwise:)` in the chat renderer, which has
    /// no SwiftUI environment). Safe to read from any thread.
    static var current: LayoutDirection { state.withLock { $0.current } }

    /// The direction Senko forces, or nil while it follows the system.
    static var forced: LayoutDirection? { state.withLock { $0.forced } }

    /// Applies Senko's override (`layoutDirection(appLanguage:shipsLocalization:)`): forces UIKit-hosted chrome to
    /// match the SwiftUI direction, or with nil hands direction back to iOS. Following the system from launch touches
    /// no proxy and no scene; after an override it resets them (`.unspecified`, no trait override).
    @MainActor static func apply(_ override: LayoutDirection?) {
        let wasForced = state.withLock { state -> Bool in
            let was = state.forced != nil
            state.forced = override
            state.current = override ?? system
            return was
        }
        if let override {
            setProxies(override == .rightToLeft ? .forceRightToLeft : .forceLeftToRight)
        } else if wasForced {
            setProxies(.unspecified)
        }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            applyTraits(to: scene)
        }
    }

    @MainActor private static func setProxies(_ attribute: UISemanticContentAttribute) {
        UIView.appearance().semanticContentAttribute = attribute
        UINavigationBar.appearance().semanticContentAttribute = attribute
        UIToolbar.appearance().semanticContentAttribute = attribute
    }

    /// Sheets, popovers and menus are hosted by their own controllers, which take their SwiftUI layout direction from
    /// the trait collection (the system language), not from the root's environment: with Senko's own language set to
    /// a right-to-left one on an English device, Settings opened left-to-right (RTL tour, 2026-11-09). A scene-wide
    /// trait override reaches every controller in the scene. Called by `apply`, and by each window as it appears,
    /// since at launch `apply` runs before any scene connects. Following the system, the scene keeps no override.
    @MainActor static func applyTraits(to scene: UIWindowScene) {
        // Reading an override that was never set raises, so check for one first.
        let overrides = scene.traitOverrides
        let has = overrides.contains(UITraitLayoutDirection.self)
        guard let forced else {
            if has { scene.traitOverrides.remove(UITraitLayoutDirection.self) }
            return
        }
        let trait: UITraitEnvironmentLayoutDirection = forced == .rightToLeft ? .rightToLeft : .leftToRight
        if !has || overrides.layoutDirection != trait {
            scene.traitOverrides.layoutDirection = trait
        }
    }
}

extension View {
    /// The window root's direction: Senko's override when set, else the direction the system gave the view (left
    /// as iOS resolved it).
    func appDirection(_ override: LayoutDirection?) -> some View {
        modifier(AppDirectionOverride(override: override))
    }
}

private struct AppDirectionOverride: ViewModifier {
    @Environment(\.layoutDirection) private var inherited
    let override: LayoutDirection?

    func body(content: Content) -> some View {
        content.environment(\.layoutDirection, override ?? inherited)
    }
}
