import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The hand-written Style 1.0 constants against `src/shared/style/tokens.json`.
final class StyleTokenTests: XCTestCase {
    private var themeBefore = SenkoAppTheme.senko

    // The token values checked here are the Senko theme's, whatever theme this device has stored.
    override func setUp() {
        super.setUp()
        themeBefore = SenkoAppTheme.current
        SenkoAppTheme.current = .senko
    }

    override func tearDown() {
        SenkoAppTheme.current = themeBefore
        super.tearDown()
    }

    private func tokens() throws -> DeckValue { try SlidesSharedCases.json("shared/style/tokens.json") }

    private func hex(_ text: String) -> UInt32 { UInt32(text.dropFirst(), radix: 16) ?? 0 }

    /// One side of a colour token: `"#RRGGBB"` or `{"hex", "alpha"}`.
    private func side(_ value: DeckValue) -> (hex: UInt32, alpha: Double) {
        if case .string(let text) = value { return (hex(text), 1) }
        return (hex(value["hex"].text), value["alpha"].number)
    }

    func testColoursEqualTokenFile() throws {
        guard case .object(let colours) = try tokens()["color"] else { return XCTFail("no colour group") }
        XCTAssertEqual(Set(colours.keys), Set(SenkoColor.hex.keys))
        for (key, value) in colours {
            let light = side(value["light"]), dark = side(value["dark"])
            XCTAssertEqual(SenkoColor.hex[key]?.light, light.hex, "\(key) light")
            XCTAssertEqual(SenkoColor.hex[key]?.dark, dark.hex, "\(key) dark")
            let alpha = SenkoColor.alpha[key]
            XCTAssertEqual(Double(alpha?.light ?? 1), light.alpha, accuracy: 0.0001, "\(key) light alpha")
            XCTAssertEqual(Double(alpha?.dark ?? 1), dark.alpha, accuracy: 0.0001, "\(key) dark alpha")
        }
    }

    func testTypeEqualsTokenFile() throws {
        guard case .object(let roles) = try tokens()["type"] else { return XCTFail("no type group") }
        XCTAssertEqual(roles.count, 7)
        let styles: [String: Font.TextStyle] = [
            "largeTitle": .largeTitle, "title2": .title2, "headline": .headline, "body": .body,
            "footnote": .footnote, "caption": .caption, "caption2": .caption2,
        ]
        let all: [String: SenkoType] = [
            "display": .display, "title": .title, "headline": .headline, "body": .body,
            "footnote": .footnote, "caption": .caption, "micro": .micro,
        ]
        for (name, value) in roles {
            let role = try XCTUnwrap(all[name], name)
            XCTAssertEqual(role.size, CGFloat(value["size"].number), name)
            XCTAssertEqual(role.weight, value["weight"].text, name)
            XCTAssertEqual(role.textStyle, styles[value["ios"].text], name)
            XCTAssertEqual(role.hasEmphasis, !value["emphasis"].text.isEmpty, name)
            XCTAssertEqual(role.hasPlain, value["plain"].text == "regular", name)
        }
    }

    func testNumbersEqualTokenFile() throws {
        let file = try tokens()
        let space: [String: CGFloat] = ["0": SenkoSpace.s0, "2": SenkoSpace.s2, "4": SenkoSpace.s4, "6": SenkoSpace.s6,
            "8": SenkoSpace.s8, "10": SenkoSpace.s10, "12": SenkoSpace.s12, "14": SenkoSpace.s14, "16": SenkoSpace.s16,
            "18": SenkoSpace.s18, "20": SenkoSpace.s20, "24": SenkoSpace.s24, "32": SenkoSpace.s32]
        let radius: [String: CGFloat] = ["none": SenkoRadius.none, "xs": SenkoRadius.xs, "sm": SenkoRadius.sm,
            "md": SenkoRadius.md, "lg": SenkoRadius.lg, "xl": SenkoRadius.xl, "sheet": SenkoRadius.sheet]
        let border: [String: CGFloat] = ["hairline": SenkoBorder.hairline, "regular": SenkoBorder.regular, "strong": SenkoBorder.strong]
        let icon: [String: CGFloat] = ["small": SenkoIconSize.small, "inline": SenkoIconSize.inline,
            "control": SenkoIconSize.control, "large": SenkoIconSize.large, "display": SenkoIconSize.display,
            "hero": SenkoIconSize.hero, "rail": SenkoIconSize.rail]
        let control: [String: CGFloat] = [
            "action.height": SenkoControl.Action.height, "action.compactHeight": SenkoControl.Action.compactHeight,
            "action.paddingHorizontal": SenkoControl.Action.paddingHorizontal, "action.border": SenkoControl.Action.border,
            "circle.diameter": SenkoControl.Circle.diameter, "circle.glyph": SenkoControl.Circle.glyph,
            "hitArea": SenkoControl.hitArea,
            "field.height": SenkoControl.Field.height, "field.radius": SenkoControl.Field.radius,
            "field.paddingHorizontal": SenkoControl.Field.paddingHorizontal, "field.borderWidth": SenkoControl.Field.borderWidth,
            "field.borderWidthFocused": SenkoControl.Field.borderWidthFocused, "field.labelGap": SenkoControl.Field.labelGap,
            "modeControl.height": SenkoControl.ModeControl.height, "modeControl.radius": SenkoControl.ModeControl.radius,
            "modeControl.pillRadius": SenkoControl.ModeControl.pillRadius,
            "slider.touchHeight": SenkoControl.Slider.touchHeight, "slider.drawnTrack": SenkoControl.Slider.drawnTrack,
            "spinner.regular": SenkoControl.Spinner.regular, "spinner.small": SenkoControl.Spinner.small,
            "spinner.stroke": SenkoControl.Spinner.stroke, "progressBar.height": SenkoControl.progressBarHeight,
            "settingsRow.height": SenkoControl.settingsRowHeight,
        ]
        let elevation: [String: CGFloat] = ["raised": SenkoElevation.raised, "dialog": SenkoElevation.dialog,
            "popup": SenkoElevation.popup, "menu": SenkoElevation.menu]

        func check(_ group: String, _ constants: [String: CGFloat], skip: Set<String> = []) {
            var flat: [String: Double] = [:]
            func walk(_ prefix: String, _ value: DeckValue) {
                switch value {
                case .number(let n): flat[prefix] = n
                case .object(let fields):
                    if let ios = fields["ios"] { if case .number(let n) = ios { flat[prefix] = n }; return }
                    if fields["android"] != nil && fields.count == 1 { return }   // Android-only token
                    for (k, v) in fields { walk(prefix.isEmpty ? k : "\(prefix).\(k)", v) }
                default: break   // capsule, circle
                }
            }
            if case .object(let fields) = file[group] { for (k, v) in fields where !skip.contains(k) { walk(k, v) } }
            XCTAssertEqual(Set(flat.keys), Set(constants.keys), group)
            for (key, expected) in flat { XCTAssertEqual(constants[key].map(Double.init), expected, "\(group).\(key)") }
        }
        check("space", space)
        check("radius", radius)
        check("border", border)
        check("icon", icon)
        check("control", control)
        check("elevation", elevation, skip: ["menuShadowAlpha"])
        XCTAssertEqual(Double(SenkoElevation.menuShadowAlpha), file["elevation"]["menuShadowAlpha"].number, accuracy: 0.0001)
    }

    func testMotionMembersEqualTokenFile() throws {
        let motion = try tokens()["motion"]
        XCTAssertEqual(SenkoMotion.toastShort * 1000, motion["toast"]["short"].number, accuracy: 0.001)
        XCTAssertEqual(SenkoMotion.toastLong * 1000, motion["toast"]["long"].number, accuracy: 0.001)
        XCTAssertEqual(SenkoMotion.quick * 1000, motion["quick"].number, accuracy: 0.001)
        XCTAssertEqual(SenkoMotion.standard * 1000, motion["standard"].number, accuracy: 0.001)
        XCTAssertEqual(SenkoMotion.emphasized * 1000, motion["emphasized"].number, accuracy: 0.001)
        XCTAssertEqual(SenkoMotion.entrance * 1000, motion["entrance"].number, accuracy: 0.001)
        let ease = motion["ease"].array.map(\.number)
        XCTAssertEqual(ease.count, 4)
        let curve = SenkoMotion.easeCurve
        XCTAssertEqual([curve.x1, curve.y1, curve.x2, curve.y2], ease)
        XCTAssertEqual(SenkoMotion.settleResponse, motion["settle"]["response"].number, accuracy: 0.0001)
        XCTAssertEqual(SenkoMotion.settleDamping, motion["settle"]["damping"].number, accuracy: 0.0001)
        guard case .object(let keys) = motion else { return XCTFail("no motion group") }
        XCTAssertEqual(Set(keys.keys), ["quick", "standard", "emphasized", "entrance", "ease", "settle", "toast",
                                        "press", "swap", "rise", "stagger", "drag", "loop"],
                       "a new motion token needs a constant and a line above or in testMotionMicroTokens")
    }

    func testMotionMicroTokens() throws {
        let motion = try tokens()["motion"]
        #if targetEnvironment(macCatalyst)
        XCTAssertEqual(SenkoMotion.pressScale, 0.985, accuracy: 0.0001, "the Mac's smaller press")
        #else
        XCTAssertEqual(Double(SenkoMotion.pressScale), motion["press"]["scale"].number, accuracy: 0.0001)
        #endif
        XCTAssertEqual(Double(SenkoMotion.swapScale), motion["swap"]["scale"].number, accuracy: 0.0001)
        XCTAssertEqual(Double(SenkoMotion.rise), motion["rise"].number, accuracy: 0.0001)
        XCTAssertEqual(SenkoMotion.staggerStep * 1000, motion["stagger"]["step"].number, accuracy: 0.001)
        XCTAssertEqual(Double(SenkoMotion.staggerMax), motion["stagger"]["max"].number)
        XCTAssertEqual(Double(SenkoMotion.dragResistance), motion["drag"]["resistance"].number, accuracy: 0.0001)
        XCTAssertEqual(SenkoMotion.loopCycle * 1000, motion["loop"]["cycle"].number, accuracy: 0.001)
        XCTAssertEqual(SenkoMotion.loopPulse * 1000, motion["loop"]["pulse"].number, accuracy: 0.001)
        XCTAssertEqual(SenkoMotion.loopPass * 1000, motion["loop"]["pass"].number, accuracy: 0.001)

        let exits: [SenkoMotion.Token: SenkoMotion.Token] = [
            .entrance: .emphasized, .emphasized: .standard, .standard: .quick, .quick: .quick,
        ]
        XCTAssertEqual(Set(exits.keys), Set(SenkoMotion.Token.allCases))
        for (token, exit) in exits { XCTAssertEqual(token.exit, exit, "\(token)") }
    }

    func testOpacityEqualsTokenFile() throws {
        guard case .object(let group) = try tokens()["opacity"] else { return XCTFail("no opacity group") }
        let constants: [String: Double] = ["disabled": SenkoOpacity.disabled, "pressed": SenkoOpacity.pressed,
                                           "toneFill": SenkoOpacity.toneFill, "bannerTint": SenkoOpacity.bannerTint]
        XCTAssertEqual(Set(group.keys), Set(constants.keys))
        for (key, value) in group { XCTAssertEqual(constants[key] ?? -1, value.number, accuracy: 0.0001, key) }
    }

    func testControlCircleMetrics() {
        XCTAssertEqual(SenkoControl.Circle.diameter, 40)
        XCTAssertEqual(SenkoControl.Circle.glyph, 18)
        XCTAssertEqual(SenkoControl.hitArea, 48)
    }

    /// Resolved RGB of the colour roles must not drift from today's values in either appearance.
    func testResolvedColoursUnchanged() {
        func rgb(_ color: Color, _ style: UIUserInterfaceStyle) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b, a]
        }
        func expected(_ hex: UInt32) -> [CGFloat] {
            [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, 1]
        }
        let today: [(Color, UInt32, UInt32)] = [
            (SenkoColor.paper, 0xF7F3E9, 0x201E1A), (SenkoColor.surface, 0xFFFCF6, 0x292620),
            (SenkoColor.raised, 0xEFE8DC, 0x35312A), (SenkoColor.ink, 0x332F27, 0xF2EADF),
            (SenkoColor.secondary, 0x756A59, 0xC0B5A6), (SenkoColor.ember, 0xAA421D, 0xFFAB7D),
            (SenkoColor.line, 0xDED5C4, 0x534A3F), (SenkoColor.sage, 0xDCE3CA, 0x353D2C),
            (SenkoColor.lilac, 0xE5E2EE, 0x383342), (SenkoColor.peach, 0xE9D6C3, 0x48372C),
            (SenkoColor.sand, 0xEEE4D8, 0x383229), (SenkoColor.error, 0xB3261E, 0xF2B8B5),
            (SenkoColor.onError, 0xFFFFFF, 0x601410),
        ]
        for (color, light, dark) in today {
            XCTAssertEqual(rgb(color, .light), expected(light))
            XCTAssertEqual(rgb(color, .dark), expected(dark))
        }
    }

    /// Every colour static resolves, in both appearances and alpha included, to its entry in the token maps.
    func testEveryColourStaticMatchesItsToken() {
        let statics: [String: Color] = [
            "paper": SenkoColor.paper, "surface": SenkoColor.surface, "raised": SenkoColor.raised, "ink": SenkoColor.ink,
            "secondary": SenkoColor.secondary, "ember": SenkoColor.ember, "onEmber": SenkoColor.onEmber,
            "line": SenkoColor.line, "error": SenkoColor.error, "onError": SenkoColor.onError,
            "success": SenkoColor.success, "warning": SenkoColor.warning, "sage": SenkoColor.sage,
            "lilac": SenkoColor.lilac, "peach": SenkoColor.peach, "sand": SenkoColor.sand, "promo": SenkoColor.promo,
            "scrim": SenkoColor.scrim, "overlay": SenkoColor.overlay, "onOverlay": SenkoColor.onOverlay,
            "thumb": SenkoColor.thumb, "shadow": SenkoColor.shadow,
        ]
        XCTAssertEqual(Set(statics.keys), Set(SenkoColor.hex.keys))
        for (name, color) in statics {
            for style in [UIUserInterfaceStyle.light, .dark] {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
                let hex = style == .dark ? SenkoColor.hex[name]!.dark : SenkoColor.hex[name]!.light
                let alpha = SenkoColor.alpha[name].map { style == .dark ? $0.dark : $0.light } ?? 1
                let got = (UInt32((r * 255).rounded()) << 16) | (UInt32((g * 255).rounded()) << 8) | UInt32((b * 255).rounded())
                XCTAssertEqual(got, hex, "\(name) \(style == .dark ? "dark" : "light")")
                XCTAssertEqual(a, alpha, accuracy: 0.001, "\(name) alpha")
            }
        }
    }

    func testThemeColoursEqualThemeFile() throws {
        guard case .object(let themes) = try SlidesSharedCases.json("style/themes.json")["themes"] else {
            return XCTFail("no themes group")
        }
        let named = SenkoAppTheme.allCases.filter { $0.key != nil }
        XCTAssertEqual(Set(themes.keys), Set(named.compactMap(\.key)))
        for theme in named {
            let entry = try XCTUnwrap(themes[theme.key ?? ""])
            XCTAssertEqual(Int(entry["id"].number), theme.rawValue)
            XCTAssertEqual(entry["name"].text, theme.name)
            guard case .object(let colours) = entry["color"] else { return XCTFail("no colours for \(theme.name)") }
            let ours = try XCTUnwrap(SenkoColor.themeHex[theme])
            XCTAssertEqual(Set(colours.keys), Set(ours.keys), theme.name)
            // A theme replaces existing tokens; it adds none.
            XCTAssertTrue(Set(ours.keys).isSubset(of: Set(SenkoColor.hex.keys)))
            for (key, value) in colours {
                XCTAssertEqual(ours[key]?.light, hex(value["light"].text), "\(theme.name) \(key) light")
                XCTAssertEqual(ours[key]?.dark, hex(value["dark"].text), "\(theme.name) \(key) dark")
            }
        }
    }

    func testResolvedFollowsTheThemeAndKeepsUnthemedTokens() {
        XCTAssertNil(SenkoColor.themeHex[.senko])
        XCTAssertEqual(SenkoColor.resolved("paper", dark: false, theme: .senko).rgb, 0xF7F3E9)
        XCTAssertEqual(SenkoColor.resolved("paper", dark: false, theme: .blossom).rgb, 0xFFF5F7)
        XCTAssertEqual(SenkoColor.resolved("ember", dark: true, theme: .terminal).rgb, 0x4ADE80)
        XCTAssertEqual(SenkoColor.resolved("error", dark: false, theme: .terminal).rgb, 0xB3261E)
        XCTAssertEqual(SenkoColor.resolved("shadow", dark: true, theme: .blossom).alpha, 0.25)
    }

    func testTokensDrawInTheChosenThemeAndPreviewsInTheirOwn() {
        func rgb(_ color: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
        }
        let before = SenkoAppTheme.current
        defer { SenkoAppTheme.current = before }
        SenkoAppTheme.current = .terminal
        XCTAssertEqual(rgb(SenkoColor.paper, .dark), 0x0D1110)
        XCTAssertEqual(rgb(SenkoColor.ember, .light), 0x0B6B34)
        XCTAssertEqual(rgb(SenkoColor.preview("paper", in: .blossom), .light), 0xFFF5F7)
        SenkoAppTheme.current = .senko
        XCTAssertEqual(rgb(SenkoColor.paper, .dark), 0x201E1A)
        XCTAssertEqual(rgb(SenkoColor.preview("ember", in: .terminal), .dark), 0x4ADE80)
    }

    func testResolvedGivesEachAppearanceItsTokenValue() {
        XCTAssertEqual(SenkoColor.resolved("onEmber", dark: true).rgb, 0x412010)
        XCTAssertEqual(SenkoColor.resolved("onEmber", dark: false).rgb, 0xFFF8F0)
        XCTAssertEqual(SenkoColor.resolved("paper", dark: true).alpha, 1)
        XCTAssertEqual(SenkoColor.resolved("shadow", dark: true).alpha, 0.25)
        XCTAssertEqual(SenkoColor.resolved("shadow", dark: false).alpha, 0.12)
    }
}
