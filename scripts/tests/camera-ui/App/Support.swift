import CoreText
import SwiftUI
enum SenkoDesign {
    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let paper = color(0xF7F3E9, 0x201E1A)
    static let surface = color(0xFFFCF6, 0x292620)
    static let ink = color(0x332F27, 0xF2EADF)
    static let secondary = color(0x756A59, 0xC0B5A6)
    static let ember = color(0xAA421D, 0xFFAB7D)
    static let line = color(0xDED5C4, 0x534A3F)
    static let raised = color(0xEFE8DC, 0x35312A)
    static let error = color(0xB3261E, 0xF2B8B5)
    static func font(_ size: CGFloat, relativeTo style: Font.TextStyle = .body, medium: Bool = false) -> Font {
        .custom(medium ? "Manrope-Medium" : "Manrope-Regular", size: size, relativeTo: style)
    }
}

enum SenkoControlMetrics {
    static let diameter: CGFloat = 40
    static let glyph: CGFloat = 18
    static let hitArea: CGFloat = 48
}

/// Matches SenkoOutlinedActionStyle in SenkoHome.swift.
struct SenkoOutlinedActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SenkoDesign.font(12, relativeTo: .caption, medium: true))
            .foregroundStyle(SenkoDesign.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 40)
            .background(configuration.isPressed ? SenkoDesign.raised : SenkoDesign.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(SenkoDesign.line, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.4)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
    }
}

/// Matches SenkoMarkIcon in OfficeDraftCard.swift; test_camera_ui.sh copies the production asset.
enum SenkoMarkIcon {
    static func image(size: CGFloat) -> some View {
        Image("SenkoMark").renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size)
    }
}

/// Registers the production Manrope files that test_camera_ui.sh copies, so text widths match the app.
func registerIdentityFonts() {
    for name in ["manrope_regular", "manrope_medium"] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

func AppLocalized(_ key: String.LocalizationValue) -> String { String(localized: key) }

struct InputAttachment { enum Kind { case image }; let fileName: String; let cacheURL: URL; let kind: Kind }
