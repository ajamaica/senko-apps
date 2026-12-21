//
//  SharedLanguage.swift
//
//  The in-app language picker (`Bundle.setLanguage`) only affects the app
//  process: it swizzles `Bundle.main` there. The Live Activity widget extension
//  is a separate process whose `Bundle.main` is the appex, so it kept rendering
//  in the system language. The app therefore mirrors the chosen language code
//  into the App Group suite, and the widget resolves its own literals from the
//  matching `.lproj` in its bundle (the shared Localizable.xcstrings is compiled
//  into both targets).
//
//  Compiled into the app, the widget extension and (via @testable) the tests.
//  Only depends on Foundation.
//

import Foundation

enum SharedLanguage {
    static let appGroupID = "group.com.usesenko.app"
    static let defaultsKey = "appLanguage"

    static var sharedDefaults: UserDefaults? {
        #if targetEnvironment(macCatalyst)
        .standard
        #else
        UserDefaults(suiteName: appGroupID)
        #endif
    }

    /// Persist the chosen in-app language code. `nil` / empty clears the
    /// override so the widget falls back to the system language.
    static func store(_ code: String?, defaults: UserDefaults? = SharedLanguage.sharedDefaults) {
        guard let defaults else { return }
        if let code, !code.isEmpty {
            defaults.set(code, forKey: defaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
        }
    }

    /// The stored in-app language code, or `nil` when none is set.
    static func storedCode(defaults: UserDefaults? = SharedLanguage.sharedDefaults) -> String? {
        guard let code = defaults?.string(forKey: defaultsKey), !code.isEmpty else { return nil }
        return code
    }

    /// Pure resolver: the `.lproj` bundle for `code` inside `base`, or `base`
    /// itself (system language) when there is no override or no such lproj.
    static func bundle(for code: String?, in base: Bundle) -> Bundle {
        guard let code, !code.isEmpty,
              let path = base.path(forResource: code, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return base }
        return bundle
    }

    /// Bundle the widget should read strings from right now.
    static var currentBundle: Bundle { bundle(for: storedCode(), in: .main) }

    /// Localized lookup in an explicit bundle (supports plural variations).
    /// The locale is taken from the bundle's `.lproj` so plural rules follow
    /// the chosen language rather than the system locale.
    static func localized(_ key: String.LocalizationValue, bundle: Bundle) -> String {
        String(localized: key, bundle: bundle, locale: locale(for: bundle))
    }

    /// Locale named by an `xx.lproj` bundle; `.current` for any other bundle.
    static func locale(for bundle: Bundle) -> Locale {
        let url = bundle.bundleURL
        guard url.pathExtension == "lproj" else { return .current }
        return Locale(identifier: url.deletingPathExtension().lastPathComponent)
    }

    /// Localized lookup following the stored in-app language.
    static func localized(_ key: String.LocalizationValue) -> String {
        localized(key, bundle: currentBundle)
    }
}
