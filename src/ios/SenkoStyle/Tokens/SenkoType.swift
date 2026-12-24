import SwiftUI
import UIKit
import CoreText

/// Senko Style 1.0 type roles, all Manrope. Each scales with Dynamic Type and the in-app text size through
/// its `textStyle`.
enum SenkoType: CaseIterable {
    case display, title, headline, body, footnote, caption, micro

    var size: CGFloat {
        switch self {
        case .display: 28
        case .title: 22
        case .headline: 17
        case .body: 15
        case .footnote: 13
        case .caption: 12
        case .micro: 11
        }
    }

    var textStyle: Font.TextStyle {
        switch self {
        case .display: .largeTitle
        case .title: .title2
        case .headline: .headline
        case .body: .body
        case .footnote: .footnote
        case .caption: .caption
        case .micro: .caption2
        }
    }

    /// Weight name as written in the token file.
    var weight: String {
        switch self {
        case .display, .title, .headline, .micro: "medium"
        case .body, .footnote, .caption: "regular"
        }
    }

    /// Whether the role has a separate medium form for emphasis and labels.
    var hasEmphasis: Bool {
        switch self {
        case .body, .footnote, .caption: true
        case .display, .title, .headline, .micro: false
        }
    }

    /// The fit floor: the smallest size `SenkoFitText` shrinks a role to (9; Android `SenkoType.fitFloor`). Only for
    /// `SenkoFitText`; not a text role.
    static let fitFloor: CGFloat = 9

    /// Whether the role has a plain (regular) form: `headline`'s 17 regular, for running text that was system body
    /// size. Headings keep the medium form.
    var hasPlain: Bool { self == .headline }

    func font(emphasis: Bool = false, plain: Bool = false) -> Font {
        Self.manrope(size, relativeTo: textStyle, medium: !(plain && hasPlain) && (weight == "medium" || emphasis))
    }

    #if !os(watchOS)
    /// The size the app draws its text at (the system size moved by the in-app text size), set by the app at launch;
    /// nil (App Clip, extensions): the system size.
    @MainActor static var appSizeCategory: (() -> UIContentSizeCategory)?

    /// The role as a UIKit font (`monospacedDigits` for figures that must not shift), for measuring a label the SwiftUI
    /// role draws, or a UIKit label in chrome. It scales to `sizeCategory`; nil is the size the app draws at (the system
    /// size moved by the in-app text size, as the SwiftUI form follows it). `plain` is `headline`'s regular form, as in
    /// `font(plain:)`. `monospaced` is the role's size and weight in the system's fixed-width face, for code, paths,
    /// branch names and ids in chrome (`senkoMono`).
    func uiFont(emphasis: Bool = false, plain: Bool = false, monospacedDigits: Bool = false, monospaced: Bool = false,
                sizeCategory: UIContentSizeCategory? = nil) -> UIFont {
        let medium = !(plain && hasPlain) && (weight == "medium" || emphasis)
        let style: UIFont.TextStyle = switch self {
        case .display: .largeTitle
        case .title: .title2
        case .headline: .headline
        case .body: .body
        case .footnote: .footnote
        case .caption: .caption1
        case .micro: .caption2
        }
        var base: UIFont = monospaced ? UIFont.monospacedSystemFont(ofSize: size, weight: medium ? .medium : .regular)
            : UIFont(name: medium ? "Manrope-Medium" : "Manrope-Regular", size: size)
            ?? .systemFont(ofSize: size, weight: medium ? .medium : .regular)
        if monospacedDigits {
            let figures: [UIFontDescriptor.FeatureKey: Int] = [.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]
            base = UIFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: [figures]]), size: size)
        }
        let app = Thread.isMainThread ? MainActor.assumeIsolated { Self.appSizeCategory?() } : nil
        let category = sizeCategory ?? app ?? UITraitCollection.current.preferredContentSizeCategory
        return UIFontMetrics(forTextStyle: style).scaledFont(
            for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }
    #endif

    /// Manrope at a size that scales with `style` (Dynamic Type and the in-app text size). The roles above are built
    /// on it; a size no role has (a measured or scaled size) calls it directly.
    static func manrope(_ size: CGFloat, relativeTo style: Font.TextStyle = .body, medium: Bool = false) -> Font {
        .custom(medium ? "Manrope-Medium" : "Manrope-Regular", size: size, relativeTo: style)
    }

    /// Registers Manrope from the bundle's `IdentityFonts` folder, for a target that does not list the fonts in its
    /// Info.plist (the Watch app). A missing file is skipped: the text then draws in the system face.
    static func registerFonts() {
        for name in ["manrope_regular", "manrope_medium"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "IdentityFonts") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

extension View {
    /// `plain: true` is `headline`'s regular form (17 regular), for running text that was system body size; other
    /// roles ignore it.
    func senkoType(_ role: SenkoType, emphasis: Bool = false, plain: Bool = false) -> some View {
        font(role.font(emphasis: emphasis, plain: plain))
    }

    /// The role's size and weight in the system's fixed-width face (code, paths, branch names and ids in chrome;
    /// Android: the role's style with `FontFamily.Monospace`). It scales with the text size in the environment.
    /// `plain` is `headline`'s regular form, as in `senkoType`. `when: false` is the role's own Manrope (a field that is
    /// fixed-width only for technical values).
    func senkoMono(_ role: SenkoType, emphasis: Bool = false, plain: Bool = false, when mono: Bool = true) -> some View {
        modifier(SenkoMonoType(role: role, emphasis: emphasis, plain: plain, mono: mono))
    }
}

private struct SenkoMonoType: ViewModifier {
    let role: SenkoType
    let emphasis: Bool
    let plain: Bool
    let mono: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        if mono {
            #if os(watchOS)
            let medium = !(plain && role.hasPlain) && (role.weight == "medium" || emphasis)
            content.font(.system(role.textStyle, design: .monospaced).weight(medium ? .medium : .regular))
            #else
            content.font(Font(role.uiFont(emphasis: emphasis, plain: plain, monospaced: true,
                                          sizeCategory: UIContentSizeCategory(typeSize))))
            #endif
        } else {
            content.font(role.font(emphasis: emphasis, plain: plain))
        }
    }
}
