import UIKit

/// A table cell without links. A label is much cheaper than a text view, and a table has many cells, so text
/// selection is made on demand: a long press, a double tap or a secondary click puts a `TableCellTextView` over
/// the label with all text selected and the edit menu open. When that view gives up focus the label is back.
final class TableCellLabel: UILabel, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
    /// The text the selectable view shows. The label never changes it. When nil, the label's own text is used.
    var selectableAttributedText: NSAttributedString?
    var copyTableAction: (() -> Void)?
    var copyTableImageAction: (() -> Void)?

    /// What the label shows: the text it was given, without the square background behind inline code. The label
    /// draws a rounded patch there itself.
    private var shownText: NSAttributedString?
    /// The selectable view standing in for the label, while there is one.
    private var standIn: TableCellTextView?
    /// On the window while the stand-in is up: a tap anywhere ends the selection.
    private var tapOutside: UITapGestureRecognizer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = true

        // The label's own recognisers have no delegate: a press on a cell must not be recognised together with
        // the gestures of the message text around it. The label is delegate of the window tap only.
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.4
        addGestureRecognizer(press)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)

        // Only used to hear about a secondary click; no context menu is ever shown.
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TableCellLabel is built in code") }

    isolated deinit {
        removeTapOutside()
        standIn?.onResignFirstResponder = nil
        standIn?.removeFromSuperview()
    }

    // MARK: Text

    override var attributedText: NSAttributedString? {
        get { shownText }
        set {
            shownText = newValue.map(Self.withoutCodeBackground)
            super.attributedText = shownText
        }
    }

    private static func withoutCodeBackground(_ text: NSAttributedString) -> NSAttributedString {
        let ranges = codeRanges(in: text)
        guard !ranges.isEmpty else { return text }
        let stripped = NSMutableAttributedString(attributedString: text)
        for range in ranges { stripped.removeAttribute(.backgroundColor, range: range) }
        return stripped
    }

    private static func codeRanges(in text: NSAttributedString) -> [NSRange] {
        var ranges: [NSRange] = []
        text.enumerateAttribute(.inlineCodeBackground, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil { ranges.append(range) }
        }
        return ranges
    }

    override func drawText(in rect: CGRect) {
        fillCodePatches()
        super.drawText(in: rect)
    }

    /// Fills a rounded patch behind every piece of inline code, one per line the code runs over.
    private func fillCodePatches() {
        guard let shownText, shownText.length > 0 else { return }
        let ranges = Self.codeRanges(in: shownText)
        guard !ranges.isEmpty, let context = UIGraphicsGetCurrentContext() else { return }

        // Lay the text out the way the label does, to learn where the code is.
        let storage = NSTextStorage(attributedString: shownText)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = numberOfLines
        container.lineBreakMode = lineBreakMode
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        // A label centres text that is shorter than itself.
        let textHeight = layout.usedRect(for: container).height
        let down = max(0, (bounds.height - textHeight) / 2)

        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(senkoInlineCodeBackgroundColor.resolvedColor(with: traitCollection).cgColor)
        let nothingSelected = NSRange(location: NSNotFound, length: 0)
        for range in ranges {
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: nothingSelected, in: container) { piece, _ in
                let patch = piece.offsetBy(dx: 0, dy: down).insetBy(dx: -1, dy: -0.5)
                guard patch.width > 2 else { return }
                // style: exception (Markdown and code: inline code in a table cell)
                context.addPath(UIBezierPath(roundedRect: patch, cornerRadius: 5).cgPath)
                context.fillPath()
            }
        }
    }

    // MARK: Becoming selectable

    @objc private func pressed(_ press: UILongPressGestureRecognizer) {
        if press.state == .began { showStandIn() }
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        if tap.state == .ended { showStandIn() }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        showStandIn()
        return nil
    }

    private func showStandIn() {
        guard standIn == nil, let parent = superview else { return }
        // Room above and below for the selection handles, with the text staying exactly where the label has it.
        let handleRoom: CGFloat = 12
        let view = TableCellTextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = UIEdgeInsets(top: handleRoom, left: 0, bottom: handleRoom, right: 0)
        view.attributedText = selectableAttributedText ?? attributedText
        view.frame = frame.insetBy(dx: 0, dy: -handleRoom)
        view.copyTableAction = copyTableAction
        view.copyTableImageAction = copyTableImageAction
        view.onResignFirstResponder = { [weak self] in self?.hideStandIn() }
        isHidden = true
        parent.addSubview(view)
        standIn = view

        UIMenuController.shared.menuItems = [
            UIMenuItem(title: AppLocalized("Add to Chat Input"), action: #selector(TableCellTextView.addSelectionToChatInput(_:))),
            UIMenuItem(title: AppLocalized("Copy Table"), action: #selector(TableCellTextView.copyTable)),
            UIMenuItem(title: AppLocalized("Copy Table Image"), action: #selector(TableCellTextView.copyTableImage)),
        ]

        // Focus and selection wait for the view to be in place.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let view else { return }
            view.becomeFirstResponder()
            view.selectedRange = NSRange(location: 0, length: view.textStorage.length)
            UIMenuController.shared.showMenu(from: view, rect: view.bounds)
            // Not at once, or the touch that opened the selection would end it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak view] in
                guard let self, let view else { return }
                self.watchForTapOutside(of: view)
            }
        }
    }

    private func watchForTapOutside(of view: TableCellTextView) {
        guard standIn === view, tapOutside == nil, let window = view.window else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedOutside))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        tapOutside = tap
    }

    @objc private func tappedOutside() {
        _ = standIn?.resignFirstResponder()
    }

    private func removeTapOutside() {
        guard let tap = tapOutside else { return }
        tap.view?.removeGestureRecognizer(tap)
        tapOutside = nil
    }

    private func hideStandIn() {
        guard let view = standIn else { return }
        removeTapOutside()
        standIn = nil
        view.onResignFirstResponder = nil
        view.removeFromSuperview()
        isHidden = false
        UIMenuController.shared.menuItems = nil
    }

    // MARK: Gestures

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // A tap on an item of the edit menu must reach the menu, not end the selection under it.
        if gestureRecognizer === tapOutside { return !UIMenuController.shared.isMenuVisible }
        return true
    }
}
