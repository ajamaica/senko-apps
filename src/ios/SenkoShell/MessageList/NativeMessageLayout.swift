import UIKit
import SwiftUI
import Combine
import os


final class MessageListLayout: UICollectionViewLayout {
private var ledger = MessageListHeightLedger()
var estimatedItemHeight: CGFloat {
        get { ledger.defaultHeight }
        set { ledger.defaultHeight = newValue }
    }
var itemSpacing: CGFloat = 0
var deferSelfSizing = false
var suppressContentOffsetAdjustment = false
var isAutoScrollPinning = false
private let spans = OSAllocatedUnfairLock(initialState: MessageListStreamingSpans())
var streamingCellRanges: [Range<Int>] {
        get { spans.withLock { $0.ranges } }
        set { spans.withLock { $0.ranges = newValue } }
    }
var streamingCellIndex: Int? { spans.withLock { $0.tailStart } }
var hasActiveStreaming: Bool { spans.withLock { !$0.isEmpty } }
func isStreamingCell(_ index: Int) -> Bool {
        let current = spans.withLock { $0 }
        return current.contains(index)
    }
private var attributes: [UICollectionViewLayoutAttributes] = []
private var frames: [CGRect] = []
private var contentHeight: CGFloat = 0
override var collectionViewContentSize: CGSize {
        CGSize(width: collectionView?.bounds.width ?? 0, height: contentHeight)
    }
override func prepare() {
#if DEBUG
let started = CACurrentMediaTime()
#endif
super.prepare()
// A zero-width pass (mid-rotation or before the first layout) keeps the last frames.
guard let collectionView, collectionView.bounds.width > 0 else { return }
let count = collectionView.numberOfSections == 0 ? 0 : collectionView.numberOfItems(inSection: 0)
let result = MessageListFrames.stack(count: count, width: collectionView.bounds.width,
    spacing: itemSpacing, height: { ledger.height(at: $0) },
    hugsPrevious: { ledger.hugsPrevious($0) }, isStreaming: { isStreamingCell($0) })
frames = result.frames
contentHeight = result.contentHeight
attributes = frames.enumerated().map { index, frame in
    let value = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
    value.frame = frame
    return value
}
Diagnostics.prepareCount += 1
#if DEBUG
ScrollMetricsRecorder.shared.record(kind: "prepare", a: Double(count), b: Double(contentHeight),
    offset: Double(collectionView.contentOffset.y), note: String(format: "%.1fms", (CACurrentMediaTime() - started) * 1000))
#endif
}
override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        let started = CACurrentMediaTime()
        guard !attributes.isEmpty else { return nil }
        let hits = MessageListFrames.indices(in: frames, near: rect).map { attributes[$0] }
        Diagnostics.noteElementsQuery(ms: (CACurrentMediaTime() - started) * 1000,
                                      items: attributes.count, returned: hits.count)
        return hits
    }
override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        indexPath.item < attributes.count ? attributes[indexPath.item] : nil
    }
var deferredHeightCount: Int { ledger.deferred.count }
func applyDeferredHeights() {
let changes = ledger.thawDeferred()
#if DEBUG
if let collectionView {
    for change in changes where change.applied {
        let position = frames.indices.contains(change.index)
            ? MessageListFrames.position(of: frames[change.index], viewportTop: collectionView.contentOffset.y,
                                         viewportHeight: collectionView.bounds.height) : ""
        ScrollMetricsRecorder.shared.record(kind: "flush", idx: change.index, a: Double(change.old), b: Double(change.new),
            key: String((ledger.key(at: change.index) ?? "").prefix(2)), pos: position,
            offset: Double(collectionView.contentOffset.y), tag: metricsTags[change.index] ?? "")
    }
}
#endif
if changes.contains(where: { $0.applied }) { invalidateLayout() }
}
override func shouldInvalidateLayout(forPreferredLayoutAttributes preferredAttributes: UICollectionViewLayoutAttributes,
                                         withOriginalAttributes originalAttributes: UICollectionViewLayoutAttributes) -> Bool {
let changed = ledger.admit(preferred: preferredAttributes.size.height,
    original: originalAttributes.size.height, at: preferredAttributes.indexPath.item,
    deferring: deferSelfSizing)
if changed { Diagnostics.noteInvalidation(index: preferredAttributes.indexPath.item) }
return changed
}
override func invalidationContext(forPreferredLayoutAttributes preferredAttributes: UICollectionViewLayoutAttributes,
                                      withOriginalAttributes originalAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutInvalidationContext {
let context = super.invalidationContext(forPreferredLayoutAttributes: preferredAttributes,
    withOriginalAttributes: originalAttributes)
let index = preferredAttributes.indexPath.item
let height = preferredAttributes.size.height
#if DEBUG
if let collectionView {
    ScrollMetricsRecorder.shared.record(kind: "inv", idx: index, a: Double(originalAttributes.size.height), b: Double(height),
        key: ledger.key(at: index) ?? "", src: ledger.source(at: index).rawValue,
        pos: MessageListFrames.position(of: originalAttributes.frame, viewportTop: collectionView.contentOffset.y,
                                       viewportHeight: collectionView.bounds.height),
        offset: Double(collectionView.contentOffset.y),
        note: collectionView.isDecelerating ? "decel" : (collectionView.isTracking ? "drag" : "idle"),
        tag: metricsTags[index] ?? "")
}
#endif
ledger.recordMeasured(height, at: index)
if let collectionView, !suppressContentOffsetAdjustment, !collectionView.isTracking, !collectionView.isDecelerating,
   let correction = MessageListFrames.offsetCorrection(rowFrame: originalAttributes.frame,
       viewportTop: collectionView.contentOffset.y, viewportHeight: collectionView.bounds.height,
       delta: height - originalAttributes.size.height,
       isStreaming: isStreamingCell(index), pinnedToBottom: isAutoScrollPinning) {
    context.contentOffsetAdjustment.y = correction
}
if !isStreamingCell(index), !reflowScheduled {
    reflowScheduled = true
    DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.reflowScheduled = false
        self.invalidateLayout()
    }
}
return context
}
private var reflowScheduled = false
private var settledWidth: CGFloat = 0
private var widthGeneration: UInt = 0
private static let widthSettleDelay: TimeInterval = 0.033
var isAppActive: () -> Bool = { UIApplication.shared.applicationState == .active }
override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
guard isAppActive(), let collectionView else { return false }
guard newBounds.width > 0, newBounds.width != collectionView.bounds.width else { return false }
schedulePurge(at: newBounds.width)
return true
}
private func schedulePurge(at width: CGFloat) {
guard abs(width - settledWidth) >= 0.5 else { return }
widthGeneration &+= 1
let request = widthGeneration
DispatchQueue.main.asyncAfter(deadline: .now() + Self.widthSettleDelay) { [weak self] in
    guard let self, self.widthGeneration == request,
          let currentWidth = self.collectionView?.bounds.width,
          abs(currentWidth - width) < 0.5,
          abs(currentWidth - self.settledWidth) >= 0.5 else { return }
    let first = self.settledWidth == 0
    self.settledWidth = currentWidth
    self.ledger.dropWidthDependentHeights()
    self.invalidateLayout()
    Diagnostics.noteReflow(firstSettle: first)
}
}
func setEstimatedHeight(_ height: CGFloat, at index: Int) { ledger.seedEstimate(height, at: index) }
func setPrecalcHeight(_ height: CGFloat, at index: Int) { ledger.seedPrecalculated(height, at: index) }
func updateCacheForSnapshot(oldIds: [MessageListItem], newIds: [MessageListItem]) {
        ledger.remap(from: oldIds, to: newIds)
    }
func invalidateHeight(at index: Int) { ledger.forgetMeasured(at: index) }
func cachedHeight(at index: Int) -> CGFloat? { ledger.measured[index] }
func precalcHeight(at index: Int) -> CGFloat? { ledger.precalculated[index] }
func hasPrecalcHeight(at index: Int) -> Bool { ledger.precalculated[index] != nil }
func setContentKey(_ key: String, at index: Int) { ledger.setKey(key, at: index) }
func setFooterHug(_ hug: Bool, at index: Int) { ledger.setFooterHug(hug, at: index) }
func measuredHeight(forKey key: String, width: CGFloat) -> CGFloat? {
        ledger.memoHeight(forKey: key, width: width)
    }
func recordMeasuredHeight(forKey key: String, height: CGFloat, boundsWidth: CGFloat) {
        ledger.memoize(height, forKey: key, boundsWidth: boundsWidth)
    }
func invalidateMemo(forKey key: String) { ledger.forgetMemo(forKey: key) }
func clearHeightCache() { ledger.reset() }
var debugCachedHeightCount: Int { ledger.measured.count }
var debugPrecalcHeightCount: Int { ledger.precalculated.count }
#if DEBUG
private var metricsTags: [Int: String] = [:]
#endif
#if DEBUG
func setMetricsTag(_ tag: String, at index: Int) { metricsTags[index] = tag }
#endif
private enum Diagnostics {
        nonisolated(unsafe) static var prepareCount = 0
        nonisolated(unsafe) static var queries = 0, queriesAtFlush = 0
        nonisolated(unsafe) static var slowestQuery: Double = 0
        nonisolated(unsafe) static var queryFlush: CFTimeInterval = 0
        nonisolated(unsafe) static var invalidations: [Int: Int] = [:]
        nonisolated(unsafe) static var invalidationFlush: CFTimeInterval = 0
        nonisolated(unsafe) static var reflows = 0
        nonisolated(unsafe) static var reflowFlush: CFTimeInterval = 0

        static func noteElementsQuery(ms: Double, items: Int, returned: Int) {
            queries &+= 1
            slowestQuery = max(slowestQuery, ms)
            let now = CACurrentMediaTime()
            guard now - queryFlush > 1.0 else { return }
            AppLogger(category: "ScrollStall").debug("[LAFE] last1s fires=\(queries - queriesAtFlush) slowest=\(String(format: "%.2f", slowestQuery))ms items=\(items) returned=\(returned)")
            queriesAtFlush = queries
            slowestQuery = 0
            queryFlush = now
        }

        static func noteInvalidation(index: Int) {
            invalidations[index, default: 0] += 1
            let now = CACurrentMediaTime()
            guard now - invalidationFlush > 1.0 else { return }
            let total = invalidations.values.reduce(0, +)
            let top = invalidations.sorted { $0.value > $1.value }.prefix(5).map { "idx\($0.key)×\($0.value)" }
            if total > 0 {
                AppLogger(category: "ScrollStall").debug("[INV] last1s=\(total) cells top: \(top.joined(separator: " "))")
            }
            invalidations.removeAll(keepingCapacity: true)
            invalidationFlush = now
        }

        static func noteReflow(firstSettle: Bool) {
            reflows &+= 1
            let now = CACurrentMediaTime()
            guard now - reflowFlush > 1.0 else { return }
            if reflows > 0 {
                AppLogger(category: "ScrollStall").info("[ReflowGap] last1s coalesced re-flows=\(reflows) firstSettle=\(firstSettle)")
            }
            reflows = 0
            reflowFlush = now
        }
    }
}


final class NoAnimationCollectionView: UICollectionView {
var isApplyingSnapshot = false
var streamingGrowAnimationEnabled = true
/// Read on every pass; tests stand in for the app state.
static var isBackgrounded: () -> Bool = { UIApplication.shared.applicationState == .background }
/// A pass was skipped in the background. UIKit counts it as done, so a list
/// filled there (iOS can rebuild the chat while Senko is away) would stay
/// empty on return until something else asked for layout, such as a touch.
private var skippedPassInBackground = false
private var observesForeground = false
private var inGlide = false
weak var owningViewController: MessageListViewController?
private var prewarmedWidth: CGFloat = 0
#if DEBUG
private var probedSize: CGSize = .zero
#endif
#if DEBUG
private static let watchdogLog = AppLogger(category: "WatchdogProbe")
#endif
enum PassStyle: Equatable {
        /// Nothing to do: applying a snapshot, backgrounded (watchdog), or
        /// off-window (the self-sizing crash window).
        case skip
        /// A gesture is in progress: UIKit's own pass keeps the deceleration curve.
        case gesture
        /// A reply is growing past the viewport: frames snap, the offset glides.
        case glide
        /// Every other programmatic pass, without animation.
        case still
    }
nonisolated static func passStyle(applyingSnapshot: Bool, backgrounded: Bool, inWindow: Bool, interacting: Bool,
                          glideEnabled: Bool, streaming: Bool, overflows: Bool, nested: Bool) -> PassStyle {
        if applyingSnapshot || backgrounded || !inWindow { return .skip }
        if interacting { return .gesture }
        if glideEnabled && streaming && overflows && !nested { return .glide }
        return .still
    }
override func layoutSubviews() {
let style = Self.passStyle(
    applyingSnapshot: isApplyingSnapshot,
    backgrounded: Self.isBackgrounded(),
    inWindow: window != nil,
    interacting: isTracking || isDecelerating,
    glideEnabled: streamingGrowAnimationEnabled,
    streaming: (collectionViewLayout as? MessageListLayout)?.hasActiveStreaming ?? false,
    overflows: contentSize.height + adjustedContentInset.bottom - bounds.height > 1,
    nested: inGlide)
guard style != .skip else {
    if Self.isBackgrounded() { noteSkippedPassInBackground() }
    return
}
#if DEBUG
_ = probeBoundsChange()
#endif
switch style {
case .skip: break
case .gesture: super.layoutSubviews()
case .glide: glideLayout()
case .still: UIView.performWithoutAnimation { super.layoutSubviews() }
}
if !isTracking, !isDecelerating, abs(bounds.width - prewarmedWidth) > 0.5 {
    prewarmedWidth = bounds.width
    DispatchQueue.main.async { [weak self] in
        self?.owningViewController?.prewarmVisibleCellsAfterWidthChange()
    }
}
if hasActiveTextSelection, let responder = trackedTextResponder,
   responder.window != nil, !responder.isFirstResponder {
    responder.becomeFirstResponder()
}
}
private func glideLayout() {
        inGlide = true
        defer { inGlide = false }
        let start = contentOffset
        var end = start
        UIView.performWithoutAnimation {
            super.layoutSubviews()
            end = self.contentOffset
        }
        let delta = end.y - start.y
        if delta.isFinite, end.y.isFinite, abs(delta) > 0.5 {
            setContentOffset(start, animated: false)
            SenkoMotion.animate(.standard, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.setContentOffset(end, animated: false)
            }
        } else if end != contentOffset {
            setContentOffset(end, animated: false)
        }
    }
#if DEBUG
private func probeBoundsChange() -> Bool {
        let size = bounds.size
        let w = abs(size.width - probedSize.width) > 0.5
        let h = abs(size.height - probedSize.height) > 0.5
        if w || h {
            Self.watchdogLog.info("[WatchdogProbe][cv-bounds] \(w ? "W" : " ")\(h ? "H" : " ") old=\(Int(probedSize.width))x\(Int(probedSize.height)) new=\(Int(size.width))x\(Int(size.height)) visibleCells=\(visibleCells.count) tracking=\(isTracking ? 1 : 0) decel=\(isDecelerating ? 1 : 0)")
            probedSize = size
        }
        return w
    }
#endif
private func noteSkippedPassInBackground() {
    skippedPassInBackground = true
    guard !observesForeground else { return }
    observesForeground = true
    // Either may come first; whichever finds the app out of the background relays out.
    for name in [UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification] {
        NotificationCenter.default.addObserver(self, selector: #selector(relayoutAfterBackgroundIfNeeded), name: name, object: nil)
    }
}

@objc private func relayoutAfterBackgroundIfNeeded() {
    guard skippedPassInBackground, !Self.isBackgrounded() else { return }
    skippedPassInBackground = false
    let before = (Int(contentSize.height), visibleCells.count)
    // Updates applied meanwhile were waiting for one of those passes: UIKit
    // still holds the old item counts, so re-read the data source first.
    reloadData()
    collectionViewLayout.invalidateLayout()
    setNeedsLayout()
    layoutIfNeeded()
    AppLogger(category: "FGLayout").info("[FGLayout] relayout after passes skipped in background: contentSize \(before.0)→\(Int(contentSize.height)) visibleCells \(before.1)→\(visibleCells.count)")
}

override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {}
var offsetLocked = false
override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
if !offsetLocked { super.setContentOffset(contentOffset, animated: animated) }
}
var hasActiveTextSelection = false
weak var trackedTextResponder: UIView?
nonisolated static let selectionEdgeInset: CGFloat = 80
nonisolated static let selectionStep: CGFloat = 12
private var selectionLink: CADisplayLink?
private var selectionTouch: CGPoint?
var onAutoScrollStep: ((CGPoint) -> Void)?
func updateSelectionAutoScroll(touchPoint: CGPoint) {
selectionTouch = touchPoint
guard hasActiveTextSelection, edgeDirection(for: touchPoint.y) != 0 else {
    stopSelectionAutoScroll()
    return
}
if selectionLink == nil {
    let link = CADisplayLink(target: self, selector: #selector(selectionTick))
    link.add(to: .main, forMode: .common)
    selectionLink = link
}
}
func stopSelectionAutoScroll() {
selectionLink?.invalidate()
selectionLink = nil
selectionTouch = nil
}
nonisolated static func edgeDirection(touchY: CGFloat, bounds: CGRect, offsetY: CGFloat, insetTop: CGFloat,
                              insetBottom: CGFloat, contentHeight: CGFloat) -> CGFloat {
guard bounds.height > 0 else { return 0 }
// Within half a point of either end counts as already there.
let minimum = -insetTop
let maximum = max(minimum, contentHeight - bounds.height + insetBottom)
if touchY < bounds.minY + selectionEdgeInset, offsetY > minimum + 0.5 { return -1 }
if touchY > bounds.maxY - selectionEdgeInset, offsetY < maximum - 0.5 { return 1 }
return 0
}
nonisolated static func edgeStep(direction: CGFloat, offsetY: CGFloat, insetTop: CGFloat, insetBottom: CGFloat,
                         contentHeight: CGFloat, boundsHeight: CGFloat) -> CGFloat? {
        let maxOffset = max(-insetTop, contentHeight - boundsHeight + insetBottom)
        let next = min(max(offsetY + direction * selectionStep, -insetTop), maxOffset)
        return abs(next - offsetY) > 0.5 ? next : nil
    }
private func edgeDirection(for touchY: CGFloat) -> CGFloat {
        Self.edgeDirection(touchY: touchY, bounds: bounds, offsetY: contentOffset.y,
                           insetTop: adjustedContentInset.top, insetBottom: adjustedContentInset.bottom,
                           contentHeight: contentSize.height)
    }
@objc private func selectionTick() {
        guard hasActiveTextSelection, let touch = selectionTouch else { stopSelectionAutoScroll(); return }
        let direction = edgeDirection(for: touch.y)
        guard direction != 0,
              let next = Self.edgeStep(direction: direction, offsetY: contentOffset.y,
                                       insetTop: adjustedContentInset.top, insetBottom: adjustedContentInset.bottom,
                                       contentHeight: contentSize.height, boundsHeight: bounds.height) else {
            stopSelectionAutoScroll()
            return
        }
        // A direct move tracks the 60Hz drag; an animation would jitter against the handle.
        setContentOffset(CGPoint(x: contentOffset.x, y: next), animated: false)
        onAutoScrollStep?(touch)
    }
}


#if DEBUG
final class ScrollMetricsRecorder: @unchecked Sendable {
static let shared = ScrollMetricsRecorder()
private(set) var isEnabled = false
struct Event {
let t: Double
let kind: String
let idx: Int
let a: Double
let b: Double
let key: String
let src: String
let pos: String
let offset: Double
let note: String
let tag: String
}
private static let capacity = 20_000
private var ring: [Event?] = Array(repeating: nil, count: ScrollMetricsRecorder.capacity)
private var next = 0
private var stored = 0
private let lock = NSLock()
private init() {}
func setEnabled(_ on: Bool) {
        lock.withLock {
            isEnabled = on
            if !on { next = 0; stored = 0 }
        }
    }
func record(kind: String, idx: Int = -1, a: Double = 0, b: Double = 0, key: String = "", src: String = "",
                pos: String = "", offset: Double = 0, note: String = "", tag: String = "") {
lock.lock()
defer { lock.unlock() }
guard isEnabled else { return }
ring[next] = Event(t: CACurrentMediaTime(), kind: kind, idx: idx, a: a, b: b,
    key: key, src: src, pos: pos, offset: offset, note: note, tag: tag)
next = (next + 1) % Self.capacity
stored = min(stored + 1, Self.capacity)
}
func snapshot(clear: Bool) -> [[String: Any]] {
lock.lock()
defer { lock.unlock() }
let start = (next + Self.capacity - stored) % Self.capacity
let events = (0..<stored).compactMap { ring[(start + $0) % Self.capacity] }
if clear {
    ring = Array(repeating: nil, count: Self.capacity)
    stored = 0
    next = 0
}
func decimal(_ value: Double) -> Double { (value * 10).rounded() / 10 }
return events.map { event in
    ["t": (event.t * 1_000).rounded() / 1_000, "kind": event.kind, "idx": event.idx, "a": decimal(event.a),
     "b": decimal(event.b), "key": event.key, "src": event.src, "pos": event.pos,
     "offset": decimal(event.offset), "note": event.note, "tag": event.tag]
}
}
}
#endif
