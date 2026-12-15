import SwiftUI
import UIKit

/// The text of one table cell: its inline nodes turned into one attributed string.
///
/// The same text is used to measure the row and to fill the cell view, so the two agree.
struct TableCellContent {
    let text: NSAttributedString
    /// True when the cell has something to tap: a markdown link, or a bare address found in its text.
    let hasLinks: Bool
    /// The inline formulas of the cell, in text order.
    let formulas: [MathAttachment]

    /// - Parameters:
    ///   - font: the row's font; emphasis and strong start from it.
    ///   - alignment: the column's marker. An unmarked column starts where the table starts.
    ///   - findsBareLinks: look for addresses typed without markdown. Measuring does not need it, since a link
    ///     changes colour and underline but not size.
    init(nodes: [InlineNode], font: UIFont, theme: SelectableMarkdownTheme, alignment: RawTableColumnAlignment,
         tableStartsOnRight: Bool, findsBareLinks: Bool = true) {
        var writer = Writer(theme: theme)
        writer.write(nodes, font: font)
        let output = writer.output
        let whole = NSRange(location: 0, length: output.length)

        var linked = writer.sawLinkNode
        if !linked, findsBareLinks, whole.length > 0, let detector = Self.addressDetector {
            let linkLook = Self.linkLook(theme)
            for match in detector.matches(in: output.string, options: [], range: whole) {
                guard let url = match.url else { continue }
                output.addAttribute(.link, value: url, range: match.range)
                output.addAttributes(linkLook, range: match.range)
                linked = true
            }
        }

        let paragraph = NSMutableParagraphStyle()
        switch alignment {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        case .none: paragraph.alignment = tableStartsOnRight ? .right : .left
        }
        // A cell reads in its own direction; one with no letters (a number, a symbol) follows the table.
        let cellStartsOnRight = ContentDirection.startsOnRight(
            output.string, otherwise: tableStartsOnRight ? LayoutDirection.rightToLeft : .leftToRight)
        paragraph.baseWritingDirection = cellStartsOnRight ? .rightToLeft : .leftToRight
        output.addAttribute(.paragraphStyle, value: paragraph, range: whole)

        text = output
        hasLinks = linked
        formulas = writer.formulas
    }

    static func linkLook(_ theme: SelectableMarkdownTheme) -> [NSAttributedString.Key: Any] {
        [.foregroundColor: theme.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue]
    }

    /// Nil when the system cannot make one; then bare addresses stay plain text.
    private static let addressDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Walks the nodes and appends to `output`. Wrapping nodes (strikethrough, link) write their children first
    /// and then mark the range the children took.
    private struct Writer {
        let theme: SelectableMarkdownTheme
        let output = NSMutableAttributedString()
        var sawLinkNode = false
        var formulas: [MathAttachment] = []

        mutating func write(_ nodes: [InlineNode], font: UIFont) {
            for node in nodes {
                switch node {
                case .text(let string), .html(let string):
                    append(string, font: font)
                case .softBreak:
                    append(" ", font: font)
                case .lineBreak:
                    append("\n", font: font)
                case .code(let source):
                    // Code keeps its own font inside bold or italic text.
                    output.append(NSAttributedString(string: source, attributes: [
                        .font: theme.inlineCodeFont,
                        .foregroundColor: theme.inlineCodeColor,
                        .inlineCodeBackground: true,
                        .backgroundColor: senkoInlineCodeBackgroundColor,
                    ]))
                case .emphasis(let children):
                    write(children, font: font.withTraits(.traitItalic))
                case .strong(let children):
                    write(children, font: Self.bold(font))
                case .strikethrough(let children):
                    let start = output.length
                    write(children, font: font)
                    output.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                                        range: NSRange(location: start, length: output.length - start))
                case .link(let destination, let children):
                    sawLinkNode = true
                    let start = output.length
                    write(children, font: font)
                    let range = NSRange(location: start, length: output.length - start)
                    // A destination that is no URL still looks like a link; it just does nothing.
                    if let url = URL(string: destination) {
                        output.addAttribute(.link, value: url, range: range)
                    }
                    output.addAttributes(TableCellContent.linkLook(theme), range: range)
                case .image(_, let children):
                    // A cell has no room for a picture: show what the image is called.
                    write(children, font: font)
                case .inlineMath(let latex):
                    let formula = MathAttachment(latex: latex, isBlock: false, theme: theme)
                    formula.inlineDrawable = true
                    formulas.append(formula)
                    let character = NSMutableAttributedString(attachment: formula)
                    character.addAttributes(plain(font), range: NSRange(location: 0, length: character.length))
                    output.append(character)
                }
            }
        }

        private func plain(_ font: UIFont) -> [NSAttributedString.Key: Any] {
            // style: exception (Markdown and code: table text)
            [.font: font, .foregroundColor: UIColor.label]
        }

        private func append(_ string: String, font: UIFont) {
            output.append(NSAttributedString(string: string, attributes: plain(font)))
        }

        /// The same face and size at bold weight, keeping italic when the font has it.
        private static func bold(_ font: UIFont) -> UIFont {
            let descriptor = font.fontDescriptor
            var traits = (descriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]) ?? [:]
            traits[.weight] = UIFont.Weight.bold
            return UIFont(descriptor: descriptor.addingAttributes([.traits: traits]), size: font.pointSize)
        }
    }
}
