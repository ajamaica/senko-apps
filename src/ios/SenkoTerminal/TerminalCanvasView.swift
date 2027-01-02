import Combine
import QuartzCore
import SwiftUI
import UIKit

/// The terminal screen: renders an emulator's active buffer, reports the grid
/// size that fits, and handles selection, copy, paste, links and taps.
///
/// Drawing follows the emulator's `version` on the display's frames (several
/// changes between two frames draw once), never SwiftUI updates. The canvas only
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
/// The grid view at the back stays on the viewport and draws the lines there.
/// Over it a scroll view spans the whole document. The text view inside that
/// does not scroll: it holds the window of lines near the viewport and sits at
/// their position in the document, so the text system only ever sees those
/// lines. It is a ghost: its text is transparent, it gives the drawn lines
/// selection, copy, links and accessibility, and it is brought up to date only
/// when a touch, Select All, a cleared selection or assistive technology needs
/// it (`syncGhost`). Without Metal the text is visible and follows the output.
final class TerminalCanvasHostView: UIView, UITextViewDelegate, UIGestureRecognizerDelegate {
    static let padding: CGFloat = 16
    /// Bounds must hold still this long before a new grid size is reported,
    /// so a keyboard or rotation animation does not storm the guest with SIGWINCH.
    static let resizeDebounce: TimeInterval = 0.4

    let gridView = TerminalMetalLayerView()
    let scrollView = UIScrollView()
    let textView = TerminalTextView()
    private let metrics = TerminalCellMetrics.shared
    private var document = TerminalTextDocument(styler: TerminalTextStyler(ghost: true))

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
            markDirty()
        }
    }

    /// The lines the grid last drew. The ghost is only ever filled from here,
    /// so a selection is always made on what is on screen.
    ///
    /// A frame of flowing output reads only the lines it draws, however long the
    /// scrollback is. Whatever can reach any line (the ghost, a touch, a
    /// selection) first makes it hold them all (`holdWhole`).
    private(set) var shown: TerminalGridSnapshot
    /// The emulator's version when `shown` was taken from it. Nil when the
    /// next unfrozen frame has to take a new one whatever the version.
    private var shownVersion: UInt64?
    /// Counts the times `shown` was replaced.
    private var shownCount = 0
    /// The links of the last frame, and the lines they were found on.
    private var linkCache: (lines: Range<Int>, shownCount: Int, links: [TerminalGridLink])?
    /// Shortest time between two searches for links in changing output.
    static let linkScanInterval: TimeInterval = 0.1
    /// What the pacing of those searches reads the time from.
    var linkClock: () -> TimeInterval = { CACurrentMediaTime() }
    /// The last search: what it found, and the lines it found it on as they were then.
    private var lastLinkScan: (time: TimeInterval, shownCount: Int, origin: TerminalGridSnapshot.Origin,
                               links: [TerminalGridLink], rows: [Int: [TerminalCell]])?
    /// The last frame's search was put off; one with its result is still to be drawn.
    private var owesLinks = false
    /// Times lines were searched for links, for checking that frames reuse the result.
    private(set) var linkScanCount = 0
    /// A finger is down and may be starting a selection: the picture holds
    /// still until it turns out to be a scroll or lifts.
    private(set) var isHeldByTouch = false

    /// The grid cannot be drawn, so the text view shows its text instead and
    /// follows the output itself, without a cursor.
    private(set) var usesTextFallback = false

    /// A finger is on the scroll view, so the scroll position is the user's.
    var isScrollTracking: (UIScrollView) -> Bool = { $0.isTracking }
    /// The window this view is in belongs to a scene nobody can see. The app
    /// as a whole may still be in front, with another of its windows.
    lazy var isSceneInBackground: () -> Bool = { [weak self] in
        self?.window?.windowScene?.activationState == .background
    }
    /// What draws are timed and held back by.
    var drawClock: () -> TimeInterval = { CACurrentMediaTime() }
    private let isAssistiveTechnologyRunning: @MainActor () -> Bool
    private let makeRenderer: @MainActor (CGFloat) -> TerminalGridDrawing?
    /// Made for the first window, whose screen gives the scale.
    private var renderer: TerminalGridDrawing?
    private var displayLink: CADisplayLink?
    /// Something changed since the last frame.
    private var needsFrame = true
    /// Frames in a row a renderer may skip before the host stops trying.
    static let maxSkippedFrames = 30
    private var skippedFrames = 0
    /// A failed draw that took longer than this waited for a drawable that did not come.
    static let slowDraw: TimeInterval = 0.1
    /// Time without drawing after one, as each such try blocks the main thread.
    static let slowDrawPause: TimeInterval = 1
    private var drawHeldUntil: TimeInterval = 0
    /// The scale may have changed while in the background.
    private var owesScale = false
    /// `shown` was replaced since the ghost was last updated from it.
    private var isGhostBehind = true
    private var lastGhostSyncEnd: CFTimeInterval = 0
    private var lastGhostSyncCost: CFTimeInterval = 0
    private var hadSelection = false
    private var versionObserver: AnyCancellable?
    private var hasRendered = false
    /// Output was not followed because a finger was on the scroll view: the
    /// offset that counted as the bottom then. At or past it, following resumes.
    private var owedFollow: CGFloat?
    /// Last document line with something to show: the cursor's row or the
    /// lowest row drawn on, whichever is lower. Following keeps this line in
    /// view; on a short screen it can be far above the grid's last row.
    private var contentEndLine = 0
    private var isRendering = false
    /// Frames handed to the renderer, for checking that bursts coalesce.
    private(set) var renderCount = 0
    /// Times the ghost was brought up to date, for checking that an idle one is left alone.
    private(set) var ghostSyncCount = 0
    /// The frame rates the display link asks for: up to 120 where the screen can.
    var frameRateRange: CAFrameRateRange { CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120) }
    /// Frames are being asked for.
    var isTicking: Bool { displayLink?.isPaused == false }
    private var lastLayoutSize: CGSize = .zero
    private var lastReportedSize: (cols: Int, rows: Int)?
    private var resizeTimer: Timer?

    /// The app is in the background. Nothing here is visible then, and iOS lays the window out at other sizes for the
    /// app switcher (on iPhone Duo at the other display's) and ends an app whose main thread is late with that. So
    /// the screen holds still: no frames (iOS also ends an app that uses the GPU there), no scrolling, no new grid
    /// size. The emulator keeps taking output.
    private var isInBackground: Bool
    /// The output was being followed when the app left, so it is followed again on the return, whatever size the
    /// window comes back with. Cleared once the app is active.
    private var followsOnReturn = false
    private var appObservers = Set<AnyCancellable>()

    init(emulator: TerminalEmulator, notifications: NotificationCenter = .default,
         isInBackground: Bool = UIApplication.shared.applicationState == .background,
         forcesTextRenderer: Bool = UserDefaults.standard.string(forKey: "terminalRenderer") == "text",
         isAssistiveTechnologyRunning: @escaping @MainActor () -> Bool = {
             UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
         },
         makeRenderer: @escaping @MainActor (CGFloat) -> TerminalGridDrawing? = { TerminalGridRenderer(scale: $0) }) {
        self.emulator = emulator
        shown = TerminalGridSnapshot(emulator)
        self.isAssistiveTechnologyRunning = isAssistiveTechnologyRunning
        self.makeRenderer = makeRenderer
        self.isInBackground = isInBackground
        super.init(frame: .zero)
        backgroundColor = TerminalPalette.defaultBackground

        gridView.frame = bounds
        gridView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(gridView)

        scrollView.frame = bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // style: exception (Markdown and code: the Metal grid under the terminal's scroll view shows through)
        scrollView.backgroundColor = .clear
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
        textView.onAccessibilityQuery = { [weak self] in self?.syncGhost() }
        scrollView.addSubview(textView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        singleTap.require(toFail: doubleTap)
        for gesture in [doubleTap, singleTap] {
            gesture.cancelsTouchesInView = false
            gesture.delegate = self
            scrollView.addGestureRecognizer(gesture)
        }
        let hold = TerminalTouchHoldRecognizer()
        hold.onTouchDown = { [weak self] in self?.touchDown() }
        hold.onTouchEnd = { [weak self] in self?.touchEnded() }
        addGestureRecognizer(hold)
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(handlePan))

        registerForTraitChanges([UITraitDisplayScale.self]) { (view: Self, _: UITraitCollection) in view.adoptScale() }
        if forcesTextRenderer { fallBackToText() }
        observeApp(notifications)
        bind()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func bind() {
        shownVersion = nil // another emulator's versions say nothing about this one
        versionObserver = emulator.$version.sink { [weak self] _ in
            MainActor.assumeIsolated {
                // Frozen, output changes nothing on screen; the end of the freeze asks for a frame.
                if let self, !self.isFrozen { self.markDirty() }
            }
        }
        markDirty()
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
        // One window's return, with the app in front all along.
        for name in [UIScene.willEnterForegroundNotification, UIScene.didActivateNotification] {
            notifications.publisher(for: name)
                .sink { [weak self] note in
                    MainActor.assumeIsolated {
                        guard let self, let scene = self.window?.windowScene, note.object as? UIScene === scene else { return }
                        self.drawHeldUntil = 0
                        self.markDirty()
                    }
                }
                .store(in: &appObservers)
        }
        // Turned on, assistive technology needs text the ghost may not have yet.
        on(UIAccessibility.voiceOverStatusDidChangeNotification) { $0.markDirty() }
        on(UIAccessibility.switchControlStatusDidChangeNotification) { $0.markDirty() }
    }

    private func appLeft() {
        guard !isInBackground else { return }
        followsOnReturn = hasRendered && isAtBottom
        isInBackground = true
        displayLink?.isPaused = true
        touchEnded()
        // A size measured on the way out may already be a switcher snapshot's.
        resizeTimer?.invalidate()
        resizeTimer = nil
    }

    /// Draws what arrived meanwhile, at the size the window has now.
    private func appReturned() {
        guard isInBackground else { return }
        isInBackground = false
        drawHeldUntil = 0
        lastLayoutSize = .zero
        setNeedsLayout()
        if owesScale { adoptScale() }
        markDirty()
    }

    // MARK: Drawing

    /// Asks for a frame on the next display tick. In the background the
    /// request waits for the return.
    private func markDirty() {
        needsFrame = true
        displayLink?.isPaused = isInBackground
    }

    /// Runs only while the view is in a window. It pauses itself on the first
    /// tick with nothing to draw and no text to bring up to date.
    private func startDisplayLink() {
        let link = CADisplayLink(target: TerminalFrameTick { [weak self] in self?.tick() },
                                 selector: #selector(TerminalFrameTick.tick))
        link.isPaused = isInBackground
        link.preferredFrameRateRange = frameRateRange
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func tick() {
        guard !isInBackground, !isSceneInBackground(), needsFrame || owesGhostSync || owesLinks else {
            displayLink?.isPaused = true
            return
        }
        // The link keeps running until the frame with the links can be drawn.
        if owesLinks, isLinkScanDue { needsFrame = true }
        // Visible text is the frame, so the two wait together: scrolling to
        // lines the text does not have yet would show a gap.
        if needsFrame, !usesTextFallback || isGhostSyncDue, drawClock() >= drawHeldUntil { renderNow() }
        if owesGhostSync, isGhostSyncDue { syncGhost() }
    }

    /// While text is selected the screen holds still, so the selection keeps
    /// pointing at what the user chose. The latest state is drawn as soon as
    /// the selection is cleared.
    var isFrozenBySelection: Bool { textView.selectedRange.length > 0 }

    /// The picture keeps to the lines in `shown`. It is still drawn, so it
    /// moves with a scroll.
    var isFrozen: Bool { isHeldByTouch || isFrozenBySelection }

    func renderNow() {
        guard !isRendering, !isInBackground, !isSceneInBackground() else { return }
        drawFrame()
        if usesTextFallback { syncGhost() }
    }

    private func drawFrame() {
        isRendering = true
        defer { isRendering = false }
        if !isFrozen {
            // A scroll or a layout alone keeps the lines, and with them what was found on them,
            // and leaves the scroll position to whoever moved it.
            if emulator.version != shownVersion {
                showLatest()
            } else {
                syncContentSize()
                readDrawnLines()
            }
        }
        // Only now: following the output scrolls, which asks for a frame.
        needsFrame = false
        owesLinks = false
        let layer = gridView.metalLayer
        guard let renderer, layer.drawableSize.width > 0, layer.drawableSize.height > 0 else { return }
        let offset = scrollView.contentOffset.y
        let top = offset.isFinite ? offset : 0
        let frame = TerminalGridFrame(snapshot: shown, top: top, padding: Self.padding,
                                      showsCursor: emulator.scrollOffset < 1, links: links(from: top))
        renderCount += 1
        let started = drawClock()
        if renderer.draw(frame, in: layer) {
            skippedFrames = 0
        } else {
            // Tried again on the next tick, but not for ever: after enough
            // tries the next change asks again.
            skippedFrames += 1
            let ended = drawClock()
            if ended - started > Self.slowDraw {
                drawHeldUntil = ended + Self.slowDrawPause
                // One more try after the pause, and no more until a change.
                skippedFrames = max(skippedFrames, Self.maxSkippedFrames - 1)
            }
            needsFrame = skippedFrames < Self.maxSkippedFrames
            if !needsFrame { skippedFrames = 0 }
        }
    }

    /// The links on the lines a frame scrolled to `top` draws.
    private func links(from top: CGFloat) -> [TerminalGridLink] {
        let rows = TerminalGridRenderer.visibleRows(top: top, padding: Self.padding, viewHeight: bounds.height,
                                                    cellHeight: metrics.cellHeight)
        let lines = (rows.firstLine..<rows.firstLine + rows.rowCount).clamped(to: 0..<shown.lineCount)
        if let linkCache, linkCache.lines == lines, linkCache.shownCount == shownCount { return linkCache.links }
        var links: [TerminalGridLink] = []
        if TerminalGridLinks.mayHoldLinks(in: shown, lines: lines) {
            // Output in full flow is searched now and then, not on every frame.
            if let lastLinkScan, lastLinkScan.shownCount != shownCount, !isLinkScanDue {
                owesLinks = true
                return keptLinks(on: lines)
            }
            links = TerminalGridLinks.links(in: shown, lines: lines)
            let rows = Dictionary(links.map { ($0.line, shown.line($0.line)) }, uniquingKeysWith: { first, _ in first })
            lastLinkScan = (linkClock(), shownCount, shown.origin, links, rows)
            linkScanCount += 1
        }
        linkCache = (lines, shownCount, links)
        return links
    }

    /// The last search's links on those of `lines` that still read as they did,
    /// so underlines stay put while output flows.
    private func keptLinks(on lines: Range<Int>) -> [TerminalGridLink] {
        guard let scan = lastLinkScan, let dropped = shown.linesDropped(since: scan.origin) else { return [] }
        return scan.links.compactMap { link in
            let line = link.line - dropped
            guard lines.contains(line), shown.line(line) == scan.rows[link.line] else { return nil }
            return TerminalGridLink(line: line, columns: link.columns)
        }
    }

    private var isLinkScanDue: Bool {
        lastLinkScan.map { linkClock() - $0.time >= Self.linkScanInterval } ?? true
    }

    /// Text that follows the output is filled from every snapshot, so each holds all its lines.
    private var ghostFollowsOutput: Bool { usesTextFallback || isAssistiveTechnologyRunning() }

    private func showLatest(whole: Bool = false) {
        shownVersion = emulator.version
        shownCount += 1
        isGhostBehind = true
        if whole || ghostFollowsOutput {
            show(TerminalGridSnapshot(emulator))
        } else {
            // Where the frame is scrolled to depends on how many lines there are now, so that
            // is shown first, and the lines are read for where it leaves the viewport.
            show(TerminalGridSnapshot(emulator, lines: 0..<0))
            readDrawnLines()
        }
    }

    /// The lines a frame at the scroll position reads: the ones it draws, and the ones on
    /// either side that a link on them is searched over.
    private var drawnLines: Range<Int> {
        let offset = scrollView.contentOffset.y
        let rows = TerminalGridRenderer.visibleRows(top: offset.isFinite ? offset : 0, padding: Self.padding,
                                                    viewHeight: bounds.height, cellHeight: metrics.cellHeight)
        let lookback = TerminalTextDocument.linkLookback
        let first = max(0, rows.firstLine - lookback)
        return first..<max(first, rows.firstLine + rows.rowCount + lookback)
    }

    /// Reads the lines the next frame draws when `shown` does not hold them: it was scrolled
    /// or laid out to other lines of the same screen.
    private func readDrawnLines() {
        let lines = drawnLines
        guard !shown.holds(lines) else { return }
        let snapshot = TerminalGridSnapshot(emulator, lines: lines)
        if snapshot.isSameScreen(as: shown) {
            shown = snapshot
        } else {
            // The screen changed without a new emulator version (its scrollback was cleared).
            shownCount += 1
            isGhostBehind = true
            show(snapshot)
        }
    }

    /// Makes `shown` hold every line of its screen. The picture is about to hold still while
    /// it can be scrolled anywhere, or the ghost is about to be filled from it.
    private func holdWhole() {
        guard !shown.isWhole else { return }
        // Showing other lines can scroll; that must not start a ghost update.
        let wasRendering = isRendering
        isRendering = true
        defer { isRendering = wasRendering }
        if !isGhostBehind, let snapshot = document.snapshot {
            // The ghost was filled from this screen, and kept all of it.
            shown = snapshot
            return
        }
        let snapshot = TerminalGridSnapshot(emulator)
        if shownVersion == emulator.version, snapshot.isSameScreen(as: shown) {
            shown = snapshot
        } else {
            // Output came since the last frame: the screen with it is the one to hold.
            shownVersion = emulator.version
            shownCount += 1
            isGhostBehind = true
            show(snapshot)
            markDirty()
        }
    }

    /// Replaces `shown`, with a later snapshot or an earlier one, and moves
    /// the scroll position with it.
    private func show(_ snapshot: TerminalGridSnapshot) {
        let follow = followsOutput
        let oldBottom = followOffsetY
        let dropped = snapshot.linesDropped(since: shown) ?? shown.linesDropped(since: snapshot).map { -$0 } ?? 0
        // Read first: a new content size can move it.
        let before = scrollView.contentOffset.y
        shown = snapshot
        contentEndLine = snapshot.contentEndLine
        hasRendered = true
        syncContentSize()
        // Under a finger the position is the user's: no following, and no
        // pulling a rubber band back.
        let isTracked = isScrollTracking(scrollView)
        // Remembered on the same text as old lines fall off the front.
        owedFollow = follow && isTracked ? (owedFollow ?? oldBottom) - CGFloat(dropped) * metrics.cellHeight : nil
        if follow, !isTracked {
            scrollToBottom()
        } else {
            // Stay on the same text while old lines fall off the front.
            var y = before - CGFloat(dropped) * metrics.cellHeight
            if !isTracked { y = min(max(y, 0), maxOffsetY) }
            if y != scrollView.contentOffset.y {
                scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            }
        }
    }

    /// Puts the screen's scale on everything drawn in pixels. That sets up
    /// Metal, so in the background it waits for the return.
    private func adoptScale() {
        owesScale = isInBackground
        guard let window, !isInBackground else { return }
        let scale = window.screen.scale
        if renderer == nil, !usesTextFallback {
            renderer = makeRenderer(scale)
            gridView.metalLayer.device = renderer?.device
            if renderer == nil { fallBackToText() }
        }
        renderer?.setScale(scale)
        gridView.metalLayer.contentsScale = scale
        setNeedsLayout() // sizes the drawable
        markDirty()
    }

    /// Shows the text view's own text in place of the grid.
    private func fallBackToText() {
        usesTextFallback = true
        gridView.isHidden = true
        document = TerminalTextDocument(styler: TerminalTextStyler())
        isGhostBehind = true
        textView.showText()
    }

    // MARK: Ghost

    /// Shortest time between two syncs that keep the ghost current, so a flood
    /// of output spends the main thread on parsing and input. Slow syncs are
    /// spaced further apart, but never so far that the text looks stuck.
    static func ghostSyncInterval(lastCost: TimeInterval) -> TimeInterval {
        min(max(1.0 / 60, 3 * lastCost), 0.25)
    }

    private var isGhostSyncDue: Bool {
        CACurrentMediaTime() - lastGhostSyncEnd >= Self.ghostSyncInterval(lastCost: lastGhostSyncCost)
    }

    /// The text has to follow the screen and has not caught up yet.
    private var owesGhostSync: Bool {
        isGhostBehind && !isFrozenBySelection && (usesTextFallback || isAssistiveTechnologyRunning())
    }

    /// Brings the text view up to date with the lines on screen. A selection
    /// means it already is: they have not changed since. Cheap when nothing
    /// changed, and does nothing when the edits below make UIKit ask for the
    /// text again.
    func syncGhost() {
        guard !isRendering, !isFrozenBySelection, !isInBackground else { return }
        guard isGhostBehind else {
            // A layout may have uncovered lines outside the window.
            keepWindowOnViewport()
            return
        }
        let started = CACurrentMediaTime()
        // These edits change the text view's selection; that must not start another one.
        isRendering = true
        defer { isRendering = false }
        holdWhole()
        let follow = followsOutput
        editStorage { updateDocument($0, follow: follow) }
        syncDocumentGeometry()
        // Following can show lines far above the grid: with an empty screen the cursor's row is at the bottom.
        keepWindowOnViewport()
        ghostSyncCount += 1
        lastGhostSyncEnd = CACurrentMediaTime()
        lastGhostSyncCost = lastGhostSyncEnd - started
    }

    private func updateDocument(_ storage: NSTextStorage, follow: Bool) {
        document.update(from: shown, storage: storage, follow: follow)
        isGhostBehind = false
    }

    /// A selection appeared on a ghost that was behind (made without a touch,
    /// or just after it lifted): the grid goes back to the lines the user
    /// selected, so the highlight is on them.
    private func showGhostLines() {
        guard isGhostBehind, !isInBackground, let snapshot = document.snapshot else { return }
        isRendering = true
        defer { isRendering = false }
        show(snapshot)
        // Older lines than the emulator's: taken again once the selection is gone.
        shownVersion = nil
        shownCount += 1
        isGhostBehind = false
        syncDocumentGeometry()
        keepWindowOnViewport()
        markDirty()
    }

    private func editStorage(_ edit: (NSTextStorage) -> Void) {
        let storage = textView.textStorage
        storage.beginEditing()
        edit(storage)
        storage.endEditing()
    }

    private func syncContentSize() {
        let size = CGSize(width: bounds.width,
                          height: max(Self.padding + CGFloat(shown.lineCount) * metrics.cellHeight, bounds.height))
        if scrollView.contentSize != size { scrollView.contentSize = size }
    }

    /// Sizes the document and places the ghost's lines at their position in it.
    private func syncDocumentGeometry() {
        syncContentSize()
        let cell = metrics.cellHeight
        let frame = CGRect(x: 0, y: Self.padding + CGFloat(document.window.lowerBound) * cell,
                           width: bounds.width, height: CGFloat(document.window.count) * cell)
        if textView.frame != frame { textView.frame = frame }
        // After the frame, as a new one gives the text the view's own width.
        // One spare cell so rounding never wraps a full row.
        let width = CGFloat(shown.cols + 1) * metrics.cellWidth
        if textView.textContainer.size.width != width {
            textView.textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        }
    }

    /// Document lines the viewport shows, at least one.
    private var visibleLines: Range<Int> {
        let cell = metrics.cellHeight
        let lines = shown.lineCount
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
            holdWhole()
            editStorage {
                // The ghost may be behind the lines on screen.
                updateDocument($0, follow: false)
                document.moveWindow(covering: visible, storage: $0)
            }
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
        syncGhost()
        isRendering = true
        defer { isRendering = false }
        extendWindow(covering: 0..<document.lineCount)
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

    /// Whether new output scrolls into view, decided before it is shown.
    private var followsOutput: Bool { !hasRendered || followsOnReturn || isAtBottom || isPastOwedFollow }

    private var isPastOwedFollow: Bool { owedFollow.map { scrollView.contentOffset.y >= $0 - 2 } ?? false }

    /// The finger is gone: follows what arrived under it, unless it left the bottom.
    private func settleOwedFollow() {
        let follows = isPastOwedFollow
        owedFollow = nil
        if follows { scrollToBottom() }
    }

    /// Following the output: the content's last line is in view.
    var isAtBottom: Bool { scrollView.contentOffset.y >= followOffsetY - 2 }

    func scrollToBottom() {
        owedFollow = nil
        scrollView.setContentOffset(CGPoint(x: 0, y: followOffsetY), animated: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView else { return }
        let back = Int(max(0, (followOffsetY - scrollView.contentOffset.y) / metrics.cellHeight).rounded(.down))
        if emulator.scrollOffset != back {
            emulator.scrollOffset = back
        }
        markDirty()
        if hasRendered, !isRendering, !isInBackground { keepWindowOnViewport() }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        // A rubber band still has to come back.
        if scrollView === self.scrollView, !decelerate { settleOwedFollow() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if scrollView === self.scrollView { settleOwedFollow() }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        let hasSelection = isFrozenBySelection
        guard hasSelection != hadSelection else { return }
        hadSelection = hasSelection
        if hasSelection {
            if !isRendering { showGhostLines() }
            // The selection keeps the picture, wherever it is scrolled to.
            holdWhole()
        } else {
            syncGhost()
            markDirty()
        }
    }

    // MARK: Size reporting

    override func layoutSubviews() {
        let atBottom = hasRendered && (followsOnReturn || isAtBottom)
        super.layoutSubviews()
        guard !isInBackground else { return }
        sizeDrawable()
        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        if hasRendered { syncDocumentGeometry() }
        if atBottom { scrollToBottom() }
        markDirty()
        scheduleSizeReport()
    }

    private func sizeDrawable() {
        guard let scale = window?.screen.scale else { return }
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard gridView.metalLayer.drawableSize != size else { return }
        gridView.metalLayer.drawableSize = size
        markDirty()
    }

    /// A closed screen reports nothing: by then the guest's window size may
    /// belong to a newer screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        stopDisplayLink()
        guard window != nil else {
            touchEnded()
            resizeTimer?.invalidate()
            resizeTimer = nil
            return
        }
        adoptScale()
        startDisplayLink()
        if lastLayoutSize != .zero { scheduleSizeReport() }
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

    /// Before any gesture recognises, so a long press or a double tap finds
    /// the lines on screen in the ghost, and they stay there meanwhile.
    func touchDown() {
        guard !isInBackground else { return }
        isHeldByTouch = true
        // The picture holds still from here, wherever the finger scrolls it to.
        holdWhole()
        syncGhost()
    }

    /// The last finger lifted or was cancelled. A selection made by then keeps
    /// the picture on its own.
    func touchEnded() {
        guard isHeldByTouch else { return }
        isHeldByTouch = false
        markDirty()
    }

    /// A touch that scrolls is not a selection: the picture moves on.
    @objc func handlePan(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { touchEnded() }
    }

    /// The ghost's frame is as old as its text, and UIKit picks the touched
    /// view before `touchDown` updates it. So any touch on the document's
    /// lines goes to the ghost, wherever it was left. A touch that stops a
    /// moving scroll view stays the scroll view's.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        guard hit === scrollView, !scrollView.isDecelerating, !scrollView.isDragging else { return hit }
        let y = convert(point, to: scrollView).y - Self.padding
        return y >= 0 && y < CGFloat(shown.lineCount) * metrics.cellHeight ? textView : hit
    }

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

/// The selectable, non-editable text over the drawn grid. The text itself is
/// transparent; only the selection shows. It is exactly as tall as the lines
/// it holds; scrolling is its host's.
final class TerminalTextView: UITextView {
    var onPaste: ((Data) -> Void)?
    /// Runs before Select All, so the text can hold everything to select.
    var onSelectAll: (() -> Void)?
    /// Runs before assistive technology reads the text, so it can be brought up to date.
    var onAccessibilityQuery: (() -> Void)?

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
        // style: exception (Markdown and code: the Metal grid under the transparent terminal text shows through)
        backgroundColor = .clear
        font = TerminalCellMetrics.shared.regular
        tintColor = TerminalPalette.selectionTint
        contentInsetAdjustmentBehavior = .never
        dataDetectorTypes = []
        writingToolsBehavior = .none
        textContainer.lineFragmentPadding = 0
        textContainer.widthTracksTextView = false
        textContainer.lineBreakMode = .byClipping
        linkTextAttributes = [:] // links keep the transparent text's own look
        accessibilityLabel = AppLocalized("Terminal output")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Makes the view opaque and its links look like links, for text that is
    /// itself what the user sees.
    func showText() {
        backgroundColor = TerminalPalette.defaultBackground
        linkTextAttributes = [
            .foregroundColor: TerminalPalette.selectionTint,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
    }

    override var accessibilityValue: String? {
        get {
            onAccessibilityQuery?()
            return super.accessibilityValue
        }
        set { super.accessibilityValue = newValue }
    }

    override var accessibilityElements: [Any]? {
        get {
            onAccessibilityQuery?()
            return super.accessibilityElements
        }
        set { super.accessibilityElements = newValue }
    }

    override func accessibilityElementCount() -> Int {
        onAccessibilityQuery?()
        return super.accessibilityElementCount()
    }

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
