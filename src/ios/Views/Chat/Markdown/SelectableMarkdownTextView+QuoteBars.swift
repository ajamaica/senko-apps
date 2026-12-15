import UIKit

/// Rules B: the bars beside quoted text. They are drawn by the view itself, under the attachment views,
/// and are not cut out around them.
extension SelectableMarkdownTextView {
    /// A stretch of quoted lines that gets one unbroken set of bars.
    private struct QuoteSpan {
        var rect: CGRect
        let depth: Int
        let startsOnRight: Bool
    }

    private static let barWidth: CGFloat = 3
    private static let barLead: CGFloat = 1
    private static let barStep: CGFloat = 13
    private static let barCorner: CGFloat = 2
    /// Two pieces from different quoted ranges still read as one quote when they are this close.
    private static let joinGap: CGFloat = 2

    override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard UIGraphicsGetCurrentContext() != nil else { return }

        let lineWidth = textContainer.size.width
        SelectableMarkdownTheme().blockquoteBarColor.setFill()
        for span in quoteSpans() where span.rect.height > 1 {
            for level in 0..<span.depth {
                let bar = CGRect(
                    x: CGFloat(level) * Self.barStep + Self.barLead, y: span.rect.minY,
                    width: Self.barWidth, height: span.rect.height)
                let placed = bar.fromStartEdge(width: lineWidth, startsOnRight: span.startsOnRight)
                UIBezierPath(roundedRect: placed, cornerRadius: Self.barCorner).fill()
            }
        }
    }

    private func quoteSpans() -> [QuoteSpan] {
        let storage = textStorage
        let text = storage.string as NSString
        var spans: [QuoteSpan] = []

        storage.enumerateAttribute(.blockquoteDepth, in: wholeText, options: []) { value, quoted, _ in
            guard let depth = value as? Int, depth > 0 else { return }
            let end = NSMaxRange(quoted)
            var cursor = quoted.location
            var isFirstPiece = true

            // One piece per paragraph of the quoted range.
            while cursor < end {
                let paragraph = text.paragraphRange(for: NSRange(location: cursor, length: 0))
                let piece = NSIntersectionRange(paragraph, quoted)
                guard piece.length > 0 else { break }
                cursor = NSMaxRange(piece)
                let opensRange = isFirstPiece
                isFirstPiece = false

                guard let lines = self.usedLines(of: piece) else { continue }
                let onRight = self.startsOnRight(at: piece.location)

                if let last = spans.last, last.depth == depth, last.startsOnRight == onRight,
                   !opensRange || lines.minY <= last.rect.maxY + Self.joinGap {
                    spans[spans.count - 1].rect = last.rect.union(lines)
                } else {
                    spans.append(QuoteSpan(rect: lines, depth: depth, startsOnRight: onRight))
                }
            }
        }
        return spans
    }

    /// The lines of a range as laid out, without the spacing after its last line. Nil when there is nothing to mark.
    private func usedLines(of range: NSRange) -> CGRect? {
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }
        var union = CGRect.null
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
            union = union.union(used)
        }
        guard !union.isNull, union.height > 0 else { return nil }
        return union
    }

    /// The side a paragraph starts on: its own writing direction, or the view's when it names none.
    private func startsOnRight(at location: Int) -> Bool {
        let style = textStorage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
        let direction = style?.baseWritingDirection ?? .natural
        return direction.startsOnRight(otherwise: effectiveUserInterfaceLayoutDirection)
    }
}
