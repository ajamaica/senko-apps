import SwiftUI
import UIKit

/// A value the person compares glyph by glyph (an SSH host-key fingerprint, a public key line, later a commit id or a
/// token-free URL on a card): monospaced, left to right, wrapped only between characters and never hyphenated, so every
/// glyph drawn is part of the value. SwiftUI's `Text` hyphenates a long run with no break opportunity (base64), drawing
/// a "-" the value doesn't have; this draws through a `UILabel` whose paragraph style says `.byCharWrapping` with
/// `hyphenationFactor = 0`. The value goes through `CodeVisibleText.plain` first (hidden characters as escapes); the
/// accessibility label is that same text. Android twin: code/senko/cards/CodeExactText.kt (when 7b's screens need it).
struct CodeExactText: View {
    let value: String
    var textStyle: UIFont.TextStyle = .body
    var color: Color = SenkoColor.ink
    var accessibilityID: String?

    /// `value` is already `CodeVisibleText.plain`'s output (prepared off the main thread): drawn as is.
    var escaped = false

    init(shown value: String, textStyle: UIFont.TextStyle = .body, color: Color = SenkoColor.ink, accessibilityID: String? = nil) {
        self.init(value, textStyle: textStyle, color: color, accessibilityID: accessibilityID)
        escaped = true
    }

    init(_ value: String, textStyle: UIFont.TextStyle = .body, color: Color = SenkoColor.ink, accessibilityID: String? = nil) {
        self.value = value
        self.textStyle = textStyle
        self.color = color
        self.accessibilityID = accessibilityID
    }

    var body: some View {
        Label(text: escaped ? value : CodeVisibleText.plain(value), textStyle: textStyle, color: UIColor(color), accessibilityID: accessibilityID)
            .codeVisibleLTR()
    }

    /// The paragraph style every exact text is drawn with: character wrapping, no hyphenation, left to right.
    static var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        style.hyphenationFactor = 0
        style.baseWritingDirection = .leftToRight
        style.alignment = .left
        return style
    }

    /// The drawn text: `text` monospaced at the Style role of `textStyle`'s size (`SenkoType.uiFont(monospaced:)`, which
    /// scales with the text size the app draws at), with `paragraphStyle`.
    static func attributed(_ text: String, textStyle: UIFont.TextStyle, color: UIColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font(textStyle), .foregroundColor: color,
                                                      .paragraphStyle: paragraphStyle])
    }

    static func font(_ textStyle: UIFont.TextStyle) -> UIFont {
        let role = role(textStyle)
        return role.uiFont(plain: true, monospaced: true)
    }

    /// The Style role of the same size as `textStyle` (17 body is `headline`'s regular form).
    static func role(_ textStyle: UIFont.TextStyle) -> SenkoType {
        switch textStyle {
        case .footnote: .footnote
        case .caption1: .caption
        case .caption2: .micro
        default: .headline
        }
    }

    /// The width that draws `text` on as many lines as `width` needs, with the characters spread evenly over them: a
    /// wrapped value never ends with a line of one or two characters (a 40-character commit id, a fingerprint). Nothing
    /// is inserted; only the width changes. Values with line breaks keep `width`.
    static func balancedWidth(_ text: String, font: UIFont, width: CGFloat) -> CGFloat {
        let count = text.count
        guard count > 0, !text.contains(where: \.isNewline) else { return width }
        let glyph = ("M" as NSString).size(withAttributes: [.font: font]).width
        guard glyph > 0 else { return width }
        let perLine = max(1, Int((width / glyph).rounded(.down)))
        guard count > perLine else { return width }
        let lines = (count + perLine - 1) / perLine
        let even = (count + lines - 1) / lines
        return min(width, (CGFloat(even) * glyph).rounded(.up) + 1)
    }

    private struct Label: UIViewRepresentable {
        let text: String
        let textStyle: UIFont.TextStyle
        let color: UIColor
        let accessibilityID: String?

        func makeUIView(context: Context) -> UILabel {
            let label = UILabel()
            label.numberOfLines = 0
            label.lineBreakMode = .byCharWrapping
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.required, for: .vertical)
            return label
        }

        func updateUIView(_ label: UILabel, context: Context) {
            label.attributedText = CodeExactText.attributed(text, textStyle: textStyle, color: color)
            label.accessibilityLabel = text
            label.accessibilityIdentifier = accessibilityID
            label.isAccessibilityElement = true
            label.accessibilityTraits = .staticText
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView label: UILabel, context: Context) -> CGSize? {
            var width = proposal.width ?? UIView.layoutFittingExpandedSize.width
            if proposal.width != nil {
                width = CodeExactText.balancedWidth(text, font: CodeExactText.font(textStyle), width: width)
            }
            let fitted = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            return CGSize(width: min(width, fitted.width.rounded(.up)), height: fitted.height.rounded(.up))
        }
    }
}
