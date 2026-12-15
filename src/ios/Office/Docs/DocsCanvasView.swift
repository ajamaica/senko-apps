import UIKit
import UniformTypeIdentifiers

/// A position for UIKit: a WordCraft position, or an offset into the host's marked text at the caret.
final class DocsTextPosition: UITextPosition {
    let pos: DocsPos
    /// UTF-16 offset into the marked text (composition only).
    let marked: Int?

    init(_ pos: DocsPos, marked: Int? = nil) {
        (self.pos, self.marked) = (pos, marked)
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? DocsTextPosition else { return false }
        return pos == other.pos && marked == other.marked
    }

    override var hash: Int { pos.hashValue ^ (marked ?? -1) }
}

final class DocsTextRange: UITextRange {
    let from: DocsTextPosition
    let to: DocsTextPosition

    init(_ from: DocsTextPosition, _ to: DocsTextPosition) {
        (self.from, self.to) = (from, to)
    }

    override var start: UITextPosition { from }
    override var end: UITextPosition { to }
    override var isEmpty: Bool { from.isEqual(to) }
}

/// The WordCraft canvas (spec §7.3 D2: the Docs editor's page): pages drawn from `WD_PAGE` raster tiles in
/// Docs 6's page view, the caret and selection from WordCraft's carets, and text input through
/// `UITextInput` with IME marked text kept here until it is committed.
///
/// UIKit asks `UITextInput` synchronously, and the engine is never called on the main thread, so
/// the view answers from what the session last read (selection, carets, the text index) and sends
/// taps, drags and keys to the session, which calls the engine in order and reports back. That is
/// also why it has its own tap, double-tap and drag gestures instead of `UITextInteraction`, whose
/// handles and loupe ask `closestPosition(to:)` for every touch.
///
/// Pinch to zoom (from the fit to the window's width to 3x it, `DocsZoom`) scales the page view around the fingers'
/// centre: while pinching the tiles drawn so far are stretched; when the pinch ends they are drawn again, sharp, at
/// the new scale (the old ones stay under them until the window is covered). Zoomed in the pages scroll sideways too.
/// A two-finger double tap goes back to the fit; a one-finger double tap still selects a word.
final class DocsCanvasView: UIScrollView, UITextInput, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate,
    UIPointerInteractionDelegate, UIScribbleInteractionDelegate {
    let session: DocsCanvasSession
    private let content = UIView()
    private var geometry = DocsPageGeometry(pages: [], width: 0)
    /// Make Larger and Make Smaller (D2 build-out) and pinch to zoom: the user's scale over the page view's fit. The
    /// session keeps it while the document is open (`DocsCanvasSession.zoom`).
    private(set) var userScale: CGFloat = 1
    /// How pages are cut into tiles at the scale they are drawn at (`tileScale`).
    private var grid = DocsTileGrid.standard
    /// Tiles drawn at an earlier zoom: shown, stretched, under the new ones until those cover the window.
    private var previous: [(page: Int, area: CGRect, layer: CALayer)] = []
    private let previousLayer = CALayer()
    /// Bumped when the grid changes: a raster asked for under an older grid is dropped.
    private var generation = 0
    /// A pinch is under way: the tiles drawn so far are stretched and none are drawn until it ends.
    private var pinching = false
    /// Where the pinch started: the user scale, and the page point under the fingers' centre.
    private var pinchStart: (scale: CGFloat, anchor: (page: Int, point: CGPoint))?
    /// The fingers' centre at the pinch's last change (window points): where its end keeps the page point.
    private var pinchScreen = CGPoint.zero
    private let simultaneous = DocsSimultaneousGestures()
    private lazy var gate = DocsGestureGate(canvas: self)
    /// VoiceOver's paragraph elements while it runs (D2 build-out).
    private var paragraphElements: [DocsParagraphElement] = []
    private var pageLayers: [CALayer] = []
    private var tiles: [DocsTileKey: CALayer] = [:]
    /// Tiles being drawn, with the generation they were asked for in.
    private var pending: [DocsTileKey: Int] = [:]
    /// Bumped when a tile goes stale; a raster asked for at an older version is dropped.
    private var versions: [DocsTileKey: Int] = [:]
    private var stale: [DocsTileKey: CALayer] = [:]
    /// Pages (white, shadowed) under the tiles, under the selection and caret.
    private let pagesLayer = CALayer()
    private let tilesLayer = CALayer()
    private let caretLayer = CALayer()
    private let selectionLayer = CAShapeLayer()
    /// The selected picture's frame and its resize handle (review I-9).
    private let pictureFrameLayer = CAShapeLayer()
    private let resizeHandleLayer = CALayer()
    private static let handleSize: CGFloat = 16
    /// The width a resize drag shows before it is applied (view points).
    private var resizePreviewWidth: CGFloat?
    private let markedLabel = UILabel()
    private var marked = DocsMarkedText()
    private var dragStart: (page: Int, point: CGPoint)?
    private var tileScale: CGFloat = 0
    /// The long press that selects (a drag after it extends the selection); it never starts while the page scrolls.
    private var pressRecognizer: UILongPressGestureRecognizer?
    /// Dragging the selected picture's corner handle resizes it; it never starts anywhere else.
    private var resizeRecognizer: UIPanGestureRecognizer?

    /// The editor's bars over the canvas, edge to edge (the canvas runs from the window's top to its bottom): the
    /// height of the chrome above the page from the canvas's top (status bar, navigation bar, ribbon, title row, find,
    /// the agent banner) and below it from the canvas's bottom (the Draft card with what is under it). The pages fit
    /// between them at rest and pass under them when scrolled or zoomed. The keyboard and the home indicator are
    /// measured here (updateInsets).
    var bars: (top: CGFloat, bottom: CGFloat) = (0, 0) {
        didSet { if bars != oldValue { updateInsets() } }
    }

    /// The same bars as window coordinates: the header's bottom and the Draft card's top. The canvas works its own
    /// insets out from where it really is in the window, which SwiftUI's frame for it doesn't always say (the
    /// header's safe area inset can leave that frame below the header although the view runs under it).
    var barEdges: (headerBottom: CGFloat, cardTop: CGFloat?)? {
        didSet { if barEdges?.headerBottom != oldValue?.headerBottom || barEdges?.cardTop != oldValue?.cardTop { updateInsets() } }
    }

    /// The bars' heights over the page: from the window's coordinates when the editor gave them, else `bars`.
    private var barHeights: (top: CGFloat, bottom: CGFloat) {
        guard let edges = barEdges, window != nil else { return bars }
        let frame = convert(bounds, to: nil)
        return (max(0, edges.headerBottom - frame.minY), edges.cardTop.map { max(0, frame.maxY - $0) } ?? 0)
    }

    /// The bars over the canvas take the touches on them: the canvas runs under the header and the Draft card,
    /// and UIKit would otherwise give it every touch there, so their SwiftUI buttons (the title row's Rename,
    /// the card's chips) never saw one.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        let y = point.y - bounds.minY
        let heights = barHeights
        return y >= heights.top && y <= bounds.height - heights.bottom
    }

    /// The page column's width on a wide window (ruling 6): the pages fit to it at rest, gray beside it; nil: the
    /// canvas's width.
    var pageColumnWidth: CGFloat? {
        didSet { if pageColumnWidth != oldValue { updateInsets() } }
    }

    /// The canvas's size and content insets now.
    var viewport: DocsViewport {
        DocsViewport(size: bounds.size, top: contentInset.top, left: contentInset.left, bottom: contentInset.bottom, right: contentInset.right)
    }

    /// Docs' keyboard bar on phones (DocsKeyboardBar), above the software keyboard.
    var keyboardBar: UIView?
    /// A tap or press on the page (not the focus given back after a sheet): the editor puts the format sheet away.
    var onBeganEditing: (() -> Void)?
    override var inputAccessoryView: UIView? { showsKeyboardBar ? keyboardBar : nil }

    /// Whether the keyboard bar shows: false in the page view while a hardware keyboard is attached
    /// (OfficeLayout.Chrome.showsKeyboardBar). The input views reload only on a change, so the
    /// selection and marked text stay.
    var showsKeyboardBar = true {
        didSet {
            guard showsKeyboardBar != oldValue, isFirstResponder else { return }
            reloadInputViews()
        }
    }

    /// The view controller this canvas is shown in (UIKit forwards presentedViewController to the one presenting).
    var presentingController: UIViewController? {
        var responder: UIResponder? = self
        while let next = responder?.next {
            if let controller = next as? UIViewController { return controller }
            responder = next
        }
        return nil
    }

    /// WordCraft's dark page (`view.darkMode` draws its paper this grey, `DARK_PAPER`).
    // style: exception (Document and canvas content: WordCraft's dark page paper)
    static let darkPaper = UIColor(white: CGFloat(0x33) / 255, alpha: 1)
    /// The page's colour behind the tiles, and the marked text's, for the appearance.
    private var paper: UIColor { session.dark ? Self.darkPaper : .white }
    private var paperInk: UIColor { session.dark ? .white : .black }

    weak var inputDelegate: UITextInputDelegate?
    lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)

    init(session: DocsCanvasSession) {
        self.session = session
        super.init(frame: .zero)
        userScale = session.zoom
        backgroundColor = .clear
        alwaysBounceVertical = true
        // At the fit a drag scrolls up and down; zoomed in it pans both ways (relayout, DocsViewport.pansBothWays).
        isDirectionalLockEnabled = true
        // Edge to edge: every inset is the canvas's own (the bars, the keyboard, the home indicator; updateInsets).
        contentInsetAdjustmentBehavior = .never
        keyboardDismissMode = .interactive
        accessibilityIdentifier = "office.editor.canvas"
        isAccessibilityElement = true
        accessibilityTraits = .allowsDirectInteraction
        addSubview(content)
        // style: exception (Document and canvas content: the text selection on the page)
        selectionLayer.fillColor = UIColor(red: 0.85, green: 0.42, blue: 0.24, alpha: 0.28).cgColor
        selectionLayer.zPosition = 10
        // style: exception (Document and canvas content: the caret on the page)
        caretLayer.backgroundColor = UIColor(red: 0.80, green: 0.33, blue: 0.13, alpha: 1).cgColor
        caretLayer.zPosition = 11
        caretLayer.isHidden = true
        content.layer.addSublayer(pagesLayer)
        content.layer.addSublayer(previousLayer)
        content.layer.addSublayer(tilesLayer)
        content.layer.addSublayer(selectionLayer)
        content.layer.addSublayer(caretLayer)
        pictureFrameLayer.fillColor = UIColor.clear.cgColor
        // style: exception (Document and canvas content: the selected picture's frame on the page)
        pictureFrameLayer.strokeColor = UIColor(red: 0.80, green: 0.33, blue: 0.13, alpha: 1).cgColor
        pictureFrameLayer.lineWidth = 1.5
        pictureFrameLayer.zPosition = 12
        // style: exception (Document and canvas content: the picture's resize handle on the page)
        resizeHandleLayer.backgroundColor = UIColor(red: 0.80, green: 0.33, blue: 0.13, alpha: 1).cgColor
        // style: exception (Document and canvas content: the resize handle's white ring on the page)
        resizeHandleLayer.borderColor = UIColor.white.cgColor
        // style: exception (Document and canvas content: the resize handle's ring width on the page)
        resizeHandleLayer.borderWidth = 2
        resizeHandleLayer.cornerRadius = Self.handleSize / 2
        resizeHandleLayer.zPosition = 13
        content.layer.addSublayer(pictureFrameLayer)
        content.layer.addSublayer(resizeHandleLayer)
        markedLabel.isHidden = true
        markedLabel.accessibilityIdentifier = "docs.canvas.marked"
        content.addSubview(markedLabel)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        // A single tap places the caret at once (no wait for a double tap to fail), so what is typed or
        // formatted right after a tap goes where the tap was; a double tap then selects the word.
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.3
        press.delegate = gate
        pressRecognizer = press
        // Dragging the selected picture's corner handle resizes it (review I-9).
        let resize = UIPanGestureRecognizer(target: self, action: #selector(resized(_:)))
        // UIKit asks the scroll view (gestureRecognizerShouldBegin) only about its own recognizers: without its own
        // delegate the resize drag began on every one-finger drag and the page scrolled only with two fingers.
        resize.delegate = gate
        resizeRecognizer = resize
        // Pinch to zoom, alongside the scroll view's pan (the pinch takes the scrolling over once it begins); a
        // two-finger double tap goes back to the fit.
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = simultaneous
        let fit = UITapGestureRecognizer(target: self, action: #selector(fitWidth(_:)))
        fit.numberOfTouchesRequired = 2
        fit.numberOfTapsRequired = 2
        for recognizer in [tap, double, press, resize, pinch, fit] as [UIGestureRecognizer] { addGestureRecognizer(recognizer) }
        addInteraction(editMenu)
        // The pointer and the secondary click (SPEC "Wide layout, ribbon, shortcuts and pointer" 8).
        addInteraction(UIPointerInteraction(delegate: self))
        addInteraction(UIScribbleInteraction(delegate: self))
        secondaryClickRecognizer.addTarget(self, action: #selector(secondaryClicked(_:)))
        addGestureRecognizer(secondaryClickRecognizer)

        session.onUpdate = { [weak self] update in self?.apply(update) }
        session.commitComposition = { [weak self] in self?.commitMarked() }
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: AppLocalized("Make Larger")) { [weak self] _ in self?.scale(by: 1.25) ?? false },
            UIAccessibilityCustomAction(name: AppLocalized("Make Smaller")) { [weak self] _ in self?.scale(by: 0.8) ?? false },
        ]
        accessibilityCustomRotors = [UIAccessibilityCustomRotor(systemType: .heading) { [weak self] predicate in self?.nextHeading(predicate) }]
        NotificationCenter.default.addObserver(self, selector: #selector(voiceOverChanged), name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        voiceOverChanged()
        // Dark mode draws the page dark (WordCraft's Switch Modes), light mode light.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DocsCanvasView, _: UITraitCollection) in
            view.session.setDark(view.traitCollection.userInterfaceStyle == .dark)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    /// The element's frame (Voice Control, Switch Control and the UI tests; VoiceOver reads the lines instead): the page
    /// area the bars leave, as the canvas's own frame was before it ran edge to edge: below the top chrome, the page
    /// column wide, down to the canvas's bottom (under the keyboard bar, as before).
    override var accessibilityFrame: CGRect {
        get {
            let inset = contentInset
            let area = CGRect(x: bounds.minX + inset.left, y: bounds.minY + inset.top,
                              width: max(0, bounds.width - inset.left - inset.right), height: max(0, bounds.height - inset.top))
            return UIAccessibility.convertToScreenCoordinates(area, in: self)
        }
        set {}
    }

    /// The body's text, tables' cells included, built only when asked (VoiceOver, the UI tests), never per keystroke
    /// (review I-4).
    override var accessibilityValue: String? {
        get { session.textIndex.spokenText }
        set {}
    }

    // MARK: Make Larger and Make Smaller

    /// Scales the pages by `factor` within the user scale's range; false at a limit.
    @discardableResult
    func scale(by factor: CGFloat) -> Bool {
        let next = DocsPageGeometry.clampedScale(userScale * factor)
        guard next != userScale else { return false }
        userScale = next
        session.zoom = next
        relayout()
        requestVisibleTiles()
        revealCaret()
        return true
    }

    // MARK: Pinch to zoom

    /// Zooms to `scale` (within the pinch's range) keeping what is at `point` (this view's coordinates) where it is
    /// on screen, and draws the tiles again at the new scale: the two-finger double tap, and tests.
    func zoom(to scale: CGFloat, at point: CGPoint) {
        guard let anchor = geometry.location(at: point) else { return }
        let screen = CGPoint(x: point.x - contentOffset.x, y: point.y - contentOffset.y)
        apply(zoom: DocsZoom.pinched(scale, from: userScale), keeping: anchor, at: screen)
        session.zoom = userScale
    }

    /// The pixels per page point the tiles on screen are drawn at (tests).
    var tilePixelScale: CGFloat { tileScale }

    /// The tiles held in memory now, and those of an earlier zoom still shown (tests).
    var cachedTileCount: (current: Int, previous: Int) { (tiles.count + stale.count, previous.count) }

    /// Lays the pages out at `scale` and scrolls so `anchor` is at `screen` (window points).
    private func apply(zoom scale: CGFloat, keeping anchor: (page: Int, point: CGPoint), at screen: CGPoint) {
        userScale = scale
        let inset = adjustedContentInset
        relayout()
        contentOffset = DocsZoom.offset(keeping: anchor, at: screen, in: geometry, viewport: bounds.size,
                                        top: inset.top, left: inset.left, bottom: inset.bottom, right: inset.right)
        updatePanning()
        requestVisibleTiles()
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            guard let anchor = geometry.location(at: point) else { return }
            editMenu.dismissMenu()
            pinchStart = (userScale, anchor)
            pinchScreen = CGPoint(x: point.x - contentOffset.x, y: point.y - contentOffset.y)
            pinching = true
            // The pinch scrolls too (the page point follows the fingers' centre): the scroll view's pan stops meanwhile
            // (and is turned on again however the pinch ends, below and in didMoveToWindow).
            panGestureRecognizer.isEnabled = false
        case .changed:
            guard let start = pinchStart else { return }
            if recognizer.numberOfTouches >= 2 { pinchScreen = CGPoint(x: point.x - contentOffset.x, y: point.y - contentOffset.y) }
            // Each change scales what is on screen now and starts counting again: a pinch that ran past a limit
            // answers the moment the fingers turn back, instead of first undoing what the limit swallowed.
            let next = DocsZoom.pinched(userScale * recognizer.scale, from: start.scale)
            recognizer.scale = 1
            apply(zoom: next, keeping: start.anchor, at: pinchScreen)
        default:
            panGestureRecognizer.isEnabled = true
            guard let start = pinchStart else { return }
            pinchStart = nil
            pinching = false
            // Close to the fit it settles on it; drawn again, sharp, at the scale the pinch ended at.
            let settled = abs(userScale - DocsZoom.fit) < 0.06 ? DocsZoom.fit : userScale
            apply(zoom: settled, keeping: start.anchor, at: pinchScreen)
            session.zoom = userScale
        }
    }

    /// A two-finger double tap: back to the fit to the window's width, around the tap.
    @objc private func fitWidth(_ recognizer: UITapGestureRecognizer) {
        zoom(to: DocsZoom.fit, at: recognizer.location(in: self))
    }

    @objc private func makeLarger() { scale(by: 1.25) }
    @objc private func makeSmaller() { scale(by: 0.8) }

    // MARK: VoiceOver

    /// While VoiceOver runs, the canvas is a container of one element per paragraph (headings carry
    /// the header trait and the headings rotor finds them); otherwise one element whose value is the
    /// body's text, which the UI tests read.
    @objc private func voiceOverChanged() {
        let running = UIAccessibility.isVoiceOverRunning
        session.wantsParagraphs = running
        isAccessibilityElement = !running
        if !running {
            paragraphElements = []
            accessibilityElements = nil
        }
    }

    /// One element per line (review I-7): VoiceOver reads the document line by line, a heading's first line carries
    /// the header trait (the headings rotor), activating a line puts the caret at its start, and its actions move the
    /// caret to the line's end or read the whole paragraph.
    private func rebuildParagraphElements() {
        guard session.wantsParagraphs else { return }
        var elements: [DocsParagraphElement] = []
        for paragraph in session.paragraphs {
            let lines = paragraph.lines.isEmpty
                ? [DocsCanvasSession.Line(page: paragraph.first.page, rect: .zero, start: 0, end: paragraph.text.utf8.count, text: paragraph.text)]
                : paragraph.lines
            for (index, line) in lines.enumerated() {
                let element = DocsParagraphElement(accessibilityContainer: self)
                element.block = paragraph.block
                element.start = line.start
                element.end = line.end
                element.session = session
                element.accessibilityLabel = line.text
                // VoiceOver says "heading" for the trait; the value is its level.
                let heading = index == 0 ? paragraph.heading : nil
                element.accessibilityTraits = heading == nil ? .staticText : .header
                element.accessibilityValue = heading.map(String.init)
                element.accessibilityCustomActions = [
                    UIAccessibilityCustomAction(name: AppLocalized("Move Caret to End of Line")) { [weak element] _ in
                        element?.moveCaretToEnd() ?? false
                    },
                ]
                elements.append(element)
            }
        }
        paragraphElements = elements
        updateParagraphFrames()
        accessibilityElements = paragraphElements
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    /// Each line's frame across the text column (the paragraph's own, from its first to its last line, when WordCraft
    /// gave no lines).
    private func updateParagraphFrames() {
        let column = session.column
        var lines: [(page: Int, rect: CGRect)] = []
        for paragraph in session.paragraphs {
            if paragraph.lines.isEmpty {
                let top = paragraph.first, bottom = paragraph.last
                lines.append((top.page, CGRect(x: column.lowerBound, y: top.top, width: column.upperBound - column.lowerBound,
                                               height: max(top.height, bottom.top + bottom.height - top.top))))
            } else {
                lines += paragraph.lines.map { ($0.page, CGRect(x: column.lowerBound, y: $0.rect.minY, width: column.upperBound - column.lowerBound,
                                                                height: $0.rect.height)) }
            }
        }
        for (element, line) in zip(paragraphElements, lines) where line.page < geometry.pages.count {
            element.accessibilityFrameInContainerSpace = geometry.viewRect(line.rect, page: line.page)
        }
    }

    private func nextHeading(_ predicate: UIAccessibilityCustomRotorSearchPredicate) -> UIAccessibilityCustomRotorItemResult? {
        let headings = paragraphElements.filter { $0.accessibilityTraits.contains(.header) }
        guard !headings.isEmpty else { return nil }
        let current = (predicate.currentItem.targetElement as? DocsParagraphElement).flatMap { now in paragraphElements.firstIndex { $0 === now } }
        let forward = predicate.searchDirection == .next
        let candidates = forward
            ? headings.filter { element in current.map { (paragraphElements.firstIndex { $0 === element } ?? 0) > $0 } ?? true }
            : headings.reversed().filter { element in current.map { (paragraphElements.firstIndex { $0 === element } ?? 0) < $0 } ?? true }
        return candidates.first.map { UIAccessibilityCustomRotorItemResult(targetElement: $0, targetRange: nil) }
    }

    /// The keyboard's last end frame (screen coordinates); nil while it is hidden.
    private var keyboardFrame: CGRect?

    /// The keyboard (with its bar) covers the canvas's bottom: inset by what it covers.
    @objc private func keyboardChanged(_ notification: Notification) {
        keyboardFrame = notification.name == UIResponder.keyboardWillHideNotification ? nil
            : (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        updateInsets()
        revealCaret()
    }

    /// The canvas's content insets, edge to edge (the scroll view adds none itself: contentInsetAdjustmentBehavior is
    /// never). Top: the chrome above the page (`bars.top`). Bottom: the most of the chrome below it (`bars.bottom`),
    /// the part of the canvas the docked keyboard and its accessory (the keyboard bar) cover, and the home indicator.
    /// Sides: the gutter beside the page column. Run again on every layout and safe-area change: a rotation or resize
    /// can reach the canvas before or after the keyboard's notification. A floating or split keyboard covers nothing
    /// (OfficeKeyboard.covered). The content keeps its place under the top chrome's edge, and a caret that showed
    /// between the bars is kept clear of them.
    private func updateInsets() {
        var covered: CGFloat = 0
        if let keyboardFrame, let window {
            covered = OfficeKeyboard.covered(by: keyboardFrame, in: window, of: convert(bounds, to: window))
        }
        let side = pageColumnWidth.map { max(0, (bounds.width - $0) / 2) } ?? 0
        let heights = barHeights
        let insets = UIEdgeInsets(top: max(0, heights.top), left: side, bottom: max(heights.bottom, covered, safeAreaInsets.bottom), right: side)
        guard contentInset != insets else { return }
        let old = viewport
        let caretShown = caretShows()
        contentInset = insets
        verticalScrollIndicatorInsets = UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
        horizontalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: 0, bottom: insets.bottom, right: 0)
        // The side insets change the width the pages fit to.
        if geometry.width != viewport.fitWidth { relayout() }
        // Not while a finger or a fling moves the page: the scroll view keeps it in its new limits itself.
        if !isDragging, !isDecelerating {
            let next = viewport.follow(old, offset: contentOffset, geometry)
            if next != contentOffset { contentOffset = next }
        }
        if caretShown, !caretShows() { revealCaret(animated: false) }
        requestVisibleTiles()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateInsets()
    }

    /// Whether the caret shows between the bars.
    private func caretShows() -> Bool {
        guard let caret = session.focusCaret, caret.page < geometry.pages.count else { return false }
        return viewport.shows(geometry.viewRect(caret.rect, page: caret.page), at: contentOffset)
    }

    /// Scrolls the caret into the part of the canvas the bars and the keyboard leave visible (sideways too, zoomed in).
    private func revealCaret(animated: Bool = true) {
        guard isFirstResponder, let caret = session.focusCaret, caret.page < geometry.pages.count else { return }
        let rect = geometry.viewRect(caret.rect, page: caret.page)
        let target = viewport.reveal(rect, from: contentOffset, margin: CGSize(width: 4, height: 24), geometry)
        guard target != contentOffset else { return }
        setContentOffset(target, animated: animated)
    }

    /// At the fit a one-finger drag scrolls up and down, one axis at a time; zoomed in it pans both ways at once and
    /// bounces sideways, with the scroll view's own momentum.
    private func updatePanning() {
        let free = viewport.pansBothWays(geometry)
        if isDirectionalLockEnabled == free { isDirectionalLockEnabled = !free }
        if alwaysBounceHorizontal != free { alwaysBounceHorizontal = free }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout and tiles

    override func layoutSubviews() {
        super.layoutSubviews()
        updateInsets()
        if geometry.width != viewport.fitWidth || geometry.pages != session.pages { relayout() }
        if !paragraphElements.isEmpty { updateParagraphFrames() }
        requestVisibleTiles()
    }

    private func relayout() {
        geometry = DocsPageGeometry(pages: session.pages, width: viewport.fitWidth, userScale: userScale)
        contentSize = CGSize(width: geometry.contentWidth, height: geometry.contentHeight)
        content.frame = CGRect(origin: .zero, size: contentSize)
        updatePanning()
        // While pinching, the tiles drawn so far are stretched; at its end they are drawn again at the new scale.
        if !pinching {
            let scale = geometry.zoom * (window?.screen.scale ?? traitCollection.displayScale)
            if scale != tileScale {
                retireTiles()
                grid = DocsTileGrid(pixelScale: scale)
            }
            tileScale = scale
        }
        while pageLayers.count < session.pages.count {
            let page = CALayer()
            page.backgroundColor = paper.cgColor
            // style: exception (Document and canvas content: the page's drop shadow)
            page.shadowColor = UIColor.black.cgColor
            page.shadowOpacity = 0.12
            page.shadowRadius = 4
            page.shadowOffset = CGSize(width: 0, height: 1)
            pagesLayer.addSublayer(page)
            pageLayers.append(page)
        }
        while pageLayers.count > session.pages.count { pageLayers.removeLast().removeFromSuperlayer() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, layer) in pageLayers.enumerated() {
            layer.frame = geometry.frame(of: index)
            // Without a path the shadow is worked out from the layer's content every frame of a pinch.
            layer.shadowPath = CGPath(rect: layer.bounds, transform: nil)
        }
        for (key, layer) in tiles.merging(stale, uniquingKeysWith: { current, _ in current }) where key.page < session.pages.count {
            layer.frame = geometry.viewRect(geometry.tileArea(key, grid: grid), page: key.page)
        }
        previous.removeAll { entry in
            guard entry.page >= session.pages.count else { return false }
            entry.layer.removeFromSuperlayer()
            return true
        }
        for entry in previous { entry.layer.frame = geometry.viewRect(entry.area, page: entry.page) }
        CATransaction.commit()
        drawSelection()
        if !paragraphElements.isEmpty { updateParagraphFrames() }
    }

    /// The zoom changed: the tiles drawn at the old one stay on screen (stretched) under the new ones until those
    /// cover the window, so the page never goes blank; those off screen go now.
    private func retireTiles() {
        generation += 1
        let window = CGRect(origin: contentOffset, size: bounds.size)
        previous.removeAll { entry in
            guard !entry.layer.frame.intersects(window) else { return false }
            entry.layer.removeFromSuperlayer()
            return true
        }
        for (key, layer) in Array(tiles) + Array(stale) {
            guard key.page < geometry.pages.count, layer.frame.intersects(window) else {
                layer.removeFromSuperlayer()
                continue
            }
            previous.append((key.page, geometry.tileArea(key, grid: grid), layer))
            previousLayer.addSublayer(layer)
        }
        tiles = [:]
        stale = [:]
        pending = [:]
        versions = [:]
    }

    /// Takes the old zoom's tiles away once the new ones cover the window.
    private func dropPreviousWhenCovered() {
        guard !previous.isEmpty else { return }
        let window = CGRect(origin: contentOffset, size: bounds.size)
        guard geometry.tiles(in: window, grid: grid).allSatisfy({ tiles[$0] != nil }) else { return }
        for entry in previous { entry.layer.removeFromSuperlayer() }
        previous = []
    }

    /// Keeps the tiles held within `DocsTileCache.maxPixels`, dropping those farthest from the window first.
    private func evictTiles() {
        let window = CGRect(origin: contentOffset, size: bounds.size)
        let held = Array(tiles) + Array(stale)
        let cached = held.filter { $0.key.page < geometry.pages.count }.map { key, layer in
            let area = geometry.tileArea(key, grid: grid)
            return (key: key, rect: layer.frame, pixels: Int((area.width * grid.pixelScale).rounded(.up) * (area.height * grid.pixelScale).rounded(.up)))
        }
        for key in DocsTileCache.evicted(cached, visible: window) {
            tiles.removeValue(forKey: key)?.removeFromSuperlayer()
            stale.removeValue(forKey: key)?.removeFromSuperlayer()
        }
    }

    private func requestVisibleTiles() {
        guard !session.pages.isEmpty, tileScale > 0, !pinching else { return }
        // The window, half a window above and below it and a quarter beside it (zoomed in, the page scrolls sideways).
        let visible = CGRect(origin: contentOffset, size: bounds.size).insetBy(dx: -bounds.width / 4, dy: -bounds.height / 2)
        let (grid, generation) = (grid, generation)
        for key in geometry.tiles(in: visible, grid: grid) where tiles[key] == nil && pending[key] != versions[key, default: 0] {
            let asked = versions[key, default: 0]
            pending[key] = asked
            let area = geometry.tileArea(key, grid: grid)
            let scale = tileScale
            Task { [weak self] in
                guard let self else { return }
                let image = try? await session.tile(key, area: area, scale: scale)
                // A raster asked for at another zoom is dropped (its key means another area now).
                guard generation == self.generation, pending[key] == asked else { return }
                pending[key] = nil
                guard asked == versions[key, default: 0], let image, key.page < geometry.pages.count else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                // A stale tile stays on screen until its new raster lands (no white flash while typing).
                let layer = stale.removeValue(forKey: key) ?? CALayer()
                layer.contents = image
                layer.frame = geometry.viewRect(area, page: key.page)
                if layer.superlayer == nil { tilesLayer.addSublayer(layer) }
                CATransaction.commit()
                tiles[key] = layer
                dropPreviousWhenCovered()
                evictTiles()
            }
        }
    }

    /// Marks tiles stale: each is drawn again when it is (or comes) on screen.
    private func dropTiles(_ keys: Set<DocsTileKey>) {
        for key in keys {
            versions[key, default: 0] += 1
            guard let layer = tiles.removeValue(forKey: key) else { continue }
            stale.removeValue(forKey: key)?.removeFromSuperlayer()
            if key.page >= session.pages.count { layer.removeFromSuperlayer() } else { stale[key] = layer }
        }
        for key in stale.keys where key.page >= session.pages.count { stale.removeValue(forKey: key)?.removeFromSuperlayer() }
    }

    private func apply(_ update: DocsCanvasUpdate) {
        if update.pagesChanged || geometry.pages != session.pages { relayout() }
        if let edit = update.invalidate {
            dropTiles(DocsTileInvalidation.dropped(Set(tiles.keys), editPage: edit.page, editTop: edit.top, pageCount: session.pages.count,
                                                   tileHeight: grid.tileHeight))
        }
        requestVisibleTiles()
        drawSelection()
        for page in pageLayers { page.backgroundColor = paper.cgColor }
        if update.invalidate != nil || update.reveal { revealCaret() }
        rebuildParagraphElements()
        inputDelegate?.selectionDidChange(self)
        #if DEBUG
        if let text = Self.composeOnce, isFirstResponder, session.focusCaret != nil {
            Self.composeOnce = nil
            setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
        }
        #endif
    }

    #if DEBUG
    /// `-docsPrototypeCompose <text>`: once the caret is placed, composes `text` as an input method
    /// does (setMarkedText), for the screenshots where the simulator has no Japanese keyboard.
    private static var composeOnce: String? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-docsPrototypeCompose"), flag + 1 < arguments.count else { return nil }
        return arguments[flag + 1]
    }()
    #endif

    // MARK: Caret and selection

    private func drawSelection() {
        guard !geometry.pages.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let path = UIBezierPath()
        if !session.isCollapsed {
            // WordCraft's own rectangles; the two-caret approximation only when it gave none.
            var pieces = session.selectionRects
            if pieces.isEmpty, let a = session.anchorCaret, let b = session.focusCaret {
                pieces = DocsSelectionRects.rects(from: a, to: b, columns: { [session] _ in session.column }, margins: { [session] _ in session.margins })
            }
            for piece in pieces where piece.page < geometry.pages.count {
                path.append(UIBezierPath(rect: geometry.viewRect(piece.rect, page: piece.page)))
            }
        }
        selectionLayer.path = path.cgPath
        drawPictureFrame()
        if let caret = session.focusCaret, caret.page < geometry.pages.count {
            var rect = geometry.viewRect(caret.rect, page: caret.page)
            rect.size.width = 2
            accessibilityLabel = marked.text.map { "Composing \($0)" } ?? "Document"
            if marked.isActive {
                drawMarked(at: rect)
                rect.origin.x = markedLabel.frame.maxX
            } else {
                markedLabel.isHidden = true
            }
            caretLayer.frame = rect
            caretLayer.isHidden = !(isFirstResponder && session.isCollapsed)
            blink()
        } else {
            caretLayer.isHidden = true
        }
    }

    /// The selected picture's frame (in the drag's width while resizing) and its corner handle.
    private func drawPictureFrame() {
        guard let picture = session.selectedPicture, picture.page < geometry.pages.count else {
            pictureFrameLayer.path = nil
            resizeHandleLayer.isHidden = true
            return
        }
        var frame = geometry.viewRect(picture.frame, page: picture.page)
        if let width = resizePreviewWidth, frame.width > 0 {
            frame = CGRect(x: frame.minX, y: frame.minY, width: width, height: frame.height * width / frame.width)
        }
        pictureFrameLayer.path = UIBezierPath(rect: frame).cgPath
        resizeHandleLayer.isHidden = false
        resizeHandleLayer.frame = CGRect(x: frame.maxX - Self.handleSize / 2, y: frame.maxY - Self.handleSize / 2,
                                         width: Self.handleSize, height: Self.handleSize)
    }

    /// Whether the press or the resize drag may start (DocsGestureGate).
    fileprivate func ownGestureShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        // A finger or a fling moving the page (zoomed in, both ways) isn't a press that selects.
        if recognizer === pressRecognizer { return !isDragging && !isDecelerating }
        guard recognizer === resizeRecognizer else { return true }
        // The resize drag starts only on the handle; anywhere else one finger scrolls the page.
        guard !resizeHandleLayer.isHidden else { return false }
        let point = recognizer.location(in: content)
        return resizeHandleLayer.frame.insetBy(dx: -14, dy: -14).contains(point)
    }

    @objc private func resized(_ recognizer: UIPanGestureRecognizer) {
        guard let picture = session.selectedPicture else { return }
        let frame = geometry.viewRect(picture.frame, page: picture.page)
        let width = max(24, frame.width + recognizer.translation(in: content).x)
        switch recognizer.state {
        case .changed:
            resizePreviewWidth = width
            drawSelection()
        case .ended:
            resizePreviewWidth = nil
            let column = session.column.upperBound - session.column.lowerBound
            session.resizeSelectedPicture(toWidth: Double(min(width / max(geometry.zoom, 0.01), column)))
        default:
            resizePreviewWidth = nil
            drawSelection()
        }
    }

    private func blink() {
        caretLayer.removeAnimation(forKey: "blink")
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [1, 1, 0, 0]
        animation.keyTimes = [0, 0.5, 0.5, 1]
        animation.duration = 1
        animation.repeatCount = .infinity
        animation.beginTime = CACurrentMediaTime() + 0.5
        caretLayer.add(animation, forKey: "blink")
    }

    /// The composition, underlined at the caret (the document's text isn't reflowed around it until commit).
    private func drawMarked(at caret: CGRect) {
        guard let text = marked.text else { return }
        let size = max(10, caret.height * 0.78)
        let string = NSMutableAttributedString(string: text, attributes: [
            // style: exception (Document and canvas content: composing text drawn at the caret's size on the page)
            .font: UIFont.systemFont(ofSize: size), .foregroundColor: paperInk,
            .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: paperInk,
        ])
        let selected = marked.selected
        if selected.length > 0, NSMaxRange(selected) <= string.length {
            string.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: selected)
        }
        markedLabel.attributedText = string
        markedLabel.backgroundColor = paper
        markedLabel.isHidden = false
        let fitted = markedLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: caret.height))
        markedLabel.frame = CGRect(x: caret.minX, y: caret.minY, width: fitted.width + 2, height: caret.height)
    }

    // MARK: Gestures

    private func pagePoint(_ recognizer: UIGestureRecognizer) -> (page: Int, point: CGPoint)? {
        geometry.pagePoint(at: recognizer.location(in: content))
    }

    /// Handwriting lands where the Pencil starts writing: this view answers text positions from the caret alone
    /// (`closestPosition(to:)`), so the caret moves there first. The session runs the tap before the text that follows.
    func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool {
        if !isFirstResponder { _ = becomeFirstResponder() }
        onBeganEditing?()
        commitMarked()
        if let hit = geometry.pagePoint(at: location) { session.tap(page: hit.page, at: hit.point) }
        return true
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        tap(at: recognizer.location(in: self))
    }

    /// A one-finger tap at `point` (this view's coordinates, at any zoom).
    func tap(at point: CGPoint) {
        let wasFirst = isFirstResponder
        if !isFirstResponder { _ = becomeFirstResponder() }
        onBeganEditing?()
        guard let hit = geometry.pagePoint(at: point) else { return }
        commitMarked()
        // A tap on the selection shows the edit menu (Cut, Copy, Paste), as UITextView does; elsewhere it places the caret.
        if wasFirst, !session.isCollapsed, selectionContains(hit) {
            showEditMenu(at: point)
            return
        }
        // A tap on a picture selects it and shows its menu (review I-9).
        defer {
            Task { [weak self] in
                await self?.session.idle()
                if self?.session.selectedPicture != nil { self?.showEditMenu(at: point) }
            }
        }
        // A tap on the caret shows Paste, Select and Select All.
        if wasFirst, session.isCollapsed, let caret = session.focusCaret, caret.page == hit.page,
           abs(caret.x - hit.point.x) < 12, hit.point.y >= caret.top - 4, hit.point.y <= caret.top + caret.height + 4 {
            showEditMenu(at: point)
            return
        }
        editMenu.dismissMenu()
        session.tap(page: hit.page, at: hit.point)
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        if !isFirstResponder { _ = becomeFirstResponder() }
        onBeganEditing?()
        guard let hit = pagePoint(recognizer) else { return }
        commitMarked()
        session.selectWord(page: hit.page, at: hit.point)
        let point = recognizer.location(in: self)
        Task { [weak self] in
            await self?.session.idle()
            self?.showEditMenu(at: point)
        }
    }

    // MARK: The pointer and the secondary click (SPEC "Wide layout, ribbon, shortcuts and pointer" 8)

    /// What is under the pointer: the page's text (its margins included), the grey canvas beside, above or
    /// below the pages, the selected picture, or its resize handle.
    enum PointerTarget: Equatable { case text, canvas, picture, pictureHandle }

    /// The handle's hit circle: 22 pt across, on the selected picture's bottom-right corner.
    static let handleHitRadius: CGFloat = 11

    /// What is under `point` (this view's coordinates).
    func pointerTarget(at point: CGPoint) -> PointerTarget {
        if let picture = session.selectedPicture, picture.page < geometry.pages.count {
            let frame = geometry.viewRect(picture.frame, page: picture.page)
            if hypot(point.x - frame.maxX, point.y - frame.maxY) <= Self.handleHitRadius { return .pictureHandle }
            if frame.contains(point) { return .picture }
        }
        for page in geometry.pages.indices where geometry.frame(of: page).contains(point) { return .text }
        return .canvas
    }

    /// A page point (page points) in this view's coordinates.
    func viewPoint(_ point: CGPoint, page: Int) -> CGPoint {
        geometry.viewRect(CGRect(origin: point, size: .zero), page: page).origin
    }

    /// The pages' zoom on screen (the fit to the width, times Make Larger / Smaller).
    var pageZoom: CGFloat { geometry.zoom }

    /// The I-beam's length: a line of body text (11 pt Normal) as drawn now. Not the caret's height, which is a
    /// picture's on a picture's line.
    var pointerBeamLength: CGFloat { 11 * 1.2 * geometry.zoom }

    func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest,
                            defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        let target = pointerTarget(at: request.location)
        // A small region per target, so moving onto another target asks again.
        let rect = CGRect(x: request.location.x - 2, y: request.location.y - 2, width: 4, height: 4)
        return UIPointerRegion(rect: rect, identifier: "\(target)" as NSString)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        switch pointerTarget(at: CGPoint(x: region.rect.midX, y: region.rect.midY)) {
        case .text:
            return UIPointerStyle(shape: .verticalBeam(length: pointerBeamLength), constrainedAxes: [])
        case .pictureHandle:
            // The diagonal resize pointer (plan ruling 14: the only resize pointer, since columns can't be resized).
            let size = Self.handleHitRadius * 2
            let style = UIPointerStyle(shape: .roundedRect(CGRect(x: -size / 2, y: -size / 2, width: size, height: size),
                                                           radius: size / 2), constrainedAxes: [])
            style.accessories = [.arrow(.topLeft), .arrow(.bottomRight)]
            return style
        case .canvas, .picture:
            return nil
        }
    }

    /// A secondary click: recognized on the button's press, never cancelling the touches (the platform's own
    /// handling still sees them).
    private(set) lazy var secondaryClickRecognizer: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer()
        recognizer.buttonMaskRequired = .secondary
        // Only a pointer's click: a finger's touch has no button mask, so it would take the page's own taps.
        recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        recognizer.cancelsTouchesInView = false
        return recognizer
    }()

    @objc private func secondaryClicked(_ recognizer: UITapGestureRecognizer) {
        secondaryClick(at: recognizer.location(in: self))
    }

    /// A secondary click (plan ruling 15): on the selected picture or its handle, the picture's menu (Alt Text,
    /// Replace, Delete, then the platform's actions); on text the caret moves there unless the click is inside the
    /// selection, then the text menu opens; on the canvas nothing.
    func secondaryClick(at point: CGPoint) {
        switch pointerTarget(at: point) {
        case .picture, .pictureHandle:
            if !isFirstResponder { _ = becomeFirstResponder() }
            showEditMenu(at: point)
        case .text:
            if !isFirstResponder { _ = becomeFirstResponder() }
            guard let hit = geometry.pagePoint(at: point) else { return }
            if !selectionContains(hit) {
                commitMarked()
                session.tap(page: hit.page, at: hit.point)
            }
            Task { [weak self] in
                await self?.session.idle()
                self?.showEditMenu(at: point)
            }
        case .canvas:
            break
        }
    }

    // MARK: Edit menu and clipboard (C-1)

    private lazy var editMenu = UIEditMenuInteraction(delegate: self)

    /// Whether a page point is inside WordCraft's selection rectangles.
    private func selectionContains(_ hit: (page: Int, point: CGPoint)) -> Bool {
        session.selectionRects.contains { $0.page == hit.page && $0.rect.insetBy(dx: -4, dy: -4).contains(hit.point) }
    }

    /// Shows the system edit menu at a point of the view; its items are the responder's actions.
    func showEditMenu(at point: CGPoint) {
        guard isFirstResponder else { return }
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: "docs.canvas.edit", sourcePoint: point))
    }

    /// What a picture's menu asks the editor for (review I-9).
    enum PictureAction { case altText, replaceWithPhoto, replaceFromFiles, delete }
    /// The editor presents the alt text field or a picker (OfficeEditorModel.pictureRequest).
    var onPictureAction: ((PictureAction) -> Void)?

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard session.selectedPicture != nil else {
            // In a table, its seven commands follow the platform's actions (as the old editor's cell menu had them).
            guard session.inTable, let editor else { return UIMenu(children: suggestedActions) }
            let table = OfficeEditorModel.TableCommand.allCases.map { command in
                UIAction(title: command.title, attributes: command == .deleteTable ? .destructive : []) { [weak editor] _ in
                    editor?.run(command)
                }
            }
            return UIMenu(children: suggestedActions + [UIMenu(title: "", options: .displayInline, children: table)])
        }
        // A selected picture: its own actions, as the old editor's picture menu.
        let act = { [weak self] (action: PictureAction) in self?.onPictureAction?(action) }
        let picture: [UIMenuElement] = [
            UIAction(title: AppLocalized("Alt Text"), image: UIImage(systemName: "text.below.photo")) { _ in act(.altText) },
            UIMenu(title: AppLocalized("Replace"), image: UIImage(systemName: "photo.on.rectangle"), children: [
                UIAction(title: AppLocalized("Photo Library"), image: UIImage(systemName: "photo")) { _ in act(.replaceWithPhoto) },
                UIAction(title: AppLocalized("Files"), image: UIImage(systemName: "folder")) { _ in act(.replaceFromFiles) },
            ]),
            UIAction(title: AppLocalized("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in act(.delete) },
        ]
        return UIMenu(children: picture + suggestedActions)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(copy(_:)), #selector(cut(_:)):
            return !session.isCollapsed && !marked.isActive
        case #selector(paste(_:)):
            let board = UIPasteboard.general
            return board.hasStrings || board.hasImages || board.contains(pasteboardTypes: [UTType.html.identifier, UTType.rtf.identifier])
        case #selector(selectAll(_:)), #selector(select(_:)):
            return session.engine != nil
        default:
            // ⌘B, ⌘I, ⌘U and ⌘F from iPadOS's main menu run the editor's commands, as their buttons do.
            if let command = OfficeKeyCommands.command(forStandardAction: action) {
                return editor?.canPerform(command) == true && !marked.isActive
            }
            return super.canPerformAction(action, withSender: sender)
        }
    }

    override func toggleBoldface(_ sender: Any?) { standardAction(#selector(toggleBoldface(_:))) }
    override func toggleItalics(_ sender: Any?) { standardAction(#selector(toggleItalics(_:))) }
    override func toggleUnderline(_ sender: Any?) { standardAction(#selector(toggleUnderline(_:))) }
    override func find(_ sender: Any?) { standardAction(#selector(find(_:))) }
    override func findAndReplace(_ sender: Any?) { standardAction(#selector(findAndReplace(_:))) }

    /// A standard action's command, run as its key runs it (one press delivered by both paths runs once).
    private func standardAction(_ action: Selector) {
        guard !marked.isActive, let command = OfficeKeyCommands.command(forStandardAction: action) else { return }
        OfficeKeyCommands.run(command, on: editor, via: .standardAction)
    }

    override func copy(_ sender: Any?) {
        Task { [session] in
            if let text = try? await session.copySelection() { UIPasteboard.general.string = text }
        }
    }

    override func cut(_ sender: Any?) {
        Task { [session] in
            if let text = try? await session.cutSelection() { UIPasteboard.general.string = text }
        }
    }

    override func paste(_ sender: Any?) {
        commitMarked()
        let board = UIPasteboard.general
        let html = board.data(forPasteboardType: UTType.html.identifier).flatMap { String(data: $0, encoding: .utf8) }
        let rtf = board.data(forPasteboardType: UTType.rtf.identifier).flatMap { String(data: $0, encoding: .utf8) }
        let clipboard = DocsCanvasSession.Clipboard(html: html, rtf: rtf, text: board.string)
        // A picture alone (a screenshot, a copied photo) goes in as a picture, at most the column's width.
        if clipboard.isEmpty, let image = board.image, let data = image.pngData() {
            let column = session.column.upperBound - session.column.lowerBound
            session.apply(.picture(data, width: Double(min(image.size.width, column))))
            return
        }
        session.paste(clipboard)
    }

    override func select(_ sender: Any?) {
        guard let caret = session.focusCaret else { return }
        session.selectWord(page: caret.page, at: CGPoint(x: caret.x, y: caret.top + caret.height / 2))
    }

    override func selectAll(_ sender: Any?) {
        session.perform(.selectAll)
    }

    @objc private func pressed(_ recognizer: UILongPressGestureRecognizer) {
        guard let hit = pagePoint(recognizer) else { return }
        switch recognizer.state {
        case .began:
            onBeganEditing?()
            commitMarked()
            dragStart = hit
            session.tap(page: hit.page, at: hit.point)
        case .changed:
            if let start = dragStart { session.drag(from: start, to: hit) }
        case .ended:
            if let start = dragStart { session.drag(from: start, to: hit) }
            dragStart = nil
            // The selection a press made gets the edit menu, as in a text view.
            let point = recognizer.location(in: self)
            Task { [weak self] in
                await self?.session.idle()
                self?.showEditMenu(at: point)
            }
        default:
            dragStart = nil
        }
    }

    // MARK: Responder

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { session.setDark(traitCollection.userInterfaceStyle == .dark) }
        // A pinch cut short never leaves the scroll view's pan off: one finger always scrolls the page.
        if pinchStart == nil, !panGestureRecognizer.isEnabled { panGestureRecognizer.isEnabled = true }
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        drawSelection()
        focusChanged()
        return became
    }

    override func resignFirstResponder() -> Bool {
        commitMarked()
        // The selection's Cut / Copy menu goes with the focus: left up, it covers the page under whatever took the focus
        // (Ask Senko's panel opening on the selection, phase 5 Task 4).
        editMenu.dismissMenu()
        let resigned = super.resignFirstResponder()
        drawSelection()
        focusChanged()
        return resigned
    }

    /// Tells the editor whether the page holds the focus, after this pass (focus changes can come mid-update).
    private func focusChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let editor = self.editor, editor.pageFocused != self.isFirstResponder else { return }
            editor.pageFocused = self.isFirstResponder
        }
    }

    /// The editor whose commands the shortcuts run (`OfficeKeyCommands`), set by the screen.
    weak var editor: OfficeEditorModel?

    override var keyCommands: [UIKeyCommand]? {
        // The page's shortcuts (SPEC "Wide layout, ribbon, shortcuts and pointer" 7): each runs what its button runs.
        var commands = OfficeKeyCommands.commands(scope: .anywhere, model: editor)
        // In a table, Tab and Shift+Tab go to the next and previous cell (SPEC.md "Table editing").
        if session.inTable { commands += OfficeKeyCommands.commands(scope: .cell, model: editor) }
        let larger = UIKeyCommand(title: AppLocalized("Make Larger"), action: #selector(makeLarger), input: "+", modifierFlags: .command)
        let smaller = UIKeyCommand(title: AppLocalized("Make Smaller"), action: #selector(makeSmaller), input: "-", modifierFlags: .command)
        commands += [larger, smaller]
        for input in [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow] {
            for flags: UIKeyModifierFlags in [[], .shift] {
                let command = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(arrow(_:)))
                command.wantsPriorityOverSystemBehavior = true
                commands.append(command)
            }
        }
        return commands
    }

    /// A shortcut's command (its `propertyList`), run as its button runs it; nothing while marked text is active.
    @objc func performOfficeShortcut(_ sender: Any?) {
        guard !marked.isActive, let command = OfficeKeyCommands.command(of: sender) else { return }
        OfficeKeyCommands.run(command, on: editor, via: .keyCommand)
    }

    @objc private func arrow(_ sender: UIKeyCommand) {
        guard !marked.isActive else { return }
        let id = switch sender.input {
        case UIKeyCommand.inputLeftArrow: "caret.left" // direction: absolute (key command id for the physical arrow key, not a symbol)
        case UIKeyCommand.inputRightArrow: "caret.right" // direction: absolute (key command id for the physical arrow key, not a symbol)
        case UIKeyCommand.inputUpArrow: "caret.up"
        default: "caret.down"
        }
        session.move(id, extend: sender.modifierFlags.contains(.shift))
    }

    private func commitMarked() {
        guard let text = marked.commit() else { return }
        inputDelegate?.textWillChange(self)
        session.insert(text)
        inputDelegate?.textDidChange(self)
        drawSelection()
    }

    // MARK: UIKeyInput

    var hasText: Bool { true }

    func insertText(_ text: String) {
        guard !session.askLocked else { return }
        inputDelegate?.textWillChange(self)
        let committed = marked.isActive ? marked.insert(text) : text
        session.insert(committed)
        inputDelegate?.textDidChange(self)
        drawSelection()
    }

    func deleteBackward() {
        inputDelegate?.textWillChange(self)
        if !marked.deleteBackward() { session.backspace() }
        inputDelegate?.textDidChange(self)
        drawSelection()
    }

    // Text traits: no autocorrection or smart punctuation (they replace text through ranges the
    // prototype only approximates).
    var autocorrectionType: UITextAutocorrectionType = .no
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var inlinePredictionType: UITextInlinePredictionType = .no

    // MARK: UITextInput

    private func position(_ pos: DocsPos, marked offset: Int? = nil) -> DocsTextPosition { DocsTextPosition(pos, marked: offset) }

    var selectedTextRange: UITextRange? {
        get {
            if marked.isActive {
                let s = marked.selected
                return DocsTextRange(position(session.focus, marked: s.location), position(session.focus, marked: NSMaxRange(s)))
            }
            return DocsTextRange(position(session.selectionStart), position(session.selectionEnd))
        }
        set {
            guard !marked.isActive, let range = newValue as? DocsTextRange else { return }
            session.select(anchor: range.from.pos, focus: range.to.pos)
        }
    }

    var markedTextRange: UITextRange? {
        guard let text = marked.text else { return nil }
        return DocsTextRange(position(session.focus, marked: 0), position(session.focus, marked: (text as NSString).length))
    }

    var markedTextStyle: [NSAttributedString.Key: Any]?

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        // Ask Senko holds the document: nothing typed starts a composition (DocsCanvasSession.askLocked).
        guard !session.askLocked else { return }
        inputDelegate?.textWillChange(self)
        marked.set(markedText ?? "", selected: selectedRange)
        inputDelegate?.textDidChange(self)
        drawSelection()
    }

    func unmarkText() { commitMarked() }

    var beginningOfDocument: UITextPosition { position(session.textIndex.start) }
    var endOfDocument: UITextPosition { position(session.textIndex.end) }

    func text(in range: UITextRange) -> String? {
        guard let range = range as? DocsTextRange else { return nil }
        if let a = range.from.marked, let b = range.to.marked, let text = marked.text as NSString? {
            let lower = min(a, b, text.length), upper = min(max(a, b), text.length)
            return text.substring(with: NSRange(location: lower, length: upper - lower))
        }
        return session.textIndex.text(from: range.from.pos, to: range.to.pos)
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard let range = range as? DocsTextRange else { return }
        session.select(anchor: range.from.pos, focus: range.to.pos)
        session.insert(text)
    }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let a = fromPosition as? DocsTextPosition, let b = toPosition as? DocsTextPosition else { return nil }
        return DocsTextRange(a, b)
    }

    private func linear(_ position: DocsTextPosition) -> Int { session.textIndex.offset(of: position.pos) + (position.marked ?? 0) }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let position = position as? DocsTextPosition else { return nil }
        if let inMarked = position.marked, let text = marked.text {
            let next = inMarked + offset
            return (0...(text as NSString).length).contains(next) ? DocsTextPosition(position.pos, marked: next) : nil
        }
        let target = linear(position) + offset
        guard (0...session.textIndex.length).contains(target) else { return nil }
        return self.position(session.textIndex.position(at: target))
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left: self.position(from: position, offset: -offset)
        case .right: self.position(from: position, offset: offset)
        default: nil
        }
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        guard let a = position as? DocsTextPosition, let b = other as? DocsTextPosition else { return .orderedSame }
        if a.pos != b.pos { return a.pos < b.pos ? .orderedAscending : .orderedDescending }
        let (x, y) = (a.marked ?? 0, b.marked ?? 0)
        return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        guard let a = from as? DocsTextPosition, let b = toPosition as? DocsTextPosition else { return 0 }
        return linear(b) - linear(a)
    }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        guard let range = range as? DocsTextRange else { return nil }
        return direction == .left || direction == .up ? range.from : range.to
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let position = position as? DocsTextPosition else { return nil }
        let other = self.position(from: position, in: direction, offset: 1) as? DocsTextPosition ?? position
        return compare(position, to: other) == .orderedAscending ? DocsTextRange(position, other) : DocsTextRange(other, position)
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection { .leftToRight }
    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    func firstRect(for range: UITextRange) -> CGRect {
        if marked.isActive, !markedLabel.isHidden { return convert(markedLabel.frame, from: content) }
        return caretRect(for: range.start)
    }

    func caretRect(for position: UITextPosition) -> CGRect {
        guard let caret = session.focusCaret, caret.page < geometry.pages.count else { return .zero }
        var rect = geometry.viewRect(caret.rect, page: caret.page)
        rect.size.width = 2
        return convert(rect, from: content)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }

    func closestPosition(to point: CGPoint) -> UITextPosition? { position(session.focus) }
    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.start }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }
}

/// One paragraph for VoiceOver; activating it puts the caret at its start.
final class DocsParagraphElement: UIAccessibilityElement {
    var block = 0
    /// The line's start and end in its paragraph (UTF-8 offsets).
    var start = 0
    var end = 0
    weak var session: DocsCanvasSession?

    /// Activating a line puts the caret at its start (the keyboard comes up for typing there).
    override func accessibilityActivate() -> Bool {
        session?.placeCaret(atBlock: block, offset: start)
        (accessibilityContainer as? UIView)?.becomeFirstResponder()
        return true
    }

    func moveCaretToEnd() -> Bool {
        session?.placeCaret(atBlock: block, offset: end)
        (accessibilityContainer as? UIView)?.becomeFirstResponder()
        return true
    }
}

/// The press's and the resize drag's delegate: they start only when the canvas says so (ownGestureShouldBegin).
private final class DocsGestureGate: NSObject, UIGestureRecognizerDelegate {
    weak var canvas: DocsCanvasView?

    init(canvas: DocsCanvasView) { self.canvas = canvas }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        canvas?.ownGestureShouldBegin(gestureRecognizer) ?? false
    }
}

/// Lets the pinch recognize alongside the scroll view's own pan.
private final class DocsSimultaneousGestures: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Only the scroll view's own pan: the pinch must not also start a press, a drag-select or a picture resize.
        other === (gestureRecognizer.view as? UIScrollView)?.panGestureRecognizer
    }
}
