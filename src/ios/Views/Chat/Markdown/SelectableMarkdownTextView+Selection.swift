import UIKit

/// Rules S: selection, the view's own gestures, the edit menu and what Copy puts on the pasteboard.
///
/// Points are looked up in the text as they come, in view coordinates, although the text sits four points
/// lower. That is the documented behaviour.
extension SelectableMarkdownTextView {
    struct SelectionMemo {
        enum Handle { case start, end }

        /// The answer `updateSelectionState()` last gave the list.
        var exists = false
        var startOffset: Int?
        var endOffset: Int?
        /// The handle that moved last; the one a drag near the list's edge carries on moving.
        var movingHandle: Handle = .end
        /// Where a run of shift-clicks started from.
        var shiftAnchor: Int?
    }

    /// Whether some text is selected right now (a caret is not a selection).
    private var hasSelectedText: Bool {
        guard let range = selectedTextRange else { return false }
        return !range.isEmpty
    }

    // MARK: Selection state (S1)

    func updateSelectionState() {
        let exists = hasSelectedText
        if exists != selectionMemo.exists {
            selectionMemo.exists = exists
            enclosingList?.hasActiveTextSelection = exists
        }
        guard let list = enclosingList else { return }
        guard exists, let range = selectedTextRange else {
            selectionMemo.startOffset = nil
            selectionMemo.endOffset = nil
            list.stopSelectionAutoScroll()
            return
        }
        let start = offset(from: beginningOfDocument, to: range.start)
        let end = offset(from: beginningOfDocument, to: range.end)
        if let known = selectionMemo.endOffset, known != end {
            selectionMemo.movingHandle = .end
        } else if let known = selectionMemo.startOffset, known != start {
            selectionMemo.movingHandle = .start
        } else {
            selectionMemo.movingHandle = .end
        }
        selectionMemo.startOffset = start
        selectionMemo.endOffset = end
    }

    // MARK: Following the finger (S2, S3)

    @objc func handleSelectionDragTrack(_ g: UILongPressGestureRecognizer) {
        guard let list = enclosingList else { return }
        switch g.state {
        case .began, .changed:
            guard hasSelectedText else {
                list.stopSelectionAutoScroll()
                return
            }
            list.onAutoScrollStep = { [weak self, weak list] point in
                guard let self, let list else { return }
                self.extendSelection(toListPoint: point, in: list)
            }
            list.updateSelectionAutoScroll(touchPoint: g.location(in: list))
        case .ended, .cancelled, .failed:
            list.onAutoScrollStep = nil
            list.stopSelectionAutoScroll()
        default:
            break
        }
    }

    /// The list scrolled under a resting finger: the moving handle goes to the text now under it.
    private func extendSelection(toListPoint point: CGPoint, in list: UIView) {
        let here = list.convert(point, to: self)
        guard let target = closestPosition(to: here), let current = selectedTextRange else { return }
        let wanted: UITextRange?
        switch selectionMemo.movingHandle {
        case .end: wanted = textRange(from: current.start, to: target)
        case .start: wanted = textRange(from: target, to: current.end)
        }
        guard let wanted, !wanted.isEmpty else { return }
        let sameStart = compare(wanted.start, to: current.start) == .orderedSame
        let sameEnd = compare(wanted.end, to: current.end) == .orderedSame
        if sameStart && sameEnd { return }
        selectedTextRange = wanted
    }

    // MARK: First responder (S4, S5)

    override func becomeFirstResponder() -> Bool {
        // UIKit scrolls the enclosing scroll view to the new responder; the list must stay where it is.
        // The list is found once: the view may no longer be below it when `super` returns.
        let list = enclosingList
        list?.offsetLocked = true
        let became = super.becomeFirstResponder()
        list?.offsetLocked = false
        if became { list?.trackedTextResponder = self }
        return became
    }

    override func resignFirstResponder() -> Bool {
        // Found once, as above: UIKit can take the row out of the list while `super` runs.
        let list = enclosingList
        if list?.isApplyingSnapshot == true {
            responderLogger.warning("text view resigns first responder while the list applies a snapshot")
        }
        list?.offsetLocked = true
        let resigned = super.resignFirstResponder()
        list?.offsetLocked = false
        if let list, list.trackedTextResponder === self {
            list.trackedTextResponder = nil
        }
        if selectionMemo.exists {
            selectionMemo.exists = false
            list?.hasActiveTextSelection = false
        }
        selectionMemo.startOffset = nil
        selectionMemo.endOffset = nil
        list?.stopSelectionAutoScroll()
        return resigned
    }

    // MARK: Looking up a point (S7)

    private func characterIndex(at point: CGPoint) -> Int {
        layoutManager.characterIndex(for: point, in: textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
    }

    /// Whether `point` is past the text, or beside the line that `index` is on.
    private func isEmptySpace(_ point: CGPoint, index: Int) -> Bool {
        guard index < textStorage.length else { return true }
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        let used = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        return !used.contains(point)
    }

    private func isOverAttachmentView(_ point: CGPoint) -> Bool {
        attachmentViews.contains { $0.frame.contains(point) }
    }

    // MARK: Recognisers (S8–S10)

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let tap = codeTapRecogniser, gestureRecognizer === tap {
            if hasSelectedText { return false }
            let point = tap.location(in: self)
            if isOverAttachmentView(point) { return false }
            let index = characterIndex(at: point)
            if isEmptySpace(point, index: index) { return onTapBlank != nil }
            if textStorage.attribute(.link, at: index, effectiveRange: nil) != nil { return false }
            return textStorage.attribute(.inlineCodeText, at: index, effectiveRange: nil) != nil
        }
        if gestureRecognizer === panGestureRecognizer {
            // A sideways drag over something that scrolls sideways itself belongs to that, not to this view.
            let point = panGestureRecognizer.location(in: self)
            let overScrollingText = attachmentViews.contains { hosted in
                hosted.frame.contains(point) && Self.firstTextView(below: hosted)?.isScrollEnabled == true
            }
            if overScrollingText {
                let velocity = panGestureRecognizer.velocity(in: self)
                if abs(velocity.x) > abs(velocity.y) { return false }
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// The first text view below `view`, depth first, whether it scrolls or not.
    private static func firstTextView(below view: UIView) -> UITextView? {
        for child in view.subviews {
            if let text = child as? UITextView { return text }
            if let deeper = firstTextView(below: child) { return deeper }
        }
        return nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if let tracker = fingerTracker, gestureRecognizer === tracker || otherGestureRecognizer === tracker {
            return true
        }
        if let tap = codeTapRecogniser, gestureRecognizer === tap {
            return otherGestureRecognizer is UITapGestureRecognizer
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let tap = codeTapRecogniser, gestureRecognizer === tap else { return false }
        guard otherGestureRecognizer is UILongPressGestureRecognizer else { return false }
        return otherGestureRecognizer !== fingerTracker
    }

    // MARK: Taps (S11, S12)

    @objc func handleInlineCodeTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let point = gesture.location(in: self)
        let length = textStorage.length

        if isOverAttachmentView(point) {
            SelectableMarkdownTextViewLog.taps.debug("tap at \(point) is on an attachment view")
            return
        }
        let index = characterIndex(at: point)
        if isEmptySpace(point, index: index) {
            SelectableMarkdownTextViewLog.taps.debug("tap at \(point) on empty space, index=\(index) length=\(length) handler=\(self.onTapBlank != nil)")
            onTapBlank?(convert(point, to: nil))
            return
        }
        guard let code = textStorage.attribute(.inlineCodeText, at: index, effectiveRange: nil) as? String else {
            SelectableMarkdownTextViewLog.taps.debug("tap at \(point) on text, index=\(index) length=\(length)")
            return
        }
        SelectableMarkdownTextViewLog.taps.debug("tap at \(point) on inline code, index=\(index) length=\(length)")
        copyInlineCode(code, at: index)
    }

    private func copyInlineCode(_ code: String, at index: Int) {
        UIPasteboard.general.string = code

        var marked = NSRange(location: index, length: 0)
        _ = textStorage.attribute(.inlineCodeText, at: index, effectiveRange: &marked)
        let glyphs = layoutManager.glyphRange(forCharacterRange: marked, actualCharacterRange: nil)
        let codeRect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)

        let highlight = UIView(frame: codeRect.insetBy(dx: -2, dy: -1))
        // style: exception (Markdown and code: the inline code copied mark)
        highlight.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.18)
        // style: exception (Markdown and code: the inline code copied mark)
        highlight.layer.cornerRadius = 4
        highlight.isUserInteractionEnabled = false
        addSubview(highlight)

        let label = UILabel()
        label.text = "Copied"
        // style: exception (Markdown and code: the inline code copied mark)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        // style: exception (Markdown and code: the inline code copied mark)
        label.textColor = .white
        // style: exception (Markdown and code: the inline code copied mark)
        label.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        label.textAlignment = .center
        // style: exception (Markdown and code: the inline code copied mark)
        label.layer.cornerRadius = 4
        label.clipsToBounds = true
        label.sizeToFit()
        label.frame.size = CGSize(width: label.frame.width + 12, height: label.frame.height + 4)
        label.center = CGPoint(x: codeRect.midX, y: codeRect.minY - label.frame.height / 2 - 4)
        if label.frame.minX < 0 { label.frame.origin.x = 0 }
        if label.frame.maxX > bounds.width { label.frame.origin.x = bounds.width - label.frame.width }
        label.alpha = 0
        addSubview(label)

        SenkoMotion.animate(.quick) { label.alpha = 1 }
        SenkoMotion.animate(.emphasized, delay: 0.8, animations: {
            label.alpha = 0
            highlight.alpha = 0
        }, completion: {
            label.removeFromSuperview()
            highlight.removeFromSuperview()
        })
    }

    // MARK: Touches (S13)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else {
            super.touchesBegan(touches, with: event)
            return
        }
        let point = touch.location(in: self)
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer, fractionOfDistanceThroughGlyph: nil)
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        let shiftHeld = event?.modifierFlags.contains(.shift) ?? false

        // A selection left over from before must not swallow a tap on a link.
        if !shiftHeld, index < textStorage.length,
           textStorage.attribute(.link, at: index, effectiveRange: nil) != nil {
            super.touchesBegan(touches, with: event)
            return
        }

        if shiftHeld {
            // The text can have become shorter since the anchor was remembered.
            let anchor = min(selectionMemo.shiftAnchor ?? selectedRange.location, textStorage.length)
            selectedRange = NSRange(location: min(anchor, index), length: abs(anchor - index))
            if selectionMemo.shiftAnchor == nil { selectionMemo.shiftAnchor = anchor }
            return
        }
        selectionMemo.shiftAnchor = nil

        let selected = selectedRange
        if selected.length == 0 || NSLocationInRange(index, selected) || index == NSMaxRange(selected) {
            super.touchesBegan(touches, with: event)
            return
        }
        let selectedGlyphs = layoutManager.glyphRange(forCharacterRange: selected, actualCharacterRange: nil)
        let reach = layoutManager.boundingRect(forGlyphRange: selectedGlyphs, in: textContainer).insetBy(dx: -44, dy: -44)
        if reach.contains(point) {
            super.touchesBegan(touches, with: event)
            return
        }
        // A touch well away from the selection clears it. The touch is not passed up, so the same tap also
        // reaches what lies behind the text.
        selectedRange = NSRange(location: index, length: 0)
        _ = resignFirstResponder()
    }

    // MARK: Which actions (S14)

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let name = NSStringFromSelector(action)
        if ["paste:", "cut:", "delete:", "_addShortcut:"].contains(name) { return false }
        if name.localizedCaseInsensitiveContains("image") { return false }
        if action == #selector(copyMarkdownSource(_:))
            || action == #selector(copyStyledText(_:))
            || action == #selector(copyScreenshotOfBlock(_:)) {
            return true
        }
        if action == #selector(addSelectionToChatInput(_:)) { return selectedRange.length > 0 }
        return super.canPerformAction(action, withSender: sender)
    }

    // MARK: Copying (S15–S19)

    /// The text of `range` as a reader would want it pasted: tables as rows of cells, formulas as LaTeX.
    private func expandedText(of range: NSRange) -> String {
        let shown = attributedText ?? NSAttributedString()
        guard range.location != NSNotFound, NSMaxRange(range) <= shown.length else {
            return shown.string
        }
        let characters = shown.string as NSString
        var result = ""
        shown.enumerateAttribute(.attachment, in: range, options: []) { value, piece, _ in
            switch value {
            case let table as TableAttachment:
                result += table.plainText()
            case let formula as MathAttachment:
                let mark = formula.isBlock ? "$$" : "$"
                result += mark + formula.latex + mark
            default:
                result += characters.substring(with: piece)
            }
        }
        return Self.withoutSpacers(result)
    }

    /// Zero-width and hair spaces are layout helpers of the renderer, not content.
    private static func withoutSpacers(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{200B}", with: "").replacingOccurrences(of: "\u{200A}", with: "")
    }

    /// The selection, or everything when nothing is selected.
    private var rangeToCopy: NSRange {
        selectedRange.length > 0 ? selectedRange : NSRange(location: 0, length: attributedText?.length ?? 0)
    }

    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = expandedText(of: rangeToCopy)
    }

    @objc func addSelectionToChatInput(_ sender: Any?) {
        let selected = selectedRange
        guard selected.length > 0, let shown = text, let range = Range(selected, in: shown) else { return }
        let picked = Self.withoutSpacers(String(shown[range]))
        NotificationCenter.default.post(
            name: .chatInputAppendRequested, object: nil,
            userInfo: ChatInputAppendRequest.userInfo(text: picked, from: window))
        _ = resignFirstResponder()
    }

    @objc func copyMarkdownSource(_ sender: Any?) {
        // The app's own formula delimiters become the common dollar ones.
        var source = rawMarkdown
        for (from, to) in [("\\(", "$"), ("\\)", "$"), ("\\[", "$$"), ("\\]", "$$")] {
            source = source.replacingOccurrences(of: from, with: to)
        }
        UIPasteboard.general.string = source
    }

    @objc func copyStyledText(_ sender: Any?) {
        let range = rangeToCopy
        let shown = attributedText ?? NSAttributedString()
        let part = shown.attributedSubstring(from: range)
        let rtf = try? part.data(
            from: NSRange(location: 0, length: part.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        if let rtf { UIPasteboard.general.setData(rtf, forPasteboardType: "public.rtf") }
        UIPasteboard.general.string = expandedText(of: range)
    }

    @objc func copyScreenshotOfBlock(_ sender: Any?) {
        onCopyScreenshot?()
    }

    @objc func readFromStart(_ sender: Any?) {
        onReadAloud?()
    }

    @objc func readSelectedText(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        onSpeakText?(expandedText(of: selectedRange))
    }

    // MARK: The edit menu (S20)

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.remove(menu: .speech)

        func entry(_ title: String, _ symbol: String, _ action: Selector) -> UICommand {
            UICommand(title: title, image: UIImage(systemName: symbol), action: action)
        }
        let hasSelection = selectedRange.length > 0

        var block: [UICommand] = [
            entry(AppLocalized("Copy Markdown"), "text.quote", #selector(copyMarkdownSource(_:))),
            entry(AppLocalized("Copy Rich Text"), "doc.richtext", #selector(copyStyledText(_:))),
        ]
        if onCopyScreenshot != nil {
            block.append(entry(AppLocalized("Copy Screenshot"), "camera.viewfinder", #selector(copyScreenshotOfBlock(_:))))
        }
        if hasSelection, onSpeakText != nil {
            block.append(entry(AppLocalized("Read Selection"), "speaker.wave.1", #selector(readSelectedText(_:))))
        }
        if onReadAloud != nil {
            block.append(entry(AppLocalized("Read from Start"), "speaker.wave.2", #selector(readFromStart(_:))))
        }
        builder.insertSibling(UIMenu(title: "", options: .displayInline, children: block), afterMenu: .standardEdit)

        // Inserted second at the same place, so it ends up above the group just added.
        if hasSelection {
            let add = entry(AppLocalized("Add to Chat Input"), "text.insert", #selector(addSelectionToChatInput(_:)))
            builder.insertSibling(UIMenu(title: "", options: .displayInline, children: [add]), afterMenu: .standardEdit)
        }
    }
}
