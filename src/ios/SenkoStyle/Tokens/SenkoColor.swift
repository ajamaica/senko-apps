import SwiftUI
import UIKit

/// Senko Style 1.0 colour roles. Every value is in `src/shared/style/tokens.json`, and `StyleTokenTests` keeps
/// the two in step.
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

    /// A token's value in one appearance, from `hex` and `alpha` below.
    static func resolved(_ name: String, dark: Bool) -> (rgb: UInt32, alpha: CGFloat) {
        guard let rgb = hex[name] else { preconditionFailure("SenkoColor has no token \(name)") }
        let alphas = alpha[name] ?? (1, 1)
        return dark ? (rgb.dark, alphas.dark) : (rgb.light, alphas.light)
    }

    /// A colour token, built from `hex` and `alpha` below so each value is written once.
    private static func token(_ name: String) -> Color {
        guard let rgb = hex[name] else { preconditionFailure("SenkoColor has no token \(name)") }
        let alphas = alpha[name] ?? (1, 1)
        return dynamic(rgb.light, rgb.dark, lightAlpha: alphas.light, darkAlpha: alphas.dark)
    }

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

    /// Alpha of the overlay tokens (every other token is opaque).
    static let alpha: [String: (light: CGFloat, dark: CGFloat)] = [
        "scrim": (0.12, 0.12), "overlay": (0.72, 0.72), "shadow": (0.12, 0.25),
    ]
}
