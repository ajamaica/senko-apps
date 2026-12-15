import UIKit

/// The 256-color xterm palette plus Senko's default terminal colors.
enum TerminalPalette {
    /// Warm off-white (Senko ink, dark appearance).
    static let defaultForeground = paletteColor(0xF2EADF)
    /// Warm charcoal (Senko paper, dark appearance). Also the canvas,
    /// screen, navigation bar and accessory bar background.
    static let defaultBackground = paletteColor(0x201E1A)
    /// Ember accent (dark appearance): selection tint and links.
    static let selectionTint = paletteColor(0xFFAB7D)

    /// Palette entries 0–255.
    static let colors: [UIColor] = {
        let base: [UInt32] = [
            0x000000, 0xCD0000, 0x00CD00, 0xCDCD00, 0x0000EE, 0xCD00CD, 0x00CDCD, 0xE5E5E5,
            0x7F7F7F, 0xFF0000, 0x00FF00, 0xFFFF00, 0x5C5CFF, 0xFF00FF, 0x00FFFF, 0xFFFFFF,
        ]
        var out = base.map { paletteColor($0) }
        let levels: [UInt32] = [0, 95, 135, 175, 215, 255]
        for r in levels {
            for g in levels {
                for b in levels {
                    out.append(paletteColor(r << 16 | g << 8 | b))
                }
            }
        }
        for i in 0..<24 {
            let v = UInt32(8 + 10 * i)
            out.append(paletteColor(v << 16 | v << 8 | v))
        }
        return out
    }()

    /// Resolves a cell color. Bold brightens palette 0–7 foregrounds to 8–15.
    static func resolve(_ color: TerminalColor, isForeground: Bool, bold: Bool = false) -> UIColor {
        switch color {
        case .default:
            return isForeground ? defaultForeground : defaultBackground
        case .indexed(let index):
            let brightened = isForeground && bold && index < 8 ? Int(index) + 8 : Int(index)
            return colors[brightened]
        case .rgb(let red, let green, let blue):
            return UIColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        }
    }
}

private func paletteColor(_ rgb: UInt32) -> UIColor {
    UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1)
}
