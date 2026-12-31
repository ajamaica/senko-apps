import UIKit

/// `UIKeyInput` and `UITextInput` (`CodeTextView`): positions are `CodeTextPosition {line, col}`, UTF-16 columns.
extension CodeTextView {
    // MARK: UIKeyInput

    var hasText: Bool { lineCount > 1 || !content.engineText(0).isEmpty }

    func insertText(_ text: String) {
        if markedAt != nil { clearMarked() }
        guard !text.isEmpty else { return }
        commit(text == "\n" ? .newLine : .insert(text), host: false)
    }

    func deleteBackward() {
        if markedAt != nil {
            clearMarked()
            return
        }
        // The keyboard's Backspace: it selected the character before the caret a moment ago (`selectedTextRange`).
        // The caret goes back first, so the engine's own rules hold: one indent stop, an empty pair together.
        if let caret = keyboardBackspaceCaret, selections.count == 1, selections[0].head == caret, !selections[0].isCaret {
            selections = [CodeSel(caret: caret)]
        }
        keyboardBackspaceCaret = nil
        commit(.deleteBackward, host: false)
    }

    /// Whether `from`...`to` (drawn positions) is the one character before a lone caret at `to`.
    func isCharacterBeforeCaret(from: CodePos, to: CodePos) -> Bool {
        guard selections.count == 1, let caret = selections.first, caret.isCaret, caret.head == engine(to) else { return false }
        return text(from: from, to: to).count == 1
    }

    /// The keyboard replaced or emptied its own composition: the marked text goes, with no delegate calls (the
    /// keyboard made the change).
    func clearMarked() {
        markedAt = nil
        markedText = ""
        markedSelection = NSRange(location: 0, length: 0)
        content.setMarked(nil, at: CodePos(line: 0, col: 0))
        canvas.setNeedsDisplay()
        displayInteraction?.setNeedsSelectionUpdate()
    }

    // MARK: UITextInput: text and selection

    func text(in range: UITextRange) -> String? {
        guard let range = range as? CodeTextRange else { return nil }
        return text(from: range.from.pos, to: range.to.pos)
    }

    /// Drawn text between two drawn positions, lines joined with "\n".
    func text(from start: CodePos, to end: CodePos) -> String {
        var parts: [String] = []
        for line in Int(start.line)...Int(end.line) where line < lineCount {
            let utf16 = Array(content.displayedText(line).utf16)
            let from = line == Int(start.line) ? min(Int(start.col), utf16.count) : 0
            let to = line == Int(end.line) ? min(Int(end.col), utf16.count) : utf16.count
            parts.append(from < to ? String(decoding: utf16[from..<to], as: UTF16.self) : "")
        }
        return parts.joined(separator: "\n")
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard let range = range as? CodeTextRange else { return }
        if markedAt != nil { clearMarked() }
        // Backspace as "replace the character before the caret with nothing" stays a Backspace at the caret.
        if text.isEmpty, isCharacterBeforeCaret(from: range.from.pos, to: range.to.pos) {
            commit(.deleteBackward, host: false)
            return
        }
        selections = [CodeSel(anchor: engine(range.from.pos), head: engine(range.to.pos))]
        if text.isEmpty {
            if !range.isEmpty { commit(.deleteBackward, host: false) }
        } else {
            commit(.insert(text), host: false)
        }
    }

    var selectedTextRange: UITextRange? {
        get {
            if let at = markedAt {
                let start = CodePos(line: at.line, col: at.col + UInt32(markedSelection.location))
                return CodeTextRange(start, CodePos(line: at.line, col: start.col + UInt32(markedSelection.length)))
            }
            guard let primary = selections.first else { return nil }
            return CodeTextRange(display(primary.anchor), display(primary.head))
        }
        set {
            guard let range = newValue as? CodeTextRange else { return }
            if let at = markedAt {
                let length = UInt32(markedText.utf16.count)
                let inside = range.from.line == at.line && range.to.line == at.line
                    && range.from.col >= at.col && range.to.col <= at.col + length
                if inside {
                    markedSelection = NSRange(location: Int(range.from.col - at.col), length: Int(range.to.col - range.from.col))
                    selectionChanged()
                    return
                }
                discardMarkedText()
            }
            let anchor = engine(clampDrawn(range.from.pos)), head = engine(clampDrawn(range.to.pos))
            // UIKit's Backspace selects the character before the caret, then calls `deleteBackward` in the same turn.
            if isCharacterBeforeCaret(from: range.from.pos, to: range.to.pos) {
                keyboardBackspaceCaret = head
                DispatchQueue.main.async { [weak self] in self?.keyboardBackspaceCaret = nil }
            } else {
                keyboardBackspaceCaret = nil
            }
            selections = [CodeSel(anchor: anchor, head: head)]
        }
    }

    var markedTextRange: UITextRange? {
        guard let at = markedAt else { return nil }
        return CodeTextRange(at, CodePos(line: at.line, col: at.col + UInt32(markedText.utf16.count)))
    }


    func setMarkedText(_ text: String?, selectedRange: NSRange) {
        guard !readOnly else { return }
        guard let text, !text.isEmpty else {
            discardMarkedText()
            return
        }
        let at = markedAt ?? (selections.first?.start ?? CodePos(line: 0, col: 0))
        markedAt = at
        markedText = text
        let length = text.utf16.count
        let location = min(max(0, selectedRange.location), length)
        markedSelection = NSRange(location: location, length: min(selectedRange.length, length - location))
        content.setMarked(text, at: at)
        canvas.setNeedsDisplay()
        displayInteraction?.setNeedsSelectionUpdate()
    }

    func unmarkText() {
        guard markedAt != nil else { return }
        let text = markedText
        markedAt = nil
        markedText = ""
        markedSelection = NSRange(location: 0, length: 0)
        content.setMarked(nil, at: CodePos(line: 0, col: 0))
        if !text.isEmpty { commit(.insert(text), host: false) }
        canvas.setNeedsDisplay()
    }

    // MARK: UITextInput: positions

    var beginningOfDocument: UITextPosition { CodeTextPosition(line: 0, col: 0) }

    var endOfDocument: UITextPosition {
        let last = max(0, lineCount - 1)
        return CodeTextPosition(line: UInt32(last), col: UInt32(content.displayedLength(last)))
    }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        CodeTextRange(pos(fromPosition), pos(toPosition))
    }

    /// UITextInput offsets are UTF-16 counts, as UIKit's tokenizer and the keyboard read them (`CodeOffsets`).
    var offsets: CodeOffsets {
        .utf16(lines: lineCount, length: { self.content.displayedLength($0) })
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        let start = pos(position)
        let found = offsets.position(from: (Int(start.line), Int(start.col)), offset: offset)
        // A step that ends inside a character (a surrogate pair, a cluster) stops at that character's edge, in the
        // direction it was going.
        let text = content.displayedText(found.line) as NSString
        var col = found.col
        if col > 0, col < text.length {
            let cluster = text.rangeOfComposedCharacterSequence(at: col)
            if cluster.location != col { col = offset >= 0 ? cluster.upperBound : cluster.location }
        }
        return CodeTextPosition(line: UInt32(found.line), col: UInt32(col))
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left: return self.position(from: position, offset: -offset)
        case .right: return self.position(from: position, offset: offset)
        case .up, .down:
            let start = pos(position)
            let target = Int(start.line) + (direction == .up ? -offset : offset)
            guard target >= 0, target < lineCount else {
                return target < 0 ? beginningOfDocument : endOfDocument
            }
            let xAt = x(line: Int(start.line), col: Int(start.col))
            return CodeTextPosition(line: UInt32(target), col: UInt32(column(line: target, x: xAt)))
        @unknown default: return nil
        }
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let a = pos(position), b = pos(other)
        return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        let a = pos(from), b = pos(toPosition)
        return offsets.offset(from: (Int(a.line), Int(a.col)), to: (Int(b.line), Int(b.col)))
    }



    var textInputView: UIView { self }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        switch direction {
        case .left, .up: return range.start
        default: return range.end
        }
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let other = self.position(from: position, in: direction, offset: 1) else { return nil }
        return textRange(from: position, to: other)
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        .leftToRight
    }

    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // MARK: UITextInput: geometry

    func firstRect(for range: UITextRange) -> CGRect {
        guard let range = range as? CodeTextRange else { return .zero }
        return rects(from: range.from.pos, to: range.to.pos).first?.rect ?? caretRect(at: range.from.pos)
    }

    func caretRect(for position: UITextPosition) -> CGRect { caretRect(at: pos(position)) }

    func caretRect(at pos: CodePos) -> CGRect {
        let line = Int(pos.line)
        return CGRect(x: x(line: line, col: Int(pos.col)) - 1, y: y(ofLine: line), width: 2, height: lineHeight)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        guard let range = range as? CodeTextRange else { return [] }
        return rects(from: range.from.pos, to: range.to.pos)
    }

    /// One rectangle per line from `start` to `end` (drawn positions); a line break shows as a narrow sliver.
    func rects(from start: CodePos, to end: CodePos) -> [CodeSelectionRect] {
        guard start != end else { return [] }
        var boxes: [CodeSelectionRect] = []
        for line in Int(start.line)...Int(end.line) where line < lineCount {
            let length = content.displayedLength(line)
            let from = line == Int(start.line) ? Int(start.col) : 0
            let to = line == Int(end.line) ? Int(end.col) : length
            let left = x(line: line, col: from)
            var right = x(line: line, col: to)
            if line != Int(end.line) { right += charWidth / 2 }
            boxes.append(CodeSelectionRect(rect: CGRect(x: left, y: y(ofLine: line), width: max(0, right - left), height: lineHeight),
                                           containsStart: line == Int(start.line), containsEnd: line == Int(end.line)))
        }
        return boxes
    }

    func closestPosition(to point: CGPoint) -> UITextPosition? {
        let line = min(max(0, Int(floor((point.y - topInset) / lineHeight))), max(0, lineCount - 1))
        return CodeTextPosition(line: UInt32(line), col: UInt32(column(line: line, x: point.x)))
    }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        guard let found = closestPosition(to: point), let range = range as? CodeTextRange else { return nil }
        let p = pos(found)
        return CodeTextPosition(min(max(p, range.from.pos), range.to.pos))
    }

    func characterRange(at point: CGPoint) -> UITextRange? {
        guard let start = closestPosition(to: point) as? CodeTextPosition else { return nil }
        let text = content.displayedText(Int(start.line)) as NSString
        guard Int(start.col) < text.length else { return CodeTextRange(start.pos, start.pos) }
        let cluster = text.rangeOfComposedCharacterSequence(at: Int(start.col))
        return CodeTextRange(CodePos(line: start.line, col: UInt32(cluster.location)),
                             CodePos(line: start.line, col: UInt32(cluster.upperBound)))
    }
}
