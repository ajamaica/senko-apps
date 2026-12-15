import SwiftUI
import UIKit

// Colours come from the shared design tokens so palette changes reach chat text.
let senkoInlineCodeBackgroundColor = UIColor(SenkoColor.raised)

/// Fonts, colours and corner sizes of rendered chat text, all derived from one base font size.
struct SelectableMarkdownTheme {
    let baseFontSize: CGFloat
    let codeBlockCornerRadius: CGFloat = 8
    let inlineCodeCornerRadius: CGFloat = 5

    init(baseFontSize: CGFloat? = nil) {
        self.baseFontSize = baseFontSize ?? 16.5
    }

    // style: exception (Markdown and code: Markdown text fonts)
    var baseFont: UIFont { .systemFont(ofSize: baseFontSize) }

    var labelColor: UIColor {
        UIColor(SenkoColor.ink)
    }

    var secondaryLabelColor: UIColor {
        UIColor(SenkoColor.secondary)
    }

    var accentColor: UIColor {
        UIColor(SenkoColor.ember)
    }

    var linkColor: UIColor { accentColor }

    var codeBlockBackground: UIColor {
        UIColor { traits in
            UIColor(white: traits.userInterfaceStyle == .dark ? 0.15 : 0, alpha: 1)
        }
    }

    var codeBlockTextColor: UIColor {
        UIColor(red: 0.95, green: 0.92, blue: 0.87, alpha: 1)
    }

    var inlineCodeBackground: UIColor { senkoInlineCodeBackgroundColor }
    var inlineCodeColor: UIColor { accentColor }
    var blockquoteBarColor: UIColor { accentColor.withAlphaComponent(0.5) }

    var tableBorderColor: UIColor {
        UIColor(SenkoColor.line)
    }

    func headingFont(level: Int) -> UIFont {
        let multiplier: CGFloat
        switch level {
        case 1: multiplier = 1.5
        case 2: multiplier = 1.3
        case 3: multiplier = 1.15
        case 5: multiplier = 0.875
        case 6: multiplier = 0.85
        default: multiplier = 1
        }
        let weight: UIFont.Weight = (level == 1 || level == 2) ? .bold : .semibold
        // style: exception (Markdown and code: Markdown text fonts)
        return .systemFont(ofSize: baseFontSize * multiplier, weight: weight)
    }

    var inlineCodeFont: UIFont { codeTypeface(at: baseFontSize * 0.845) }
    var codeBlockFont: UIFont { codeTypeface(at: baseFontSize * 0.85) }

    private func codeTypeface(at size: CGFloat) -> UIFont {
        guard let named = UIFont(name: "Menlo", size: size) else {
            // style: exception (Markdown and code: Markdown text fonts)
            return .monospacedSystemFont(ofSize: size, weight: .regular)
        }
        let cjk = UIFontDescriptor(fontAttributes: [.name: "PingFangSC-Regular"])
        let descriptor = named.fontDescriptor.addingAttributes([.cascadeList: [cjk]])
        return UIFont(descriptor: descriptor, size: size)
    }
}
