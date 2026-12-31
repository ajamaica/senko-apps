import UIKit

/// The code editor's text view. It holds no document: it draws the lines `CodeLineCache` has (laid out by
/// `NSTextLayoutManager` over `CodeTextContentManager`, only those on screen), and every committed keystroke goes to
/// `onCommand`, which runs it in the engine synchronously and answers with `engineChanged`. Lines never wrap; line n
/// sits at `n * lineHeight`, so the view knows the document's height without laying it out.
///
/// It adopts `UITextInput` itself (positions are `CodeTextPosition {line, col}`, UTF-16 columns). IME marked text stays
/// here, drawn over the caret line, until `unmarkText` or `insertText` commits it, or a tap elsewhere in the text
/// commits it as a text field does; losing focus, a tab switch, a new cache or a host command drops it, so it never
/// reaches the engine or the disk half-converted. `inputDelegate` hears only of changes the keyboard didn't make
/// itself (bar keys, shortcuts, undo, find, paste, a reload), never of its own typing. The caret, selection highlight and
/// handles come from `UITextSelectionDisplayInteraction`, the menu from `UIEditMenuInteraction`; secondary carets (from
/// SelectNextMatch or ⌥-click) are drawn here. Undo and redo are the engine's (`EngineUndoManager`). Android twin:
/// code/ui/CodeEditor.kt.
final class CodeTextView: UIScrollView, UITextInput, UIGestureRecognizerDelegate, UITextSelectionDisplayInteractionDelegate {
    // MARK: What the host sets

    /// The active buffer's lines; a new one drops marked text and redraws.
    var cache: CodeLineCache? {
        didSet {
            discardMarkedText()
            content.cache = cache
            widest = 0
            documentChanged()
        }
    }

    /// The engine's selections, the primary first. Touch keeps one caret.
    var selections: [CodeSel] = [CodeSel(caret: CodePos(line: 0, col: 0))] {
        didSet { selectionChanged() }
    }

    /// Read-only and binary buffers: no typing; moving and copying still work.
    var readOnly = false {
        didSet { if readOnly != oldValue { keyboardBar?.refresh() } }
    }
    /// Runs a committed command in the engine, then calls `engineChanged`.
    var onCommand: (CodeEditorCommand) -> Void = { _ in }
    /// Engine undo (false) and redo (true); true when something was undone.
    var onHistory: (_ redo: Bool) -> Bool = { _ in false }
    /// Whether engine undo/redo has anything to do.
    var canHistory: (_ redo: Bool) -> Bool = { _ in false }
    /// After every selection change (the status line's caret).
    var onSelectionChange: ([CodeSel]) -> Void = { _ in }
    /// The session's scope names, which spans index.
    var scopes: () -> [String] = { [] } {
        didSet { content.scopes = scopes }
    }
    /// The shortcuts' and the keyboard bar's commands (`CodeCommands.connect`).
    weak var commandHost: CodeCommands?
    /// The keyboard bar, above the software keyboard (`inputAccessoryView`).
    var keyboardBar: CodeKeyboardBar?
    /// In-file find's matches (engine positions, in order), drawn in ember under the text; `findCurrent` stronger.
    var findMatches: [CodeFindMatch] = [] {
        didSet { canvas.setNeedsDisplay() }
    }
    var findCurrent: Int? {
        didSet { canvas.setNeedsDisplay() }
    }
    /// Lines Senko's waiting changes apply to: outlined in ember (`CodePendingSuggestionBar` holds the choice).
    var pendingLines: [Range<Int>] = [] {
        didSet { if pendingLines != oldValue { canvas.setNeedsDisplay() } }
    }
    /// The active file's diagnostics (engine positions, in text order): wavy underlines (dotted for hints) and a dot in
    /// the gutter, coloured by severity; an edited one (`stale`) at half strength.
    var diagnosticMarks: [CodeDiagnosticMark] = [] {
        didSet {
            guard diagnosticMarks != oldValue else { return }
            // The furthest line reached by any mark up to each index (marks are in start order): finds the marks that
            // overlap the screen, long ones that start earlier included.
            var reach: UInt32 = 0
            diagnosticReach = diagnosticMarks.map { reach = max(reach, $0.end.line); return reach }
            canvas.setNeedsDisplay()
        }
    }
    var diagnosticReach: [UInt32] = []
    /// A pointer (iPad) rested on the text for `pointerRest` at a position (`true`), or moved on or left (`false`, the
    /// position under it or nil): the Info card for a resting pointer.
    var onPointer: ((CodePos?, _ rested: Bool) -> Void)?
    var pointerRestWork: DispatchWorkItem?
    static let pointerRest: TimeInterval = 0.5
    /// False while a hardware keyboard is attached (`OfficeHardwareKeyboard`): the bar goes away. The input views
    /// reload only on a change, so the selection and marked text stay. The reload waits for the next main-queue turn:
    /// the setter runs inside SwiftUI's `updateUIView`, and a reload there resizes the keyboard's tracking area, which
    /// asks the hosting view to render while its graph is still updating (an AttributeGraph cycle that never ends).
    var showsKeyboardBar = true {
        didSet {
            guard showsKeyboardBar != oldValue, isFirstResponder, !keyboardBarReloadQueued else { return }
            keyboardBarReloadQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                keyboardBarReloadQueued = false
                if isFirstResponder { reloadInputViews() }
            }
        }
    }
    private var keyboardBarReloadQueued = false

    // MARK: Layout

    let content: CodeTextContentManager
    let layoutManager = NSTextLayoutManager()
    let container = NSTextContainer(size: CGSize(width: 1_000_000, height: 0))
    let canvas = CodeCanvas()
    let palette = CodeSyntaxPalette.shared

    private(set) var font: UIFont
    var lineNumberFont: UIFont
    private(set) var lineHeight: CGFloat = 20
    var charWidth: CGFloat = 8
    let topInset: CGFloat = 6
    let bottomInset: CGFloat = 24
    var gutterWidth: CGFloat = 40
    /// The lightbulb's lane before the line numbers, while a server serves the file (`CodeTextViewLightbulb.swift`).
    var showsLightbulbLane = false {
        didSet {
            if showsLightbulbLane != oldValue { updateGeometry(); setNeedsLayout(); canvas.setNeedsDisplay(); updateLightbulbAccessibility() }
        }
    }
    /// The line (0-based) whose code actions the lightbulb offers; nil: none.
    var lightbulbLine: Int? {
        didSet { if lightbulbLine != oldValue { setNeedsLayout(); updateLightbulbAccessibility() } }
    }
    /// The lightbulb was tapped.
    var onLightbulb: (() -> Void)?
    var lightbulbButtonStorage: UIButton?
    /// The lane's width now (0 without it): the line numbers start after it.
    var gutterLead: CGFloat { showsLightbulbLane ? Self.lightbulbLane : 0 }
    /// The widest line laid out so far (the document's width grows as wider lines come into view).
    var widest: CGFloat = 0
    var styleRefresh: Task<Void, Never>?

    var displayInteraction: UITextSelectionDisplayInteraction!
    var editMenu: UIEditMenuInteraction!
    lazy var engineUndo = EngineUndoManager(
        enabled: { [weak self] name in self?.canHistory(name == "edit.redo") ?? false },
        perform: { [weak self] name in self?.history(redo: name == "edit.redo") ?? false })

    // MARK: Marked text

    /// Where marked text sits (engine coordinates) and which part of it IME has selected.
    var markedAt: CodePos?
    var markedText = ""
    var markedSelection = NSRange(location: 0, length: 0)

    /// Where the caret was when the keyboard selected the one character before it, on its way to `deleteBackward`
    /// (engine coordinates); nil a turn later, or once anything else moves the selection.
    var keyboardBackspaceCaret: CodePos?

    /// The pinch zoom (`CodeEditorFont`), saved per device when a pinch ends.
    private(set) var fontZoom = CodeEditorFont.savedZoom()
    /// The size a pinch started from.
    var pinchStart: CGFloat?

    override init(frame: CGRect) {
        let size = CodeEditorFont.pointSize(scaledBase: CodeEditorFont.scaledBase(for: nil), zoom: CodeEditorFont.savedZoom())
        // style: exception (Markdown and code: the editor's code face at the person's zoom)
        font = .monospacedSystemFont(ofSize: size, weight: .regular)
        // style: exception (Markdown and code: the editor's gutter numbers beside the code)
        lineNumberFont = .monospacedDigitSystemFont(ofSize: size * 11 / 13, weight: .regular)
        content = CodeTextContentManager(font: font)
        super.init(frame: frame)
        content.addTextLayoutManager(layoutManager)
        content.primaryTextLayoutManager = layoutManager
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        measureFont()

        backgroundColor = palette.background
        // No top scroll edge effect: on Duo's outer display (no status bar over it) its soft band showed as a lighter
        // line across the top, over the bar's paper.
        topEdgeEffect.isHidden = true
        alwaysBounceVertical = true
        showsHorizontalScrollIndicator = true
        keyboardDismissMode = .interactive
        canvas.host = self
        canvas.isOpaque = true
        canvas.isUserInteractionEnabled = false
        canvas.contentMode = .redraw
        addSubview(canvas)

        displayInteraction = UITextSelectionDisplayInteraction(textInput: self, delegate: self)
        addInteraction(displayInteraction)
        // The delegate adds Ask Senko to the system's items while text is selected.
        editMenu = UIEditMenuInteraction(delegate: self)
        addInteraction(editMenu)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        let handles = UIPanGestureRecognizer(target: self, action: #selector(draggedHandle(_:)))
        handles.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        // A pointer resting on the text shows the Info card there (iPad with a trackpad or mouse).
        let pointer = UIHoverGestureRecognizer(target: self, action: #selector(pointerMoved(_:)))
        [tap, doubleTap, press, handles, pinch, pointer].forEach(addGestureRecognizer)
        handleDrag = handles

        // VoiceOver reads it as a text view: its value is the caret's line, the Lines rotor moves by line, and typing
        // goes through the keyboard (no direct touch).
        // Code reads left to right in every interface direction (the gutter on the left, columns from the left).
        semanticContentAttribute = .forceLeftToRight
        isAccessibilityElement = true
        accessibilityIdentifier = "code.editor.text"
        accessibilityTraits = []
        accessibilityCustomRotors = [linesRotor()]
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: CodeTextView, _) in view.fontChanged() }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, SenkoThemeTrait.self]) { (view: CodeTextView, _) in view.documentChanged() }
    }

    required init?(coder: NSCoder) { fatalError("not used from a coder") }

    var handleDrag: UIPanGestureRecognizer!

    func measureFont() {
        charWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        lineHeight = ceil(font.lineHeight * 1.45)
    }

    /// Dynamic Type or the zoom changed: the editor's font is set again. Marked text stays marked (it is drawn with the
    /// new font and still never sent); the selection and the engine are untouched.
    func fontChanged() {
        apply(size: CodeEditorFont.pointSize(scaledBase: CodeEditorFont.scaledBase(for: traitCollection), zoom: fontZoom))
    }

    func apply(size: CGFloat) {
        guard size != font.pointSize else { return }
        // style: exception (Markdown and code: the editor's code face at the person's zoom)
        font = .monospacedSystemFont(ofSize: size, weight: .regular)
        // style: exception (Markdown and code: the editor's gutter numbers beside the code)
        lineNumberFont = .monospacedDigitSystemFont(ofSize: size * 11 / 13, weight: .regular)
        measureFont()
        content.font = font
        widest = 0
        documentChanged()
    }

    /// Sets the editor's size as a pinch does (12 to 28 pt), and with `save` keeps the zoom for this device.
    func setFontSize(_ size: CGFloat, save: Bool) {
        let scaled = CodeEditorFont.scaledBase(for: traitCollection)
        fontZoom = CodeEditorFont.zoom(for: size, scaledBase: scaled)
        apply(size: CodeEditorFont.pointSize(scaledBase: scaled, zoom: fontZoom))
        if save { CodeEditorFont.save(zoom: fontZoom) }
    }

    @objc func pinched(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began: pinchStart = font.pointSize
        case .changed: if let start = pinchStart { setFontSize(start * gesture.scale, save: false) }
        case .ended:
            if let start = pinchStart { setFontSize(start * gesture.scale, save: true) }
            pinchStart = nil
        default: pinchStart = nil
        }
    }

    // MARK: Host calls

    /// The engine ran a command: its new selections, and the lines it changed (already applied to the cache).
    func engineChanged(selections: [CodeSel], changed: CodeLineChange?) {
        if changed != nil { content.reload() }
        self.selections = selections
        if changed != nil {
            updateGeometry()
            scheduleStyleRefresh()
        }
        scrollCaretIntoView()
        canvas.setNeedsDisplay()
    }

    /// The whole text may have changed (undo, redo, a reload): forget the drawn lines.
    func documentChanged() {
        content.reload()
        clampSelections()
        updateGeometry()
        setNeedsLayout()
        canvas.setNeedsDisplay()
        displayInteraction?.setNeedsSelectionUpdate()
    }

    /// Scrolls so that `line` is the first visible one.
    func scroll(toLine line: UInt32) {
        layoutIfNeeded()
        let y = min(topInset + CGFloat(line) * lineHeight, max(0, contentSize.height - bounds.height + adjustedContentInset.bottom))
        contentOffset = CGPoint(x: contentOffset.x, y: max(-adjustedContentInset.top, y))
    }

    /// The first line on screen (saved with the tab).
    var firstVisibleLine: UInt32 { visibleLines.map { UInt32($0.lowerBound) } ?? 0 }

    /// The text TextKit laid out for `line`, without its line break (what is drawn).
    func displayedText(line: Int) -> String? {
        guard let paragraph = fragment(line)?.textElement as? NSTextParagraph else { return nil }
        let text = paragraph.attributedString.string
        return text.hasSuffix("\n") ? String(text.dropLast()) : text
    }

    // MARK: Geometry

    var lineCount: Int { content.lineCount }
    var textLeft: CGFloat { gutterWidth + 10 }

    func updateGeometry() {
        let digits = max(3, String(lineCount).count)
        gutterWidth = gutterLead + CGFloat(digits) * ("0" as NSString).size(withAttributes: [.font: lineNumberFont]).width + 20
        let height = topInset + CGFloat(lineCount) * lineHeight + bottomInset
        let width = max(bounds.width, textLeft + widest + 40)
        let size = CGSize(width: width, height: height)
        if contentSize != size { contentSize = size }
    }

    var visibleLines: Range<Int>? {
        guard bounds.height > 0, lineCount > 0 else { return nil }
        let first = max(0, Int(floor((bounds.minY - topInset) / lineHeight)))
        let last = min(lineCount, Int(ceil((bounds.maxY - topInset) / lineHeight)) + 1)
        return first < last ? first..<last : nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas.frame = bounds
        if let visible = visibleLines {
            content.cache?.prefetch(UInt32(visible.lowerBound)...UInt32(visible.upperBound - 1))
            pumpStyles()
            var wider = widest
            for line in visible {
                if let frame = fragment(line)?.layoutFragmentFrame { wider = max(wider, frame.width) }
            }
            if wider > widest { widest = wider }
        }
        updateGeometry()
        layoutLightbulb()
        canvas.setNeedsDisplay()
        displayInteraction?.setNeedsSelectionUpdate()
    }

    /// The laid-out fragment of `line` (TextKit lays it out on first use).
    func fragment(_ line: Int) -> NSTextLayoutFragment? {
        guard line >= 0, line < lineCount else { return nil }
        var found: NSTextLayoutFragment?
        layoutManager.enumerateTextLayoutFragments(from: CodeTextLocation(line: line, col: 0), options: [.ensuresLayout]) {
            if let start = $0.rangeInElement.location as? CodeTextLocation, start.line == line { found = $0 }
            return false
        }
        return found
    }

    func y(ofLine line: Int) -> CGFloat { topInset + CGFloat(line) * lineHeight }

    /// The x (view coordinates) of drawn column `col` on `line`.
    func x(line: Int, col: Int) -> CGFloat {
        guard let fragment = fragment(line), let row = fragment.textLineFragments.first else {
            return textLeft + CGFloat(col) * charWidth
        }
        let index = min(max(0, col), row.characterRange.upperBound)
        return textLeft + fragment.layoutFragmentFrame.minX + row.typographicBounds.minX + row.locationForCharacter(at: index).x
    }

    /// The drawn column nearest `x` on `line`, on a character boundary.
    func column(line: Int, x: CGFloat) -> Int {
        let length = content.displayedLength(line)
        guard let fragment = fragment(line), let row = fragment.textLineFragments.first else {
            return min(length, max(0, Int(((x - textLeft) / charWidth).rounded())))
        }
        let local = CGPoint(x: x - textLeft - fragment.layoutFragmentFrame.minX - row.typographicBounds.minX,
                            y: row.typographicBounds.height / 2)
        var index = min(max(0, row.characterIndex(for: local)), length)
        if index < length {
            let here = row.locationForCharacter(at: index).x
            let next = row.locationForCharacter(at: index + 1).x
            if abs(local.x - next) < abs(local.x - here) { index += 1 }
        }
        return snap(line: line, col: index)
    }

    /// `col` moved back to the start of the character it falls in (never inside a surrogate pair or a cluster).
    func snap(line: Int, col: Int) -> Int {
        let text = content.displayedText(line) as NSString
        guard col > 0, col < text.length else { return min(max(0, col), text.length) }
        return text.rangeOfComposedCharacterSequence(at: col).location == col ? col
            : text.rangeOfComposedCharacterSequence(at: col).location
    }

    func scrollCaretIntoView() {
        guard let primary = selections.first else { return }
        let caret = caretRect(at: display(primary.head))
        scrollRectToVisible(caret.insetBy(dx: -charWidth * 4, dy: -lineHeight), animated: false)
    }

    func clampSelections() {
        let count = UInt32(max(1, lineCount))
        let clamped = selections.map { sel -> CodeSel in
            func clamp(_ p: CodePos) -> CodePos {
                let line = min(p.line, count - 1)
                // A cut line keeps positions up to its whole length (a Select All of a read-only file).
                let length = content.cache?.line(line)?.length ?? UInt32(content.engineText(Int(line)).utf16.count)
                return CodePos(line: line, col: min(p.col, length))
            }
            return CodeSel(anchor: clamp(sel.anchor), head: clamp(sel.head))
        }
        if clamped != selections { selections = clamped }
    }

    // MARK: Styles

    /// Asks again, one call a frame, for visible lines the engine sent before its parse was done (drawn plain until
    /// then), and stops as soon as they are styled. Never a tight loop: each call runs one parse slice.
    var stylePump: CADisplayLink?

    func pumpStyles() {
        guard stylePump == nil, let visible = visibleLines, let cache = content.cache,
              cache.hasUnstyled(in: UInt32(visible.lowerBound)...UInt32(visible.upperBound - 1)) else { return }
        let link = CADisplayLink(target: CodeStyleTick(self), selector: #selector(CodeStyleTick.tick))
        link.add(to: .main, forMode: .common)
        stylePump = link
    }

    func styleTick() {
        guard let visible = visibleLines, let cache = content.cache else { return stopStylePump() }
        let range = UInt32(visible.lowerBound)...UInt32(visible.upperBound - 1)
        guard cache.hasUnstyled(in: range) else { return stopStylePump() }
        if CodeParseTurn.pumping({ cache.refresh(range) }) {
            content.reload()
            canvas.setNeedsDisplay()
        }
        if !cache.hasUnstyled(in: range) { stopStylePump() }
    }

    func stopStylePump() {
        stylePump?.invalidate()
        stylePump = nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { stopStylePump() }
    }

    /// A while after typing, the visible lines are read again: an edit can change how later lines are highlighted.
    func scheduleStyleRefresh() {
        styleRefresh?.cancel()
        styleRefresh = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled, let visible = self.visibleLines, let cache = self.content.cache else { return }
            if cache.refresh(UInt32(visible.lowerBound)...UInt32(visible.upperBound - 1)) {
                self.content.reload()
                self.canvas.setNeedsDisplay()
            }
        }
    }

    // MARK: Coordinates (engine ↔ drawn)

    /// Drawn position of an engine position (marked text on its line pushes later columns along).
    func display(_ pos: CodePos) -> CodePos {
        guard let at = markedAt, at.line == pos.line, pos.col > at.col else { return pos }
        return CodePos(line: pos.line, col: pos.col + UInt32(markedText.utf16.count))
    }

    /// Engine position of a drawn one (a column inside marked text is the marked text's start).
    func engine(_ pos: CodePos) -> CodePos {
        guard let at = markedAt, at.line == pos.line, pos.col > at.col else { return pos }
        let length = UInt32(markedText.utf16.count)
        return CodePos(line: pos.line, col: pos.col >= at.col + length ? pos.col - length : at.col)
    }

    func pos(_ position: UITextPosition) -> CodePos { (position as? CodeTextPosition)?.pos ?? CodePos(line: 0, col: 0) }

    func clampDrawn(_ pos: CodePos) -> CodePos {
        let line = min(Int(pos.line), max(0, lineCount - 1))
        return CodePos(line: UInt32(line), col: UInt32(snap(line: line, col: Int(pos.col))))
    }

    // MARK: Commands

    /// Runs `command` in the engine. `host`: a change the keyboard doesn't know about (a bar key, a shortcut, paste),
    /// announced to `inputDelegate`; the keyboard's own typing (`insertText`, `deleteBackward`, a commit) is not, as
    /// UIKit asks: announcing it resets the keyboard's state (Korean composing, autocapitalisation, dictation).
    func commit(_ command: CodeCommand, host: Bool) {
        guard !readOnly else { return }
        if host {
            inputDelegate?.selectionWillChange(self)
            inputDelegate?.textWillChange(self)
        }
        onCommand(command)
        if host {
            inputDelegate?.textDidChange(self)
            inputDelegate?.selectionDidChange(self)
        }
    }

    func history(redo: Bool) -> Bool {
        guard !readOnly else { return false }
        discardMarkedText()
        inputDelegate?.textWillChange(self)
        let done = onHistory(redo)
        inputDelegate?.textDidChange(self)
        return done
    }

    override var undoManager: UndoManager? { engineUndo }

    /// A command the host runs (a bar key, a shortcut, a palette row): marked text is dropped first, never committed.
    func perform(_ command: CodeCommand) {
        discardMarkedText()
        commit(command, host: true)
    }

    /// A tap elsewhere while composing: the marked text is committed as typed (one command), as a text field keeps it.
    func commitMarkedText() {
        guard markedAt != nil else { return }
        let text = markedText
        inputDelegate?.textWillChange(self)
        markedAt = nil
        markedText = ""
        markedSelection = NSRange(location: 0, length: 0)
        content.setMarked(nil, at: CodePos(line: 0, col: 0))
        if !text.isEmpty, !readOnly { onCommand(.insert(text)) }
        inputDelegate?.textDidChange(self)
        canvas.setNeedsDisplay()
        displayInteraction?.setNeedsSelectionUpdate()
    }

    /// A bar arrow: the caret one step in `direction` (a selection collapses to its edge first, left or right), through
    /// the same selection path as touch.
    func moveCaret(_ direction: UITextLayoutDirection) {
        discardMarkedText()
        guard let primary = selections.first else { return }
        let target: CodePos
        if !primary.isCaret, direction == .left || direction == .right {
            target = direction == .left ? primary.start : primary.end
        } else if let moved = position(from: CodeTextPosition(display(primary.head)), in: direction, offset: 1) as? CodeTextPosition {
            target = engine(clampDrawn(moved.pos))
        } else {
            return
        }
        inputDelegate?.selectionWillChange(self)
        selections = [CodeSel(caret: target)]
        inputDelegate?.selectionDidChange(self)
        scrollCaretIntoView()
    }

    // MARK: Keyboard shortcuts

    override var keyCommands: [UIKeyCommand]? {
        guard let host = commandHost else { return super.keyCommands }
        return (super.keyCommands ?? []) + CodeKeyCommands.commands(for: host)
    }

    override var inputAccessoryView: UIView? { showsKeyboardBar ? keyboardBar : nil }

    /// A Code key command (`CodeKeyCommands`): its command runs through `CodeCommands`.
    @objc func performCodeShortcut(_ sender: UIKeyCommand) {
        commandHost?.perform(key: sender)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        commandHost?.keyReleased()
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        commandHost?.keyReleased()
        super.pressesCancelled(presses, with: event)
    }

    func selectionChanged() {
        displayInteraction?.setNeedsSelectionUpdate()
        canvas.setNeedsDisplay()
        onSelectionChange(selections)
        let line = selections.first?.head.line
        if line != spokenLine, UIAccessibility.isVoiceOverRunning, accessibilityElementIsFocused() {
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
        spokenLine = line
    }

    /// The caret line VoiceOver last heard about.
    var spokenLine: UInt32?

    // MARK: UIResponder

    override var canBecomeFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { displayInteraction.isActivated = true }
        return became
    }

    override func resignFirstResponder() -> Bool {
        // A composition left unfinished is dropped, never committed half-converted.
        discardMarkedText()
        displayInteraction.isActivated = false
        let resigned = super.resignFirstResponder()
        // The workspace's key host takes the shortcuts when nothing else takes the keys.
        if resigned { commandHost?.reclaimKeys() }
        return resigned
    }

    /// Drops marked text without sending it anywhere.
    func discardMarkedText() {
        guard markedAt != nil else { return }
        inputDelegate?.textWillChange(self)
        markedAt = nil
        markedText = ""
        markedSelection = NSRange(location: 0, length: 0)
        content.setMarked(nil, at: CodePos(line: 0, col: 0))
        inputDelegate?.textDidChange(self)
        canvas.setNeedsDisplay()
        displayInteraction?.setNeedsSelectionUpdate()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let ranged = selections.contains { !$0.isCaret }
        switch action {
        case #selector(copy(_:)): return ranged
        case #selector(cut(_:)): return ranged && !readOnly
        case #selector(paste(_:)): return !readOnly && UIPasteboard.general.hasStrings
        case #selector(selectAll(_:)): return lineCount > 1 || !content.engineText(0).isEmpty
        default: return super.canPerformAction(action, withSender: sender)
        }
    }

    /// The engine's text of the selections, whole: a line cut for drawing is read again in full, never with its
    /// "line too long" marker.
    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = selections.filter { !$0.isCaret }
            .map { engineText(from: $0.start, to: $0.end) }.joined(separator: "\n")
    }

    override func cut(_ sender: Any?) {
        copy(sender)
        commit(.deleteBackward, host: true)
    }

    override func paste(_ sender: Any?) {
        guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
        discardMarkedText()
        commit(.insert(text), host: true)
    }

    /// Select All; in a read-only file (where the engine takes no command) the whole text is selected here, so it can
    /// still be copied.
    override func selectAll(_ sender: Any?) {
        discardMarkedText()
        guard readOnly else { return commit(.selectAll, host: true) }
        let last = max(0, lineCount - 1)
        // A cut line's end is its whole length, so Copy takes all of it.
        let line = content.cache?.line(UInt32(last))
        let end = CodePos(line: UInt32(last), col: line?.length ?? UInt32(content.engineText(last).utf16.count))
        inputDelegate?.selectionWillChange(self)
        selections = [CodeSel(anchor: CodePos(line: 0, col: 0), head: end)]
        inputDelegate?.selectionDidChange(self)
    }

    /// Engine text between two engine positions, lines joined with "\n" (cut lines read whole).
    func engineText(from start: CodePos, to end: CodePos) -> String {
        guard let cache = content.cache else { return "" }
        var parts: [String] = []
        for line in start.line...end.line where line < cache.lineCount {
            let utf16 = Array(cache.wholeText(line).utf16)
            let from = line == start.line ? min(Int(start.col), utf16.count) : 0
            let to = line == end.line ? min(Int(end.col), utf16.count) : utf16.count
            parts.append(from < to ? String(decoding: utf16[from..<to], as: UTF16.self) : "")
        }
        return parts.joined(separator: "\n")
    }

    // MARK: Stored for the input, gesture and drawing extensions

    /// Which end of the selection a handle drag moves.
    var draggingStart = false

    /// The end that stays put during a handle drag, taken when it begins: dragging one handle past the other then
    /// flips the selection instead of collapsing it.
    var dragAnchor: CodePos?

    var markedTextStyle: [NSAttributedString.Key: Any]?

    weak var inputDelegate: UITextInputDelegate?

    lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)

    // MARK: UITextInputTraits

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .default


}

/// The style pump's display-link target (a link retains its target; this holds the view weakly).
private final class CodeStyleTick: NSObject {
    weak var view: CodeTextView?
    init(_ view: CodeTextView) { self.view = view }
    @objc func tick() { MainActor.assumeIsolated { view?.styleTick() } }
}
