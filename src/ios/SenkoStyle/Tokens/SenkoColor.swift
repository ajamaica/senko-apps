import SwiftUI
import UIKit

/// A colour theme picked in Settings › Appearance. A theme replaces colour roles only (`SenkoColor.themeHex`);
/// `senko` is the Style 1.0 palette unchanged.
enum SenkoAppTheme: Int, CaseIterable, Identifiable {
    case senko = 0, blossom = 1, terminal = 2

    static let defaultsKey = "appColorTheme"
    var id: Int { rawValue }

    /// A proper name, shown as written in every language.
    var name: String {
        switch self {
        case .senko: "Senko"
        case .blossom: "Blossom"
        case .terminal: "Terminal"
        }
    }

    /// The theme's key in `src/style/themes.json`; nil for the palette in `tokens.json`.
    var key: String? {
        switch self {
        case .senko: nil
        case .blossom: "blossom"
        case .terminal: "terminal"
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: SenkoAppTheme?
    nonisolated(unsafe) private static var observer: NSObjectProtocol?

    /// The theme colours resolve with. UIKit resolves dynamic colours on any thread, so this is locked, and cached
    /// because a frame resolves many colours. A change to the stored choice from anywhere drops the cache.
    static var current: SenkoAppTheme {
        get {
            lock.lock()
            defer { lock.unlock() }
            if let cached { return cached }
            if observer == nil {
                observer = NotificationCenter.default.addObserver(
                    forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil
                ) { _ in
                    lock.lock()
                    cached = nil
                    lock.unlock()
                }
            }
            let stored = SenkoAppTheme(rawValue: UserDefaults.standard.integer(forKey: defaultsKey)) ?? .senko
            cached = stored
            return stored
        }
        set {
            lock.lock()
            cached = newValue
            lock.unlock()
        }
    }
}

/// Senko Style 1.0 colour roles. Every value is in `src/shared/style/tokens.json`, and `StyleTokenTests` keeps
/// the two in step. A colour theme's replacements are in `src/style/themes.json`.
enum SenkoColor {
    static func dynamic(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        #if os(watchOS)
        // The Watch is always dark.
        Color(red: Double((dark >> 16) & 255) / 255, green: Double((dark >> 8) & 255) / 255,
              blue: Double(dark & 255) / 255, opacity: darkAlpha)
        #else
        Color(UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: isDark ? darkAlpha : lightAlpha)
        })
        #endif
    }

    /// A token's value in one appearance and theme, from `hex`, `themeHex` and `alpha` below.
    static func resolved(_ name: String, dark: Bool, theme: SenkoAppTheme = .senko) -> (rgb: UInt32, alpha: CGFloat) {
        guard let base = hex[name] else { preconditionFailure("SenkoColor has no token \(name)") }
        let rgb = themeHex[theme]?[name] ?? base
        let alphas = alpha[name] ?? (1, 1)
        return dark ? (rgb.dark, alphas.dark) : (rgb.light, alphas.light)
    }

    /// A colour token in the theme `theme` gives when the colour is drawn; nil follows the person's choice.
    private static func token(_ name: String, in theme: SenkoAppTheme? = nil) -> Color {
        guard hex[name] != nil else { preconditionFailure("SenkoColor has no token \(name)") }
        #if os(watchOS)
        // The Watch is always dark and has no themes.
        let value = resolved(name, dark: true)
        return Color(red: Double((value.rgb >> 16) & 255) / 255, green: Double((value.rgb >> 8) & 255) / 255,
                     blue: Double(value.rgb & 255) / 255, opacity: value.alpha)
        #else
        return Color(UIColor { traits in
            let value = resolved(name, dark: traits.userInterfaceStyle == .dark, theme: theme ?? SenkoAppTheme.current)
            return UIColor(red: CGFloat((value.rgb >> 16) & 255) / 255,
                           green: CGFloat((value.rgb >> 8) & 255) / 255,
                           blue: CGFloat(value.rgb & 255) / 255, alpha: value.alpha)
        })
        #endif
    }

    /// A token as one theme draws it, whatever theme is chosen: for the theme picker's previews.
    static func preview(_ name: String, in theme: SenkoAppTheme) -> Color { token(name, in: theme) }

    static let paper = token("paper")
    static let surface = token("surface")
    static let raised = token("raised")
    static let ink = token("ink")
    static let secondary = token("secondary")
    static let ember = token("ember")
    /// Foreground on an `ember` fill.
    static let onEmber = token("onEmber")
    static let line = token("line")
    static let error = token("error")
    static let onError = token("onError")
    static let success = token("success")
    static let warning = token("warning")

    static let sage = token("sage")
    static let lilac = token("lilac")
    static let peach = token("peach")
    static let sand = token("sand")
    static let promo = token("promo")

    static let scrim = token("scrim")
    static let overlay = token("overlay")
    static let onOverlay = token("onOverlay")
    /// A drawn slider thumb: white in both appearances, like the system slider's.
    static let thumb = token("thumb")
    static let shadow = token("shadow")

    /// RGB of every colour token, for the token test and the gallery.
    static let hex: [String: (light: UInt32, dark: UInt32)] = [
        "paper": (0xF7F3E9, 0x201E1A), "surface": (0xFFFCF6, 0x292620), "raised": (0xEFE8DC, 0x35312A),
        "ink": (0x332F27, 0xF2EADF), "secondary": (0x756A59, 0xC0B5A6), "ember": (0xAA421D, 0xFFAB7D),
        "onEmber": (0xFFF8F0, 0x412010), "line": (0xDED5C4, 0x534A3F), "error": (0xB3261E, 0xF2B8B5),
        "onError": (0xFFFFFF, 0x601410), "success": (0x4C6B2F, 0xB5D194), "warning": (0x8A5300, 0xE9C46F),
        "sage": (0xDCE3CA, 0x353D2C), "lilac": (0xE5E2EE, 0x383342), "peach": (0xE9D6C3, 0x48372C),
        "sand": (0xEEE4D8, 0x383229), "promo": (0xF2E4D6, 0x292620),
        "scrim": (0x000000, 0x000000), "overlay": (0x000000, 0x000000), "onOverlay": (0xFFFFFF, 0xFFFFFF), "thumb": (0xFFFFFF, 0xFFFFFF),
        "shadow": (0x000000, 0x000000),
    ]

    /// The roles each colour theme replaces. Every other token keeps its value in `hex`.
    static let themeHex: [SenkoAppTheme: [String: (light: UInt32, dark: UInt32)]] = [
        .blossom: [
            "paper": (0xFFF5F7, 0x24161D), "surface": (0xFFFFFF, 0x2E1D26), "raised": (0xFBE3EA, 0x3D2832),
            "ink": (0x3A1F2B, 0xFBE9EF), "secondary": (0x7D5567, 0xD3AEBD), "ember": (0xC2185B, 0xFF9EC0),
            "onEmber": (0xFFF7FA, 0x4A0F29), "line": (0xF3CFDA, 0x573A47),
            "sage": (0xE3EBDD, 0x2F3A30), "lilac": (0xEBDDF5, 0x372A42), "peach": (0xFFE0D2, 0x44302A),
            "sand": (0xF7E6EA, 0x3A2A31), "promo": (0xFCE9EE, 0x2E1D26),
        ],
        .terminal: [
            "paper": (0xF3F5F2, 0x0D1110), "surface": (0xFFFFFF, 0x141A18), "raised": (0xE4E9E4, 0x1D2623),
            "ink": (0x16201B, 0xDCE8E1), "secondary": (0x55645C, 0x8FA39A), "ember": (0x0B6B34, 0x4ADE80),
            "onEmber": (0xFFFFFF, 0x05230F), "line": (0xCDD6CF, 0x2A3632),
            "sage": (0xDCE8DC, 0x1C2A22), "lilac": (0xE1E4EC, 0x22262E), "peach": (0xE9E4D6, 0x2A281E),
            "sand": (0xE7EAE5, 0x1F2422), "promo": (0xE4E9E4, 0x141A18),
        ],
    ]

    /// Alpha of the overlay tokens (every other token is opaque).
    static let alpha: [String: (light: CGFloat, dark: CGFloat)] = [
        "scrim": (0.12, 0.12), "overlay": (0.72, 0.72), "shadow": (0.12, 0.25),
    ]
}
