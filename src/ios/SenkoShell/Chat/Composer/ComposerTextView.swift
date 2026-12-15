import SwiftUI
import UIKit

/// The composer's text view. It owns everything a bare text view needs on its
/// own (tests and the Office draft use it without the SwiftUI wrapper): its
/// look, its measured height, the hardware keys, the edit menu, paste, drop
/// and the focus gate. `PastableTextView` adds the bindings around it.
final class PastableUITextView: UITextView {
    /// The natural growth cap's floor. The chat reads it as the composer's default height.
    static let defaultMaxHeight: CGFloat = 120
    /// Tests find the placeholder by this tag.
    static let placeholderTag = 999

    /// Whether Return sends (`returnKeyBehavior` 1) or types a new line (0, the default).
    static var returnSends: Bool { UserDefaults.standard.integer(forKey: "returnKeyBehavior") == 1 }

    /// Becoming first responder is allowed only after a touch on the field or an
    /// explicit request; a responder hand-off (a panel closing above it) can't
    /// raise the keyboard. Resigning shuts it again.
    var allowsFirstResponder = false

    var onPasteImage: ((UIImage) -> Void)?
    var onPasteFile: ((URL) -> Void)?
    var onReturnKey: (() -> Void)?
    /// Offered the key first; true means it was used (an open menu moved).
    var onArrowUp: (() -> Bool)?
    var onArrowDown: (() -> Bool)?
    var onTab: (() -> Bool)?
    /// Where a long paste is written as a file. Tests point it somewhere unwritable.
    var longPasteDirectory = FileManager.default.temporaryDirectory
    /// Something that changes the flags the wrapper publishes (height, scrolling) happened outside an edit.
    var onLayoutStateChange: (() -> Void)?

    /// A pinned height (the resized composer). Nil grows with the text up to the natural cap.
    var heightOverride: CGFloat? {
        // Drag-resizing changes this every frame; SwiftUI already lays out for it.
        didSet { if oldValue != heightOverride { layoutStateChanged(relayoutAncestors: false) } }
    }

    /// Bumped on every change to what is measured: text, font, placeholder.
    private(set) var contentRevision = 0
    private var measured: (key: MeasureKey, height: CGFloat)?
    private var laidOutWidth: CGFloat = 0
    let placeholderLabel = UILabel()
    private var placeholderLineLimit = 2
    private var dropInteraction: UIDropInteraction?
    private var touchStartOffset: CGPoint = .zero
    private var touchStartPoint: CGPoint?
    private var ancestorRelayoutScheduled = false
    private var touchStartedWhileMoving = false

    /// The TextKit 1 storage this view built for itself (a container holds its layout manager weakly).
    private var ownedStorage: NSTextStorage?

    /// The characters edited since paragraphs were last aligned (a union of the storage's edited ranges).
    private var unalignedRange: NSRange?
    /// The app direction paragraphs were last aligned against; nil re-aligns the whole text (after a font change,
    /// which resets every paragraph style, or when the view's direction changes).
    private var alignedFallback: LayoutDirection?

    /// A measuring-only layout manager and container on the same text storage.
    private lazy var measuringLayout: (NSLayoutManager, NSTextContainer) = {
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byWordWrapping
        layout.addTextContainer(container)
        textStorage.addLayoutManager(layout)
        return (layout, container)
    }()

    private struct MeasureKey: Equatable {
        let width: CGFloat
        let revision: Int
    }

    // MARK: Setup

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        // TextKit 1, built here, so measuring never flips the view's layout system later.
        // The storage owns the layout manager, which owns the container: keep it alive into super.init.
        let storage = NSTextStorage()
        let container = textContainer ?? Self.makeContainer(in: storage)
        ownedStorage = textContainer == nil ? storage : nil
        super.init(frame: frame, textContainer: container)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private static func makeContainer(in storage: NSTextStorage) -> NSTextContainer {
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        return container
    }

    private func configure() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(storageDidProcessEditing(_:)),
            name: NSTextStorage.didProcessEditingNotification, object: textStorage
        )
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        textContainer.lineBreakMode = .byWordWrapping
        contentInsetAdjustmentBehavior = .never
        automaticallyAdjustsScrollIndicatorInsets = false
        // The transcript owns the status-bar tap; a second scrolls-to-top view would cancel it.
        scrollsToTop = false
        isScrollEnabled = false
        adjustsFontForContentSizeCategory = false
        textColor = UIColor(ChatColors.primaryText)
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        inputAccessoryView = UIView(frame: .zero)

        placeholderLabel.tag = Self.placeholderTag
        placeholderLabel.textColor = UIColor(SenkoColor.secondary)
        placeholderLabel.numberOfLines = placeholderLineLimit
        placeholderLabel.isAccessibilityElement = false
        placeholderLabel.isUserInteractionEnabled = false
        addSubview(placeholderLabel)

        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultHigh, for: .vertical)
        applyFont(size: 16.5)
    }

    // MARK: Font and text

    private var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        return style
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        // style: exception (Chat content: composer text)
        [.font: font ?? UIFont.systemFont(ofSize: 16.5),
         .foregroundColor: textColor ?? UIColor(ChatColors.primaryText),
         .paragraphStyle: paragraphStyle]
    }

    /// Sets the field's font and re-applies it to the text and the placeholder.
    func applyFont(size: CGFloat) {
        // style: exception (Chat content: composer text)
        let newFont = UIFont.systemFont(ofSize: size)
        font = newFont
        placeholderLabel.font = newFont
        let attributes = textAttributes
        typingAttributes = attributes
        alignedFallback = nil // the font's paragraph style replaces every paragraph's
        if textStorage.length > 0 {
            textStorage.beginEditing()
            textStorage.addAttributes(attributes, range: NSRange(location: 0, length: textStorage.length))
            textStorage.endEditing()
        }
        contentChanged()
        layoutStateChanged()
    }

    /// Replaces the text from outside (the binding). An input-method composition
    /// is cancelled, not committed, so its letters can't come back after a clear.
    func replaceText(with value: String) {
        if markedTextRange != nil {
            setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
            unmarkText()
        }
        if value.isEmpty {
            text = ""
            selectedRange = NSRange(location: 0, length: 0)
        } else {
            // The paragraph style rides along, so long tokens (pasted URLs) still wrap.
            attributedText = NSAttributedString(string: value, attributes: textAttributes)
        }
        typingAttributes = textAttributes
        contentChanged()
        refreshScrollState()
        invalidateIntrinsicContentSize()
    }

    /// After an edit typed or pasted into the field.
    func editedByUser() {
        contentChanged()
        refreshScrollState()
        invalidateIntrinsicContentSize()
    }

    private func contentChanged() {
        contentRevision &+= 1
        measured = nil
        placeholderLabel.isHidden = !text.isEmpty
        alignParagraphsToContent()
    }

    /// Each paragraph aligns and reads by its own text, as the sent bubble will: Arabic to the right, English to the
    /// left, in either app direction. The placeholder and an empty field follow the app. Skipped
    /// while an input method composes, which owns the marked range; the commit is an edit and runs it again.
    /// Only the paragraphs the edits since the last pass touched are aligned (`alignParagraphsToContent(in:)`), so a
    /// keystroke after a long paste doesn't walk the whole text.
    private func alignParagraphsToContent() {
        guard markedTextRange == nil else { return }
        let app = LayoutDirection(effectiveUserInterfaceLayoutDirection)
        let length = textStorage.length
        let range = alignedFallback == app ? unalignedRange : NSRange(location: 0, length: length)
        unalignedRange = nil
        alignedFallback = app
        if length > 0, let range {
            textStorage.beginEditing()
            textStorage.alignParagraphsToContent(in: range, otherwise: app)
            textStorage.endEditing()
        }
        // What is typed next, and the caret on an empty line (after Return, or once the text is deleted), takes the
        // caret's paragraph direction: an empty line continues the paragraph above; an empty field matches the
        // placeholder (the app direction).
        let direction = textStorage.paragraphDirection(at: selectedRange.location, otherwise: app)
        var typing = typingAttributes
        typing[.paragraphStyle] = NSParagraphStyle.style(typing[.paragraphStyle] as? NSParagraphStyle, readingIn: direction)
        typingAttributes = typing
    }

    /// Records where characters changed (typing, paste, a replacement); attribute-only edits, including the
    /// alignment's own, don't need aligning.
    @objc private func storageDidProcessEditing(_ notification: Notification) {
        guard textStorage.editedMask.contains(.editedCharacters) else { return }
        let edited = textStorage.editedRange
        guard edited.location != NSNotFound else { return }
        unalignedRange = unalignedRange.map { NSUnionRange($0, edited) } ?? edited
    }

    func setPlaceholder(_ value: String, lines: Int) {
        let lines = max(1, lines)
        guard placeholderLabel.text != value || placeholderLineLimit != lines else { return }
        placeholderLabel.text = value
        placeholderLineLimit = lines
        placeholderLabel.numberOfLines = lines
        // With one line it names the field itself; wrapped, the caller names the field.
        placeholderLabel.isAccessibilityElement = lines == 1
        contentChanged()
        setNeedsLayout()
        layoutStateChanged()
    }

    override var isEditable: Bool {
        didSet { removeSystemTextDrop() }
    }

    // MARK: Height

    // style: exception (Chat content: composer text)
    var lineHeight: CGFloat { ceil((font ?? UIFont.systemFont(ofSize: 16.5)).lineHeight) }

    /// The natural growth cap, or the pinned height.
    var maxHeight: CGFloat {
        heightOverride ?? max(Self.defaultMaxHeight, lineHeight * 2)
    }

    /// The width to measure at for a SwiftUI proposal: the proposal, else this
    /// field's own width, else its own window's (never another window's).
    func measuringWidth(for proposed: CGFloat?) -> CGFloat {
        if let proposed, proposed.isFinite { return max(0, proposed) }
        if bounds.width > 0 { return bounds.width }
        if let window { return WindowMetrics.bounds(of: window).width }
        return 0
    }

    /// The laid-out text's height at `width`; an empty field is one line, or the
    /// wrapped placeholder when it may wrap.
    func contentHeight(forWidth width: CGFloat) -> CGFloat {
        let key = MeasureKey(width: (width * 2).rounded() / 2, revision: contentRevision)
        if let measured, measured.key == key { return measured.height }
        let height: CGFloat
        if text.isEmpty {
            var empty = lineHeight
            if placeholderLineLimit != 1, let placeholder = placeholderLabel.text, !placeholder.isEmpty {
                let fit = placeholderLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                empty = max(empty, ceil(fit.height))
            }
            height = empty
        } else {
            // Typeset in a second layout manager on the same storage, unbounded and at the
            // asked width. The visible container is never resized here: UIKit sizes it to
            // the bounds while scrolling is off, and fighting that made a resize loop.
            let (layout, container) = measuringLayout
            if abs(container.size.width - width) > 0.5 {
                container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            }
            layout.ensureLayout(for: container)
            // A trailing newline lays out as TextKit's extra line fragment, outside the used rect.
            var bottom = layout.usedRect(for: container).maxY
            if layout.extraLineFragmentTextContainer === container {
                bottom = max(bottom, layout.extraLineFragmentRect.maxY)
            }
            height = max(lineHeight, ceil(bottom))
        }
        measured = (key, height)
        return height
    }

    /// The height the field asks for at `width`. A zero width (a keyboard
    /// animation pass) reports one line instead of inflating.
    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        if let heightOverride { return heightOverride }
        guard width > 0 else { return lineHeight }
        return min(contentHeight(forWidth: width), maxHeight)
    }

    /// Whether the text is taller than the cap, measured now.
    var measuresScrollable: Bool {
        let width = measuringWidth(for: nil)
        guard width > 0 else { return false }
        return contentHeight(forWidth: width) > maxHeight + 0.5
    }

    /// Scrolling follows the measurement in the same turn as the change that caused it.
    func refreshScrollState() {
        let scrollable = measuresScrollable
        if isScrollEnabled != scrollable { isScrollEnabled = scrollable }
        if scrollable {
            let width = measuringWidth(for: nil)
            let needed = contentHeight(forWidth: width)
            if contentSize.height + 0.5 < needed { contentSize = CGSize(width: width, height: needed) }
        } else if contentOffset != .zero {
            contentOffset = .zero
        }
    }

    /// True when not scrollable, when the content fits, or within 2 pt of the end (overscroll counts).
    var isAtScrollBottom: Bool {
        guard isScrollEnabled else { return true }
        let inset = adjustedContentInset
        let visible = bounds.height - inset.top - inset.bottom
        if contentSize.height - visible <= 0.5 { return true }
        let end = contentSize.height - bounds.height + inset.bottom
        return contentOffset.y >= end - 2
    }

    /// Re-measures after something other than an edit (focus loss, font, pin).
    func layoutStateChanged(relayoutAncestors: Bool = true) {
        measured = nil
        refreshScrollState()
        invalidateIntrinsicContentSize()
        if relayoutAncestors { scheduleAncestorRelayout() }
        onLayoutStateChange?()
    }

    /// SwiftUI can drop an invalidation made while it is updating: ask again once
    /// it's done, and have the hosting views lay out so the new height is
    /// measured. At most once per main-queue turn.
    private func scheduleAncestorRelayout() {
        guard !ancestorRelayoutScheduled else { return }
        ancestorRelayoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.ancestorRelayoutScheduled = false
            self.invalidateIntrinsicContentSize()
            var ancestor = self.superview
            while let view = ancestor {
                view.setNeedsLayout()
                ancestor = view.superview
            }
        }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: preferredHeight(forWidth: measuringWidth(for: nil)))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(0, bounds.width - textContainerInset.left - textContainerInset.right)
        let fit = placeholderLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        placeholderLabel.preferredMaxLayoutWidth = width
        // The placeholder sits where typing starts, the app's start edge. `.natural` would follow the placeholder's own
        // words, so an untranslated English hint sat on the left of a right-to-left composer (RTL tour, 2026-11-09).
        placeholderLabel.textAlignment = NSParagraphStyle.style(nil, readingIn: LayoutDirection(effectiveUserInterfaceLayoutDirection)).alignment
        placeholderLabel.frame = CGRect(x: textContainerInset.left, y: textContainerInset.top,
                                        width: width, height: ceil(fit.height))
        if abs(bounds.width - laidOutWidth) > 0.5 {
            laidOutWidth = bounds.width
            measured = nil
            refreshScrollState()
            onLayoutStateChange?()
        }
    }

    // MARK: Focus gate

    override func becomeFirstResponder() -> Bool {
        guard allowsFirstResponder else { return false }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { allowsFirstResponder = false }
        return resigned
    }

    /// A real touch opens the gate at hit-test time, so it works even when a
    /// scrollable field delays its touches.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit != nil, event?.type == .touches, isEditable { allowsFirstResponder = true }
        return hit
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchStartOffset = contentOffset
        touchStartPoint = touches.first?.location(in: window)
        touchStartedWhileMoving = isDecelerating || isDragging
        super.touchesBegan(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        let point = touches.first?.location(in: self)
        let scrolled = touchStartedWhileMoving || isDecelerating || isDragging
            || abs(contentOffset.y - touchStartOffset.y) > 1
        let isTap = Self.isTap(from: touchStartPoint, to: touches.first?.location(in: window), scrolled: scrolled)
        touchStartPoint = nil
        // A drag (swipe-to-send, a scroll) never focuses: only a tap that stayed put.
        DispatchQueue.main.async { [weak self] in self?.finishTap(at: point, scrolled: !isTap) }
    }

    /// A touch counts as a tap when nothing scrolled and the finger moved at most 10 pt.
    static func isTap(from start: CGPoint?, to end: CGPoint?, scrolled: Bool) -> Bool {
        guard !scrolled, let start, let end else { return false }
        return hypot(end.x - start.x, end.y - start.y) <= 10
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchStartPoint = nil
        super.touchesCancelled(touches, with: event)
        DispatchQueue.main.async { [weak self] in self?.closeGateIfUnfocused() }
    }

    /// A tap UIKit's own tap-to-focus refused (long scrollable drafts) still
    /// focuses, with the caret where the finger was.
    private func finishTap(at point: CGPoint?, scrolled: Bool) {
        guard window != nil, !isFirstResponder else { return }
        if !scrolled, isEditable, let point {
            allowsFirstResponder = true
            if becomeFirstResponder(), let position = closestPosition(to: point) {
                selectedTextRange = textRange(from: position, to: position)
            }
        }
        closeGateIfUnfocused()
    }

    /// VoiceOver and Voice Control activate the field without a touch.
    override func accessibilityActivate() -> Bool {
        guard isEditable, window != nil else { return super.accessibilityActivate() }
        allowsFirstResponder = true
        if isFirstResponder || becomeFirstResponder() { return true }
        closeGateIfUnfocused()
        return super.accessibilityActivate()
    }

    /// Full Keyboard Access moves focus to the field before it starts editing.
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if context.nextFocusedItem === self, isEditable {
            allowsFirstResponder = true
        } else if context.previouslyFocusedItem === self {
            closeGateIfUnfocused()
        }
    }

    private func closeGateIfUnfocused() {
        if !isFirstResponder { allowsFirstResponder = false }
    }

    /// The nearest view controller, and whether it or an ancestor is presenting a sheet or cover.
    var hostingController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }

    var isCoveredByModal: Bool {
        var controller = hostingController
        while let current = controller {
            if current.presentedViewController != nil { return true }
            controller = current.parent
        }
        return false
    }

    // MARK: Hardware keys

    private lazy var commands: [UIKeyCommand] = {
        let list = [
            UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(returnKeyPressed)),
            UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(shiftReturnPressed)),
            UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(upArrowPressed)),
            UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(downArrowPressed)),
            UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(tabPressed)),
        ]
        list.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return list
    }()

    /// All five, except during an input-method composition: arrows and Tab then
    /// belong to the input method (candidate selection), so only the Return pair stays.
    override var keyCommands: [UIKeyCommand]? {
        markedTextRange == nil ? commands : Array(commands.prefix(2))
    }

    // The key handlers take no sender: callers invoke them with `perform(_:)` too,
    // and a declared sender would then be read from an unset register.

    /// Return always goes to the caller, which decides whether there is
    /// anything to send. During a composition it confirms the composition instead.
    @objc func returnKeyPressed() {
        if markedTextRange != nil {
            unmarkText()
            return
        }
        onReturnKey?()
    }

    @objc func shiftReturnPressed() {
        insertText("\n")
    }

    @objc func upArrowPressed() {
        guard markedTextRange == nil else { return }
        if onArrowUp?() == true { return }
        moveCaret(.up)
    }

    @objc func downArrowPressed() {
        guard markedTextRange == nil else { return }
        if onArrowDown?() == true { return }
        moveCaret(.down)
    }

    @objc func tabPressed() {
        guard markedTextRange == nil else { return }
        if onTab?() == true { return }
        insertText("\t")
    }

    private func moveCaret(_ direction: UITextLayoutDirection) {
        guard let range = selectedTextRange else { return }
        let origin = direction == .up ? range.start : range.end
        let fallback = direction == .up ? beginningOfDocument : endOfDocument
        let target = position(from: origin, in: direction, offset: 1) ?? fallback
        selectedTextRange = textRange(from: target, to: target)
    }

    // MARK: Edit menu

    /// The edit-menu item that types a new line when Return sends. Replaces any selection.
    @objc func insertLineBreakFromMenu(_ sender: Any?) {
        insertText("\n")
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(insertLineBreakFromMenu(_:)) { return isEditable && Self.returnSends }
        if action == #selector(paste(_:)) { return isEditable && ComposerPasteboard.hasSomethingToPaste }
        return super.canPerformAction(action, withSender: sender)
    }

    /// The suggested menu, plus a new-line item after the standard edit group when Return sends.
    func editMenu(suggested: [UIMenuElement]) -> UIMenu? {
        guard isEditable, Self.returnSends else { return nil }
        let item = UIAction(title: AppLocalized("New line"), image: UIImage(systemName: "return")) { [weak self] _ in
            self?.insertLineBreakFromMenu(nil)
        }
        let group = UIMenu(options: .displayInline, children: [item])
        var elements = suggested
        if let index = elements.firstIndex(where: { ($0 as? UIMenu)?.identifier == .standardEdit }) {
            elements.insert(group, at: index + 1)
        } else {
            elements.append(group)
        }
        return UIMenu(children: elements)
    }

    // MARK: Drop

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        removeSystemTextDrop()
        if dropInteraction == nil {
            let interaction = UIDropInteraction(delegate: self)
            addInteraction(interaction)
            dropInteraction = interaction
        }
    }

    /// The field's own drop replaces UIKit's text drop, which can't take files.
    private func removeSystemTextDrop() {
        if let system = textDropInteraction { removeInteraction(system) }
    }
}
