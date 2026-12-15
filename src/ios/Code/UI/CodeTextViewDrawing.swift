import UIKit

/// Drawing the visible lines, secondary carets and find highlights (`CodeTextView`).
extension CodeTextView {
    // MARK: Drawing

    func draw(in context: CGContext, rect: CGRect) {
        let offset = bounds.origin
        context.setFillColor(palette.background.cgColor)
        context.fill(rect)
        guard let visible = visibleLines else { return }
        let primary = selections.first
        for line in visible {
            let top = y(ofLine: line) - offset.y
            if primary?.isCaret == true, Int(primary!.head.line) == line {
                context.setFillColor(palette.currentLine.cgColor)
                context.fill(CGRect(x: 0, y: top, width: bounds.width, height: lineHeight))
            }
        }
        // Secondary selections and carets (the primary is the display interaction's).
        for sel in selections.dropFirst() {
            if sel.isCaret {
                let caret = caretRect(at: display(sel.head)).offsetBy(dx: -offset.x, dy: -offset.y)
                context.setFillColor(palette.caret.cgColor)
                context.fill(caret)
            } else {
                context.setFillColor(palette.secondarySelection.cgColor)
                for box in rects(from: display(sel.start), to: display(sel.end)) {
                    context.fill(box.rect.offsetBy(dx: -offset.x, dy: -offset.y))
                }
            }
        }
        drawFindMatches(in: context, visible: visible, offset: offset)
        drawPendingOutline(in: context, visible: visible, offset: offset)
        for line in visible {
            guard let fragment = fragment(line) else { continue }
            let top = y(ofLine: line) - offset.y
            fragment.draw(at: CGPoint(x: textLeft - offset.x, y: top + textOffset(fragment)), in: context)
        }
        drawDiagnosticUnderlines(in: context, visible: visible, offset: offset)
        // The gutter stays put while the text scrolls sideways.
        context.setFillColor(palette.background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: gutterWidth + 4, height: bounds.height))
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        for line in visible {
            let current = primary.map { Int($0.head.line) == line } ?? false
            if current, primary?.isCaret == true {
                context.setFillColor(palette.currentLine.cgColor)
                context.fill(CGRect(x: 0, y: y(ofLine: line) - offset.y, width: gutterWidth + 4, height: lineHeight))
            }
            let number = "\(line + 1)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: lineNumberFont, .paragraphStyle: style,
                .foregroundColor: current ? palette.text : palette.gutter,
            ]
            let height = lineNumberFont.lineHeight
            number.draw(in: CGRect(x: gutterLead, y: y(ofLine: line) - offset.y + (lineHeight - height) / 2,
                                   width: gutterWidth - gutterLead - 8, height: height), withAttributes: attributes)
        }
        drawDiagnosticDots(in: context, visible: visible, offset: offset)
        // Lines drawn plain while the engine's parse runs are asked for again, a frame at a time.
        pumpStyles()
    }

    // MARK: Diagnostics

    /// The marks overlapping `visible`, in text order (marks are in start order; there can be 1,000 in a file, some over
    /// the whole file). The first one is found by binary search on the running furthest line (`diagnosticReach`), the
    /// last by the start lines.
    func diagnosticMarksToDraw(visible: Range<Int>) -> [CodeDiagnosticMark] {
        guard !diagnosticMarks.isEmpty, diagnosticReach.count == diagnosticMarks.count else { return [] }
        var low = 0, high = diagnosticMarks.count
        while low < high {
            let mid = (low + high) / 2
            if Int(diagnosticReach[mid]) < visible.lowerBound { low = mid + 1 } else { high = mid }
        }
        var out: [CodeDiagnosticMark] = []
        for index in low..<diagnosticMarks.count {
            let mark = diagnosticMarks[index]
            guard Int(mark.start.line) < visible.upperBound else { break }
            if Int(mark.end.line) >= visible.lowerBound { out.append(mark) }
        }
        return out
    }

    /// A wavy underline under each diagnostic's text on the visible lines only (dotted for hints), in its severity's
    /// colour; an empty range marks one character; an edited one at half strength. Bounded per frame: each mark is
    /// clamped to the visible lines, the covered columns of each line are merged per severity (overlapping long marks draw
    /// once), only the merged ends are measured, and each colour is one path.
    func drawDiagnosticUnderlines(in context: CGContext, visible: Range<Int>, offset: CGPoint) {
        guard !diagnosticMarks.isEmpty, lineCount > 0 else { return }
        let lastVisible = min(visible.upperBound, lineCount) - 1
        guard lastVisible >= visible.lowerBound else { return }
        struct Key: Hashable { let line: Int; let severity: CodeDiagnostic.Severity; let stale: Bool }
        var spans: [Key: [(from: Int, to: Int)]] = [:]
        for mark in diagnosticMarksToDraw(visible: visible) {
            let first = max(Int(mark.start.line), visible.lowerBound), last = min(Int(mark.end.line), lastVisible)
            guard first <= last else { continue }
            for line in first...last {
                let length = content.displayedLength(line)
                let from = line == Int(mark.start.line) ? min(Int(display(mark.start).col), length) : 0
                let to = line == Int(mark.end.line) ? min(Int(display(mark.end).col), length) : length
                spans[Key(line: line, severity: mark.severity, stale: mark.stale), default: []].append((from, max(from, to)))
            }
        }
        var paths: [Key: CGMutablePath] = [:]
        for (key, list) in spans {
            var merged: [(from: Int, to: Int)] = []
            for span in list.sorted(by: { $0.from < $1.from }) {
                if let last = merged.last, span.from <= last.to { merged[merged.count - 1].to = max(last.to, span.to) }
                else { merged.append(span) }
            }
            let y = self.y(ofLine: key.line) - offset.y + lineHeight - 3
            let pathKey = Key(line: 0, severity: key.severity, stale: key.stale)
            let path = paths[pathKey] ?? CGMutablePath()
            for span in merged {
                let left = x(line: key.line, col: span.from) - offset.x
                let right = span.to > span.from ? x(line: key.line, col: span.to) - offset.x : left + max(charWidth, 4)
                if key.severity == .hint {
                    path.move(to: CGPoint(x: left, y: y))
                    path.addLine(to: CGPoint(x: right, y: y))
                } else {
                    var px = left
                    var up = true
                    path.move(to: CGPoint(x: px, y: y))
                    while px < right {
                        let next = min(px + 2, right)
                        path.addLine(to: CGPoint(x: next, y: y + (up ? -1.5 : 1.5)))
                        up.toggle()
                        px = next
                    }
                }
            }
            paths[pathKey] = path
        }
        context.saveGState()
        defer { context.restoreGState() }
        for (key, path) in paths {
            let color = key.severity.uiColor.resolvedColor(with: traitCollection).withAlphaComponent(key.stale ? 0.5 : 1)
            context.setStrokeColor(color.cgColor)
            if key.severity == .hint {
                context.setLineWidth(1.5)
                context.setLineDash(phase: 0, lengths: [1.5, 2.5])
            } else {
                context.setLineWidth(1.2)
                context.setLineDash(phase: 0, lengths: [])
            }
            context.addPath(path)
            context.strokePath()
        }
    }

    /// A dot in the gutter on each visible line with a diagnostic, in the worst one's colour.
    func drawDiagnosticDots(in context: CGContext, visible: Range<Int>, offset: CGPoint) {
        guard !diagnosticMarks.isEmpty else { return }
        var worst: [Int: CodeDiagnosticMark] = [:]
        for mark in diagnosticMarksToDraw(visible: visible) {
            let line = Int(mark.start.line)
            guard visible.contains(line) else { continue }
            if let seen = worst[line], seen.severity <= mark.severity { continue }
            worst[line] = mark
        }
        for (line, mark) in worst {
            let color = mark.severity.uiColor.resolvedColor(with: traitCollection).withAlphaComponent(mark.stale ? 0.5 : 1)
            let size: CGFloat = 6
            let rect = CGRect(x: gutterLead + 3, y: y(ofLine: line) - offset.y + (lineHeight - size) / 2, width: size, height: size)
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: rect)
        }
    }

    /// Where a line's fragment is drawn below its row's top: its first text line centred on the row. The fragment
    /// itself can be taller than a line (TextKit adds an empty line fragment after the document's last line break),
    /// so centring the whole fragment would lift the text off its row.
    func textOffset(_ fragment: NSTextLayoutFragment) -> CGFloat {
        guard let row = fragment.textLineFragments.first else {
            return (lineHeight - fragment.layoutFragmentFrame.height) / 2
        }
        let bounds = row.typographicBounds
        return (lineHeight - bounds.height) / 2 - bounds.minY
    }

    /// The vertical middle of `line`'s drawn text, in content coordinates (tests: it sits on the line's row).
    func textMidY(_ line: Int) -> CGFloat? {
        guard let fragment = fragment(line), let row = fragment.textLineFragments.first else { return nil }
        return y(ofLine: line) + textOffset(fragment) + row.typographicBounds.midY
    }

    // MARK: Find

    /// The find matches on the visible lines: a soft ember fill with a ring, the current one fuller.
    func drawFindMatches(in context: CGContext, visible: Range<Int>, offset: CGPoint) {
        guard !findMatches.isEmpty else { return }
        let dark = traitCollection.userInterfaceStyle == .dark
        let ember = UIColor(SenkoColor.ember).resolvedColor(with: traitCollection)
        // The first match on screen, by binary search (there can be 10 000).
        var low = 0, high = findMatches.count
        while low < high {
            let mid = (low + high) / 2
            if Int(findMatches[mid].end.line) < visible.lowerBound { low = mid + 1 } else { high = mid }
        }
        for index in low..<findMatches.count {
            let match = findMatches[index]
            guard Int(match.start.line) < visible.upperBound else { break }
            let current = index == findCurrent
            for box in rects(from: display(match.start), to: display(match.end)) {
                let rect = box.rect.offsetBy(dx: -offset.x, dy: -offset.y).insetBy(dx: 0, dy: 2)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: SenkoRadius.xs)
                context.setFillColor(ember.withAlphaComponent(current ? (dark ? 0.34 : 0.32) : (dark ? 0.16 : 0.14)).cgColor)
                context.addPath(path.cgPath)
                context.fillPath()
                context.setStrokeColor(ember.withAlphaComponent(dark ? 0.6 : 0.55).cgColor)
                context.setLineWidth(current ? 1.5 : 1)
                context.addPath(path.cgPath)
                context.strokePath()
            }
        }
    }

    /// Senko's waiting changes: an ember outline around the lines each applies to.
    func drawPendingOutline(in context: CGContext, visible: Range<Int>, offset: CGPoint) {
        guard !pendingLines.isEmpty else { return }
        let dark = traitCollection.userInterfaceStyle == .dark
        let ember = UIColor(SenkoColor.ember).resolvedColor(with: traitCollection)
        for lines in pendingLines where lines.upperBound > visible.lowerBound && lines.lowerBound < visible.upperBound {
            let top = y(ofLine: lines.lowerBound) - offset.y
            let rect = CGRect(x: textLeft - 6, y: top + 1, width: bounds.width - textLeft + 2,
                              height: CGFloat(lines.count) * lineHeight - 2)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: SenkoRadius.xs)
            context.setFillColor(ember.withAlphaComponent(dark ? 0.08 : 0.06).cgColor)
            context.addPath(path.cgPath)
            context.fillPath()
            context.setStrokeColor(ember.withAlphaComponent(dark ? 0.75 : 0.7).cgColor)
            context.setLineWidth(1.5)
            context.addPath(path.cgPath)
            context.strokePath()
        }
    }

    /// Where `match` is highlighted on its first line (view coordinates): the tests' check of UTF-16 columns.
    func findHighlightRect(_ match: CodeFindMatch) -> CGRect {
        rects(from: display(match.start), to: display(match.end)).first?.rect ?? .zero
    }

    /// Selects `match` and scrolls it into view (find's ↑ / ↓).
    func showFindMatch(_ match: CodeFindMatch) {
        discardMarkedText()
        inputDelegate?.selectionWillChange(self)
        engineChanged(selections: [CodeSel(anchor: match.start, head: match.end)], changed: nil)
        inputDelegate?.selectionDidChange(self)
    }
}

/// Draws the visible lines for `CodeTextView` (it sits over the scroll view's visible bounds).
final class CodeCanvas: UIView {
    weak var host: CodeTextView?

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), let host else { return }
        host.draw(in: context, rect: rect)
    }
}

/// One diagnostic as the editor draws it.
struct CodeDiagnosticMark: Equatable {
    let start: CodePos
    let end: CodePos
    let severity: CodeDiagnostic.Severity
    let stale: Bool
}
