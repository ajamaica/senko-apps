import UIKit

// Reconstructed from public text-layout and raster observations frozen before this implementation.
final class SenkoLayoutManager: NSLayoutManager {
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<CGRect>, count rectCount: Int, forCharacterRange charRange: NSRange, color: UIColor) {
        guard let storage = textStorage,
              charRange.location != NSNotFound,
              charRange.location >= 0, charRange.length > 0,
              charRange.location < storage.length,
              charRange.length <= storage.length - charRange.location else {
            super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: color)
            return
        }
        var marked = false
        storage.enumerateAttribute(.inlineCodeBackground, in: charRange) { value, _, stop in
            if value != nil { marked = true; stop.pointee = true }
        }
        guard marked, let context = UIGraphicsGetCurrentContext() else {
            super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: color)
            return
        }
        guard rectCount > 0 else { return }
        let content = storage.string as NSString
        let selectedGlyphs = glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
        // Vertical placement is decided per span: its line count and its first font.
        var spanLineCount = 0
        enumerateLineFragments(forGlyphRange: selectedGlyphs) { _, _, _, _, _ in spanLineCount += 1 }
        let spanFont = storage.attribute(.font, at: charRange.location, effectiveRange: nil) as? UIFont
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(senkoInlineCodeBackgroundColor.cgColor)
        context.beginPath()

        for index in 0..<rectCount {
            let supplied = rectArray[index]
            guard supplied.width > 2 else { continue }
            var rightEdge: CGFloat?
            var band: (y: CGFloat, height: CGFloat)?
            enumerateLineFragments(forGlyphRange: selectedGlyphs) { line, used, container, lineGlyphs, _ in
                guard line.midY >= supplied.minY, line.midY <= supplied.maxY else { return }
                let selected = NSIntersectionRange(selectedGlyphs, lineGlyphs)
                guard selected.length > 0 else { return }
                let characters = NSIntersectionRange(charRange, self.characterRange(forGlyphRange: selected, actualGlyphRange: nil))
                guard characters.length > 0 else { return }
                var end = NSMaxRange(characters)
                while end > characters.location,
                      let scalar = UnicodeScalar(content.character(at: end - 1)),
                      CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    end -= 1
                }
                if end > characters.location {
                    let visible = NSRange(location: characters.location, length: end - characters.location)
                    let glyphs = self.glyphRange(forCharacterRange: visible, actualCharacterRange: nil)
                    let bounds = self.boundingRect(forGlyphRange: glyphs, in: container)
                    rightEdge = max(rightEdge ?? bounds.maxX, bounds.maxX)
                } else {
                    let slice = content.substring(with: characters)
                    guard slice.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) }) else { return }
                }
                // The supplied rect is the band unless it disagrees with the line's
                // used rect: taller (line spacing included), or, for a span on one
                // line only, much shorter than the line it sits in.
                if band == nil { band = (supplied.minY, supplied.height) }
                let includesSpacing = supplied.height > used.height + 2
                let shortInTallLine = spanLineCount == 1 && supplied.height < used.height * 0.8
                if includesSpacing || shortInTallLine { band = (used.minY, used.height) }
            }
            guard let band else { continue }
            let fontHeight = spanFont?.lineHeight ?? band.height
            let height = min(fontHeight + 4, band.height)
            let top = band.y + (band.height - height) / 2
            let trimmedEnd = rightEdge.map { min(supplied.maxX, $0 + 2) }
            let end = trimmedEnd.flatMap { $0 > supplied.minX ? $0 : nil } ?? supplied.maxX
            let width = end - supplied.minX
            guard width > 0 else { continue }
            let shape = CGRect(x: supplied.minX - 0.5, y: top - 0.5,
                               width: width + 1, height: height)
            // style: exception (Markdown and code: inline code background)
            context.addPath(UIBezierPath(roundedRect: shape, cornerRadius: 5).cgPath)
        }
        context.fillPath()
    }
}
