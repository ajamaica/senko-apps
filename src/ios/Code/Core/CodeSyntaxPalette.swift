import UIKit

/// The editor's colours: each engine scope's from `src/shared/code/ui/syntax-palette.json` (bundled as is, light and
/// dark, keys = the engine's scope names), plus the editor surface the palette was measured against
/// (docs/design/code-proposal: `--editor`, `--curline`, `--gutter`, `--select`). A scope with no entry of its own takes
/// its nearest parent's (`keyword.control.loop` → `keyword.control` → `keyword`), else the ink. Android twin:
/// code/core/CodeSyntaxPalette.kt.
final class CodeSyntaxPalette: @unchecked Sendable {
    static let shared = CodeSyntaxPalette(json: CodeSyntaxPalette.bundledJSON())

    let text = CodeSyntaxPalette.dynamic(0x332F27, 0xF2EADF)
    let background = CodeSyntaxPalette.dynamic(0xFFFCF6, 0x201E1A)
    let currentLine = CodeSyntaxPalette.dynamic(0xF5EEE2, 0x2A2721)
    let gutter = CodeSyntaxPalette.dynamic(0x7A6F5E, 0x9A8F7D)
    let caret = CodeSyntaxPalette.dynamic(0xAA421D, 0xFFAB7D)
    let secondarySelection = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.67, blue: 0.49, alpha: 0.20)
            : UIColor(red: 0.67, green: 0.26, blue: 0.11, alpha: 0.16)
    }

    private let colors: [String: UIColor]
    private let lock = NSLock()
    private var resolved: [String: UIColor] = [:]

    init(json: Data?) {
        var colors: [String: UIColor] = [:]
        if let json, let themes = try? JSONDecoder().decode([String: [String: String]].self, from: json) {
            let light = themes["light"] ?? [:]
            let dark = themes["dark"] ?? [:]
            for scope in Set(light.keys).union(dark.keys) {
                guard let lightHex = (light[scope] ?? dark[scope]).flatMap(Self.hex),
                      let darkHex = (dark[scope] ?? light[scope]).flatMap(Self.hex) else { continue }
                colors[scope] = Self.dynamic(lightHex, darkHex)
            }
        }
        self.colors = colors
    }

    /// The colour of `scope` (an engine scope name), or the ink.
    func color(for scope: String) -> UIColor {
        lock.withLock {
            if let hit = resolved[scope] { return hit }
            var name = Substring(scope)
            var found: UIColor?
            while found == nil {
                if let color = colors[String(name)] { found = color; break }
                guard let dot = name.lastIndex(of: ".") else { break }
                name = name[..<dot]
            }
            let color = found ?? text
            resolved[scope] = color
            return color
        }
    }

    private static func bundledJSON() -> Data? {
        Bundle.main.url(forResource: "syntax-palette", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    private static func hex(_ text: String) -> UInt32? {
        let digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard digits.count == 6 else { return nil }
        return UInt32(digits, radix: 16)
    }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> UIColor {
        func rgb(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let lightColor = rgb(light), darkColor = rgb(dark)
        return UIColor { $0.userInterfaceStyle == .dark ? darkColor : lightColor }
    }
}
