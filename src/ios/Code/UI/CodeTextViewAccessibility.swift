import UIKit

/// VoiceOver: the caret line as the value, the Lines rotor (`CodeTextView`).
extension CodeTextView {
    // MARK: Accessibility

    /// The caret's line as drawn (marked text included), which VoiceOver reads as the text view's value.
    override var accessibilityValue: String? {
        get {
            let line = min(Int(selections.first?.head.line ?? 0), max(0, lineCount - 1))
            return content.displayedText(line)
        }
        set {}
    }

    /// VoiceOver's Lines rotor: the caret moves to the start of the previous or next line, which is then read.
    func linesRotor() -> UIAccessibilityCustomRotor {
        UIAccessibilityCustomRotor(name: AppLocalized("Lines (of text)")) { [weak self] predicate in
            guard let self else { return nil }
            return self.rotorLine(forward: predicate.searchDirection == .next)
        }
    }

    /// Moves the caret one line for the rotor; nil at either end.
    func rotorLine(forward: Bool) -> UIAccessibilityCustomRotorItemResult? {
        discardMarkedText()
        let current = Int(selections.first?.head.line ?? 0)
        let target = current + (forward ? 1 : -1)
        guard target >= 0, target < lineCount else { return nil }
        inputDelegate?.selectionWillChange(self)
        selections = [CodeSel(caret: CodePos(line: UInt32(target), col: 0))]
        inputDelegate?.selectionDidChange(self)
        scrollCaretIntoView()
        let end = CodePos(line: UInt32(target), col: UInt32(content.displayedLength(target)))
        return UIAccessibilityCustomRotorItemResult(targetElement: self,
                                                    targetRange: CodeTextRange(CodePos(line: UInt32(target), col: 0), end))
    }
}
