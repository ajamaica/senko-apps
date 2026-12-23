import Combine
import SwiftUI
import UIKit

/// The terminal screen: renders an emulator's active buffer, reports the grid
/// size that fits, and handles selection, copy, paste, links and taps.
///
/// Rendering follows the emulator's `version` on the main run loop (several
/// changes in one turn render once), never SwiftUI updates. The canvas only
/// reports sizes; resizing the emulator and the guest TTY is the host's job.
struct TerminalCanvasView: UIViewRepresentable {
    let emulator: TerminalEmulator
    var onResize: ((Int, Int) -> Void)? = nil
    var onPaste: ((Data) -> Void)? = nil
    var onTap: (() -> Void)? = nil
    var onDoubleTap: (() -> Void)? = nil
    /// Height at the bottom covered by the keyboard. The grid keeps its size;
    /// the content gets this much extra room so its end can scroll into view.
    var bottomObstruction: CGFloat = 0

    func makeUIView(context: Context) -> TerminalCanvasHostView {
        let view = TerminalCanvasHostView(emulator: emulator)
        view.keepsLeftToRight() // a terminal grid: columns run left to right in every language
        return view
    }

    func updateUIView(_ view: TerminalCanvasHostView, context: Context) {
        view.emulator = emulator
        view.onResize = onResize
        view.onPaste = onPaste
        view.onTap = onTap
        view.onDoubleTap = onDoubleTap
        view.bottomObstruction = bottomObstruction
    }
}

/// UIKit side of `TerminalCanvasView`.
///
/// A scroll view spans the whole document. The text view inside it does not
/// scroll: it holds the window of lines near the viewport and sits at their
/// position in the document, so the text system only ever sees those lines.
final class TerminalCanvasHostView: UIView, UITextViewDelegate, UIGestureRecognizerDelegate {
    static let padding: CGFloat = 16
    /// Bounds must hold still this long before a new grid size is reported,
    /// so a keyboard or rotation animation does not storm the guest with SIGWINCH.
    static let resizeDebounce: TimeInterval = 0.4

    let scrollView = UIScrollView()
    let textView = TerminalTextView()
    private let cursorView = TerminalCursorView()
    private let metrics = TerminalCellMetrics.shared
    private let document = TerminalTextDocument(styler: TerminalTextStyler())

    var emulator: TerminalEmulator {
        didSet { if emulator !== oldValue { bind() } }
    }
    var onResize: ((Int, Int) -> Void)?
    var onPaste: ((Data) -> Void)? {
        didSet { textView.onPaste = onPaste }
    }
    var onTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    var bottomObstruction: CGFloat = 0 {
        didSet {
            guard bottomObstruction != oldValue, bottomObstruction.isFinite else { return }
            let atBottom = isAtBottom
            scrollView.contentInset.bottom = max(0, bottomObstruction)
            scrollView.verticalScrollIndicatorInsets.bottom = max(0, bottomObstruction)
            if atBottom, !isInBackground { scrollToBottom() }
        }
    }

    private var versionObserver: AnyCancellable?
    private var renderScheduled = false
    private var lastRenderEnd: CFTimeInterval = 0
    private var lastRenderCost: CFTimeInterval = 0
    private var hasRendered = false
    /// Last document line with something to show: the cursor's row or the
    /// lowest row drawn on, whichever is lower. Following keeps this line in
    /// view; on a short screen it can be far above the grid's last row.
    private var contentEndLine = 0
    private var isRendering = false
    /// Renders that drew, for checking that bursts coalesce.
    private(set) var renderCount = 0
    private var containerCols = 0
    private var lastLayoutSize: CGSize = .zero
    private var lastReportedSize: (cols: Int, rows: Int)?
    private var resizeTimer: Timer?

    /// The app is in the background. Nothing here is visible then, and iOS lays the window out at other sizes for the
    /// app switcher (on iPhone Duo at the other display's) and ends an app whose main thread is late with that. So
    /// the screen holds still: no renders, no scrolling, no new grid size. The emulator keeps taking output.
    private var isInBackground: Bool
    /// The output was being followed when the app left, so it is followed again on the return, whatever size the
    /// window comes back with. Cleared once the app is active.
    private var followsOnReturn = false
    private var appObservers = Set<AnyCancellable>()

    init(emulator: TerminalEmulator, notifications: NotificationCenter = .default,
         isInBackground: Bool = UIApplication.shared.applicationState == .background) {
        self.emulator = emulator
        self.isInBackground = isInBackground
        super.init(frame: .zero)
        backgroundColor = TerminalPalette.defaultBackground

        scrollView.frame = bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.backgroundColor = TerminalPalette.defaultBackground
        scrollView.indicatorStyle = .white
        scrollView.alwaysBounceVertical = true
        scrollView.delaysContentTouches = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.delegate = self
        addSubview(scrollView)

        textView.textContainerInset = UIEdgeInsets(top: 0, left: Self.padding, bottom: 0, right: Self.padding)
        textView.delegate = self
        textView.onSelectAll = { [weak self] in self?.loadWholeDocument() }
        scrollView.addSubview(textView)

        cursorView.isUserInteractionEnabled = false
        scrollView.addSubview(cursorView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        singleTap.require(toFail: doubleTap)
        for gesture in [doubleTap, singleTap] {
            gesture.cancelsTouchesInView = false
            gesture.delegate = self
            scrollView.addGestureRecognizer(gesture)
        }
        observeApp(notifications)
        bind()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func bind() {
        versionObserver = emulator.$version.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRender() }
        }
        scheduleRender()
    }

    // MARK: Background

    private func observeApp(_ notifications: NotificationCenter) {
        func on(_ name: Notification.Name, _ action: @escaping @MainActor (TerminalCanvasHostView) -> Void) {
            notifications.publisher(for: name)
                .sink { [weak self] _ in MainActor.assumeIsolated { if let self { action(self) } } }
                .store(in: &appObservers)
        }
        on(UIApplication.didEnterBackgroundNotification) { $0.appLeft() }
        on(UIApplication.willEnterForegroundNotification) { $0.appReturned() }
        on(UIApplication.didBecomeActiveNotification) { $0.appReturned(); $0.followsOnReturn = false }
    }

    private func appLeft() {
        guard !isInBackground else { return }
        followsOnReturn = hasRendered && isAtBottom
        isInBackground = true
        // A size measured on the way out may already be a switcher snapshot's.
        resizeTimer?.invalidate()
        resizeTimer = nil
    }

    /// Draws what arrived meanwhile, at the size the window has now.
    private func appReturned() {
        guard isInBackground else { return }
        isInBackground = false
        lastLayoutSize = .zero
        setNeedsLayout()
        scheduleRender()
    }

    // MARK: Rendering

    /// Shortest time between two renders, so a flood of output spends the
    /// main thread on parsing and input rather than on frames nobody sees.
    static let minRenderInterval: TimeInterval = 1.0 / 60
    /// Longest time a render can be held back, so output never looks stuck.
    static let maxRenderInterval: TimeInterval = 0.25

    /// Renders that turn out slow are spaced further apart, keeping their
    /// share of the main thread to about a quarter.
    private var renderInterval: TimeInterval {
        min(max(Self.minRenderInterval, 3 * lastRenderCost), Self.maxRenderInterval)
    }

    /// Coalesces every version change into one render, run by the main run
    /// loop (so it also runs inside nested run loops).
    private func scheduleRender() {
        guard !renderScheduled, !isInBackground else { return }
        renderScheduled = true
        let wait = renderInterval - (CACurrentMediaTime() - lastRenderEnd)
        if wait > 0.002 {
            let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.runScheduledRender() }
            }
            RunLoop.main.add(timer, forMode: .common)
        } else {
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.runScheduledRender() }
            }
        }
    }

    private func runScheduledRender() {
        renderScheduled = false
        renderNow()
    }

    /// While text is selected the screen holds still, so the selection keeps
    /// pointing at what the user chose. The latest state is drawn as soon as
    /// the selection is cleared.
    var isFrozenBySelection: Bool { textView.selectedRange.length > 0 }

    func renderNow() {
        guard !isRendering, !isFrozenBySelection, !isInBackground else { return }
        isRendering = true
        defer { isRendering = false }
        let started = CACurrentMediaTime()
        let follow = !hasRendered || followsOnReturn || isAtBottom
        if containerCols != emulator.cols {
            // One spare cell so rounding never wraps a full row.
            containerCols = emulator.cols
            textView.textContainer.size = CGSize(width: CGFloat(emulator.cols + 1) * metrics.cellWidth,
                                                 height: .greatestFiniteMagnitude)
        }
        editStorage { document.update(from: emulator.activeBuffer, storage: $0, follow: follow) }
        contentEndLine = document.gridStartLine + Self.lastShownRow(in: emulator.activeBuffer)
        hasRendered = true
        renderCount += 1
        syncDocumentGeometry()
        if follow {
            scrollToBottom()
        } else {
            // Stay on the same text while old lines fall off the front.
            let y = scrollView.contentOffset.y - CGFloat(document.droppedLines) * metrics.cellHeight
            let clamped = min(max(y, 0), maxOffsetY)
            if clamped != scrollView.contentOffset.y {
                scrollView.setContentOffset(CGPoint(x: 0, y: clamped), animated: false)
            }
            keepWindowOnViewport()
        }
        updateCursor()
        lastRenderEnd = CACurrentMediaTime()
        lastRenderCost = lastRenderEnd - started
    }

    private func editStorage(_ edit: (NSTextStorage) -> Void) {
        let storage = textView.textStorage
        storage.beginEditing()
        edit(storage)
        storage.endEditing()
    }

    /// Sizes the document and places the rendered lines at their position in it.
    private func syncDocumentGeometry() {
        let cell = metrics.cellHeight
        let size = CGSize(width: bounds.width,
                          height: max(Self.padding + CGFloat(document.lineCount) * cell, bounds.height))
        if scrollView.contentSize != size { scrollView.contentSize = size }
        let frame = CGRect(x: 0, y: Self.padding + CGFloat(document.window.lowerBound) * cell,
                           width: bounds.width, height: CGFloat(document.window.count) * cell)
        if textView.frame != frame { textView.frame = frame }
    }

    /// Document lines the viewport shows, at least one.
    private var visibleLines: Range<Int> {
        let cell = metrics.cellHeight
        let lines = document.lineCount
        let y = scrollView.contentOffset.y - Self.padding
        let top = y.isFinite ? Int(max(0, min(y / cell, CGFloat(lines)))) : 0
        let count = Int((bounds.height / cell).rounded(.up)) + 1
        return top..<max(top + 1, min(top + count, lines))
    }

    /// Moves the window when the viewport nears its edge. A selection is kept
    /// on its text by growing the window instead of moving it.
    private func keepWindowOnViewport() {
        // These edits can scroll; that must not start another one.
        let wasRendering = isRendering
        isRendering = true
        defer { isRendering = wasRendering }
        let visible = visibleLines
        if isFrozenBySelection {
            guard document.needsMove(for: visible) else { return }
            extendWindow(covering: visible)
        } else if document.needsMove(for: visible) || document.isOversized {
            editStorage { document.moveWindow(covering: visible, storage: $0) }
            syncDocumentGeometry()
        }
    }

    private func extendWindow(covering lines: Range<Int>) {
        let selection = textView.selectedRange
        var inserted = 0
        editStorage { inserted = document.extendWindow(covering: lines, storage: $0) }
        syncDocumentGeometry()
        textView.selectedRange = NSRange(location: selection.location + inserted, length: selection.length)
    }

    /// Select All covers the scrollback too. Only here is the whole document
    /// laid out, because the user asked for all of it.
    private func loadWholeDocument() {
        renderNow()
        isRendering = true
        defer { isRendering = false }
        extendWindow(covering: 0..<document.lineCount)
    }

    /// The cursor's row or the lowest grid row holding anything, whichever is lower.
    static func lastShownRow(in buffer: TerminalBuffer) -> Int {
        let cursor = min(max(buffer.cursorRow, 0), max(buffer.grid.count - 1, 0))
        for row in stride(from: buffer.grid.count - 1, to: cursor, by: -1)
        where buffer.grid[row].contains(where: { $0 != .blank }) {
            return row
        }
        return cursor
    }

    // MARK: Cursor

    private func updateCursor() {
        let buffer = emulator.activeBuffer
        cursorView.shape = emulator.cursorShape
        let x = Self.padding + CGFloat(buffer.cursorCol) * metrics.cellWidth
        let y = Self.padding + CGFloat(document.gridStartLine + buffer.cursorRow) * metrics.cellHeight
        cursorView.frame = CGRect(x: x, y: y, width: metrics.cellWidth, height: metrics.cellHeight)
        cursorView.isHidden = !emulator.cursorVisible || emulator.scrollOffset >= 1
        scrollView.bringSubviewToFront(cursorView)
    }

    // MARK: Scrolling

    private var maxOffsetY: CGFloat {
        max(0, scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height)
    }

    /// Offset that puts the content's last line just above whatever covers
    /// the bottom. Scrolling further only shows empty grid rows, so with the
    /// keyboard up a fresh prompt on the first row stays in view.
    private var followOffsetY: CGFloat {
        let visible = scrollView.bounds.height - scrollView.contentInset.bottom
        let end = Self.padding + CGFloat(contentEndLine + 1) * metrics.cellHeight
        return min(max(0, end - visible), maxOffsetY)
    }

    /// Following the output: the content's last line is in view.
    var isAtBottom: Bool { scrollView.contentOffset.y >= followOffsetY - 2 }

    func scrollToBottom() {
        scrollView.setContentOffset(CGPoint(x: 0, y: followOffsetY), animated: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView else { return }
        let back = Int(max(0, (followOffsetY - scrollView.contentOffset.y) / metrics.cellHeight).rounded(.down))
        if emulator.scrollOffset != back {
            emulator.scrollOffset = back
            cursorView.isHidden = !emulator.cursorVisible || emulator.scrollOffset >= 1
        }
        if hasRendered, !isRendering, !isInBackground { keepWindowOnViewport() }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        if !isFrozenBySelection, !isRendering { scheduleRender() }
    }

    // MARK: Size reporting

    override func layoutSubviews() {
        let atBottom = hasRendered && (followsOnReturn || isAtBottom)
        super.layoutSubviews()
        guard !isInBackground, bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        if hasRendered { syncDocumentGeometry() }
        if atBottom { scrollToBottom() }
        scheduleSizeReport()
    }

    /// A closed screen reports nothing: by then the guest's window size may
    /// belong to a newer screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            resizeTimer?.invalidate()
            resizeTimer = nil
        } else if lastLayoutSize != .zero {
            scheduleSizeReport()
        }
    }

    private func scheduleSizeReport() {
        resizeTimer?.invalidate()
        let timer = Timer(timeInterval: Self.resizeDebounce, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportSize() }
        }
        RunLoop.main.add(timer, forMode: .common)
        resizeTimer = timer
    }

    private func reportSize() {
        guard !isInBackground, bounds.width > 0, bounds.height > 0 else { return }
        let size = metrics.gridSize(fitting: CGSize(width: bounds.width - 2 * Self.padding,
                                                    height: bounds.height - Self.padding))
        if let last = lastReportedSize, last == size { return }
        lastReportedSize = size
        onResize?(size.cols, size.rows)
    }

    // MARK: Gestures and links

    @objc private func handleTap() {
        // Keep keyboard focus on the input view, not the text view.
        if textView.isFirstResponder { textView.resignFirstResponder() }
        onTap?()
    }

    @objc private func handleDoubleTap() {
        onDoubleTap?()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    /// A tap on a link opens the link instead of toggling the keyboard.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let point = gestureRecognizer.location(in: textView)
        guard textView.bounds.contains(point), let position = textView.closestPosition(to: point) else { return true }
        let index = textView.offset(from: textView.beginningOfDocument, to: position)
        guard index >= 0, index < textView.textStorage.length else { return true }
        return textView.textStorage.attribute(.link, at: index, effectiveRange: nil) == nil
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                  defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return defaultAction }
        return UIAction { _ in SenkoOpenURLBroker.shared.offer(url) }
    }
}

/// The selectable, non-editable text the terminal is drawn in. It is exactly
/// as tall as the lines it holds; scrolling is its host's.
final class TerminalTextView: UITextView {
    var onPaste: ((Data) -> Void)?
    /// Runs before Select All, so the text can hold everything to select.
    var onSelectAll: (() -> Void)?

    /// TextKit 1: every line has the fixed cell height, so line positions are
    /// exact, and edits at the end lay out only what changed.
    init() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = false
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = TerminalPalette.defaultBackground
        textColor = TerminalPalette.defaultForeground
        font = TerminalCellMetrics.shared.regular
        tintColor = TerminalPalette.selectionTint
        contentInsetAdjustmentBehavior = .never
        dataDetectorTypes = []
        writingToolsBehavior = .none
        textContainer.lineFragmentPadding = 0
        textContainer.widthTracksTextView = false
        textContainer.lineBreakMode = .byClipping
        linkTextAttributes = [
            .foregroundColor: TerminalPalette.selectionTint,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        accessibilityLabel = AppLocalized("Terminal output")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The edit menu offers Copy, Select All and, with text on the pasteboard, Paste.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(copy(_:)): selectedRange.length > 0
        case #selector(selectAll(_:)): textStorage.length > 0
        case #selector(paste(_:)): UIPasteboard.general.hasStrings
        default: false
        }
    }

    override func selectAll(_ sender: Any?) {
        onSelectAll?()
        super.selectAll(sender)
    }

    /// Copies the rendered text only (no fonts or colors).
    override func copy(_ sender: Any?) {
        let range = selectedRange
        guard range.length > 0, range.upperBound <= textStorage.length else { return }
        UIPasteboard.general.string = (textStorage.string as NSString).substring(with: range)
    }

    /// Sends the pasteboard text unchanged. Any selection is collapsed first,
    /// or the frozen screen would hide the pasted command's output.
    override func paste(_ sender: Any?) {
        selectedRange = NSRange(location: selectedRange.location, length: 0)
        guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
        onPaste?(Data(text.utf8))
    }
}

/// The cursor overlay, drawn from grid coordinates.
final class TerminalCursorView: UIView {
    var shape: CursorShape = .block {
        didSet { if shape != oldValue { setNeedsDisplay() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ rect: CGRect) {
        let fill: CGRect
        switch shape {
        case .block:
            // style: exception (Markdown and code: the terminal cursor drawn in the grid, white over the terminal palette)
            UIColor.white.withAlphaComponent(0.5).setFill()
            fill = bounds
        case .underline:
            // style: exception (Markdown and code: the terminal cursor drawn in the grid, white over the terminal palette)
            UIColor.white.setFill()
            fill = CGRect(x: 0, y: bounds.height - 2, width: bounds.width, height: 2)
        case .bar:
            // style: exception (Markdown and code: the terminal cursor drawn in the grid, white over the terminal palette)
            UIColor.white.setFill()
            fill = CGRect(x: 0, y: 0, width: 2, height: bounds.height)
        }
        UIRectFill(fill)
    }
}
