import UIKit
import SwiftUI
import Combine
import os


enum SelfSizingShortcut: Equatable {
case cached(height: CGFloat, width: CGFloat)
case proposal
case precalculated(CGFloat)
case seeded(CGFloat)
case measure
struct Inputs {
        var proposedWidth: CGFloat
        var cachedHeight: CGFloat?
        var cachedWidth: CGFloat?
        var isAttached: Bool
        var isStreamingRow: Bool
        var precalculated: CGFloat?
        var seedHeight: CGFloat?
        var seedWidth: CGFloat?
        var collectionWidth: CGFloat?
    }
/// A row whose content has a known minimum height (`floor`) never takes a
/// height under half of it: that is a measure taken before the content
/// rendered, and drawing in such a row puts the content over the row above.
/// Returns the height to use and whether the measure can be kept.
static func floored(_ height: CGFloat, floor: CGFloat) -> (height: CGFloat, trusted: Bool) {
        guard floor > 0, height < floor / 2 else { return (height, true) }
        return (floor, false)
    }
static func decide(_ x: Inputs) -> SelfSizingShortcut {
        if let h = x.cachedHeight, let w = x.cachedWidth, abs(x.proposedWidth - w) < 1 {
            return .cached(height: h, width: w)
        }
        guard x.isAttached else { return .proposal }
        if x.isStreamingRow, let p = x.precalculated { return .precalculated(p) }
        if let h = x.seedHeight, let w = x.seedWidth, let cw = x.collectionWidth, abs(cw - w) < 1 {
            return .seeded(h)
        }
        return .measure
    }
}


class SelfSizingCell: UICollectionViewCell {
override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.clipsToBounds = true
}
required init?(coder: NSCoder) {
    super.init(coder: coder)
    contentView.clipsToBounds = true
}
private var generation: UInt = 0
private var measuredHeight: CGFloat?
private var measuredWidth: CGFloat?
private var measuredAt: CFTimeInterval?
private var seed: (height: CGFloat, width: CGFloat)?
var contentKey: String?
/// The least height this row needs for what it draws right now, read at
/// every sizing pass (0 = no floor). See `SelfSizingShortcut.floored`.
var heightFloor: (() -> CGFloat)?
#if DEBUG
var metricsTag: String?
#endif
func seedMeasuredHeight(_ height: CGFloat, width: CGFloat) {
guard height > 0, width > 0 else { return }
seed = (height, width)
}
func applyContentConfiguration(_ configuration: any UIContentConfiguration) {
        contentConfiguration = configuration
        generation &+= 1
        forgetMeasurement()
        seed = nil
    }
func clearCachedHeight() { forgetMeasurement() }
private func forgetMeasurement() {
        measuredHeight = nil
        measuredWidth = nil
        measuredAt = nil
    }
private static let sizingLog = AppLogger(category: "CellSizing")
override func preferredLayoutAttributesFitting(_ proposal: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let floor = heightFloor?() ?? 0
        // A kept height from before the content appeared must not answer.
        if let held = measuredHeight, !SelfSizingShortcut.floored(held, floor: floor).trusted { forgetMeasurement() }
        let fitted = unflooredAttributesFitting(proposal)
        guard window != nil, contentConfiguration != nil else { return fitted }
        let result = SelfSizingShortcut.floored(fitted.size.height, floor: floor)
        guard !result.trusted else { return fitted }
        Self.sizingLog.info("[CellSizing] row \(proposal.indexPath.item) measured \(String(format: "%.1f", fitted.size.height)) under its floor \(String(format: "%.1f", floor)) — using the floor")
        forgetMeasurement()
        return Self.copy(fitted, height: result.height)
    }
private func unflooredAttributesFitting(_ proposal: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let cv = superview as? UICollectionView
        let layout = cv?.collectionViewLayout as? MessageListLayout
        let row = proposal.indexPath.item
        let streaming = layout.map { $0.hasActiveStreaming && $0.isStreamingCell(row) } ?? false
        let shortcut = SelfSizingShortcut.decide(.init(
            proposedWidth: proposal.size.width, cachedHeight: measuredHeight, cachedWidth: measuredWidth,
            isAttached: cv != nil && window != nil && contentConfiguration != nil,
            isStreamingRow: streaming, precalculated: streaming ? layout?.precalcHeight(at: row) : nil,
            seedHeight: seed?.height, seedWidth: seed?.width, collectionWidth: cv?.bounds.width))

        switch shortcut {
        case .cached(let height, let width):
            CacheHits.note(&CacheHits.dedup, tag: "CACHE-DEDUP")
            return Self.copy(proposal, height: height, width: width)
        case .proposal:
            return proposal
        case .precalculated(let height):
            return Self.copy(proposal, height: height)
        case .seeded(let height):
            seed = nil
            measuredHeight = height
            measuredWidth = proposal.size.width
            measuredAt = CACurrentMediaTime()
            return Self.copy(proposal, height: height)
        case .measure:
            return measure(proposal, in: cv!, layout: layout)
        }
    }
private func measure(_ proposal: UICollectionViewLayoutAttributes, in cv: UICollectionView,
                         layout: MessageListLayout?) -> UICollectionViewLayoutAttributes {
        let pinned = Self.subtree(of: contentView)
        var fitted = proposal
        let superSucceeded = SenkoCatchObjCException({
            withExtendedLifetime(pinned) { fitted = super.preferredLayoutAttributesFitting(proposal) }
        }, nil)
        guard superSucceeded else {
            Self.sizingLog.info("[CellSizing] ⚠️ super.preferredLayoutAttributesFitting threw — using fallback height")
            if let h = measuredHeight { return Self.copy(proposal, height: h) }
            return proposal
        }
        // A cached height measured at another width still answers while
        // UIKit's pass kept the proposed width (only an explicit clear forces
        // a new measure).
        if let h = measuredHeight, abs(proposal.size.width - fitted.size.width) < 1 {
            fitted.size.height = h
            CacheHits.note(&CacheHits.broad, tag: "CACHE-BROAD")
            return fitted
        }

        let started = generation
        let target = CGSize(width: proposal.size.width, height: UIView.layoutFittingCompressedSize.height)
        let t0 = CACurrentMediaTime()
        var size = CGSize(width: target.width, height: fitted.size.height)
        let fitSucceeded = SenkoCatchObjCException({
            withExtendedLifetime(pinned) {
                size = self.contentView.systemLayoutSizeFitting(target, withHorizontalFittingPriority: .required,
                                                                verticalFittingPriority: .fittingSizeLevel)
            }
        }, nil)
        guard fitSucceeded else {
            Self.sizingLog.info("[CellSizing] ⚠️ systemLayoutSizeFitting threw — using fallback height \(String(format: "%.0f", fitted.size.height))")
            return fitted
        }
        let ms = (CACurrentMediaTime() - t0) * 1000
        logMeasure(proposal: proposal, fit: size.height, ms: ms, in: cv)
        guard generation == started else { return fitted }
        #if DEBUG
        logHeightDisagreement(held: proposal.size.height, needs: size.height)
        #endif
        fitted.size.height = size.height
        // Under 4pt is an empty text block about to receive content; caching
        // it would keep the row collapsed when the text arrives.
        if size.height >= 4 {
            measuredHeight = size.height
            measuredWidth = proposal.size.width
            measuredAt = CACurrentMediaTime()
            if let key = contentKey, let layout {
                // The key is qualified with the markdown's async render state,
                // so a height measured before formulas rendered never seeds the
                // rendered layout.
                let qualified = Self.renderQualifiedKey(key, for: self)
                layout.recordMeasuredHeight(forKey: qualified, height: size.height, boundsWidth: cv.bounds.width)
                #if DEBUG
                AppLogger(category: "MemoWrite").info("[MemoWrite] key=\(qualified) h=\(String(format: "%.1f", size.height)) w=\(String(format: "%.0f", cv.bounds.width))")
                #endif
            }
        }
        #if DEBUG
        let address = String(format: "%p", Int(bitPattern: Unmanaged.passUnretained(self).toOpaque()))
        MessageListSnapshotCollector.captureIfEnabled(from: self, trigger: "cell.PLAF", triggerDetail: address)
        #endif
        return fitted
    }
private func logMeasure(proposal: UICollectionViewLayoutAttributes, fit: CGFloat, ms: Double, in cv: UICollectionView) {
Self.sizingLog.debug("Message row measured: height=\(fit), duration=\(ms)ms, item=\(proposal.indexPath.item)")
#if DEBUG
ScrollMetricsRecorder.shared.record(kind: "measure", idx: proposal.indexPath.item,
    a: Double(proposal.size.height), b: Double(fit), key: contentKey ?? "", src: "first",
    pos: cv.isDecelerating ? "decel" : (cv.isTracking ? "drag" : "idle"),
    offset: Double(cv.contentOffset.y), note: String(format: "%.1fms", ms), tag: metricsTag ?? "")
#endif
}
#if DEBUG
private func logHeightDisagreement(held: CGFloat, needs: CGFloat) {
Self.sizingLog.debug("Message row height differs: cached=\(held), measured=\(needs)")
}
#endif
private static func copy(_ a: UICollectionViewLayoutAttributes, height: CGFloat,
                             width: CGFloat? = nil) -> UICollectionViewLayoutAttributes {
        let c = a.copy() as! UICollectionViewLayoutAttributes
        if let width { c.size.width = width }
        c.size.height = height
        return c
    }
static func subtree(of view: UIView) -> [UIView] {
        var all: [UIView] = []
        func visit(_ v: UIView) {
            all.append(v)
            v.subviews.forEach(visit)
        }
        visit(view)
        return all
    }
static func renderQualifiedKey(_ key: String, for cell: UIView) -> String {
        guard let markdown = subtree(of: cell).lazy.compactMap({ $0 as? SelectableMarkdownTextView }).first else {
            return key
        }
        return "\(key):r\(markdown.asyncAttachmentRenderSignal())"
    }
override func prepareForReuse() {
for view in Self.subtree(of: self) {
    for interaction in view.interactions {
        (interaction as? UIContextMenuInteraction)?.dismissMenu()
    }
}
super.prepareForReuse()
clearCachedHeight()
heightFloor = nil
}
private enum CacheHits {
struct Counter { var hits = 0; var flushed: CFTimeInterval = 0 }
nonisolated(unsafe) static var dedup = Counter()
nonisolated(unsafe) static var broad = Counter()
static func note(_ counter: inout Counter, tag: String) {
            counter.hits &+= 1
            let now = CACurrentMediaTime()
            guard now - counter.flushed > 1.0 else { return }
            AppLogger(category: "ScrollStall").debug("[\(tag)] last1s hits=\(counter.hits)")
            counter.hits = 0
            counter.flushed = now
        }
}
}


final class CellStateBridgeV2: ObservableObject {
@Published var isActiveMessage = false
@Published var commandStartTime: Date?
@Published var onStop: (() -> Void)?
@Published var onRetry: (() -> Void)?
@Published var onEdit: (() -> Void)?
@Published var onDeleteFrom: (() -> Void)?
@Published var onWithdraw: (() -> Void)?
@Published var autoRetryAttempt = 0
@Published var autoRetryCountdown = 0
@Published var canResume = false
@Published var onResume: (() -> Void)?
@Published var onCompact: (() -> Void)?
@Published var onForceSync: (() -> Void)?
@Published var onCopyScreenshot: (() -> Void)?
@Published var onReadAloud: (() -> Void)?
@Published var onSpeakText: ((String) -> Void)?
@Published var isStreaming = false
@Published var browserPool: BrowserTabPool?
@Published var toolSnapshots: [ToolSnapshotItem] = []
@Published var detailBlock: AssistantBlock?
@Published var showUsage = false
@Published var usageContentVisible = false
var onShowCompactSummary: ((String) -> Void)?
var onShowFullError: ((String) -> Void)?
/// The footer drew a different set of rows than before; its row re-measures.
var onFooterDrawnShapeChange: (() -> Void)?
}


final class MessageListViewController: UIViewController {
var collectionView: UICollectionView!
var messageListLayout: MessageListLayout!
override func viewDidLoad() {
super.viewDidLoad()
let layout = MessageListLayout()
layout.itemSpacing = 8
messageListLayout = layout
let list = NoAnimationCollectionView(frame: view.bounds, collectionViewLayout: layout)
list.autoresizingMask = [.flexibleWidth, .flexibleHeight]
list.alwaysBounceVertical = true
list.keyboardDismissMode = .onDrag
list.backgroundColor = .clear
list.owningViewController = self
collectionView = list
view.addSubview(list)
}
override func viewDidLayoutSubviews() {
super.viewDidLayoutSubviews()
// iPhone Duo's outer display: the chat's title floats as a bubble with no bar behind it, so the top of the list
// fades under it instead of ending at a band with a line.
if #available(iOS 26, *), let collectionView {
    let style: UIScrollEdgeEffect.Style = WindowMetrics.hasSideRail(view.window) ? .soft : .automatic
    if collectionView.topEdgeEffect.style != style { collectionView.topEdgeEffect.style = style }
}
}
override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
super.viewWillTransition(to: size, with: coordinator)
coordinator.animate(alongsideTransition: { [weak self] _ in
    self?.collectionView?.collectionViewLayout.invalidateLayout()
}, completion: { [weak self] _ in
    self?.prewarmVisibleCellsAfterWidthChange()
})
}
func prewarmVisibleCellsAfterWidthChange() {
guard let collectionView else { return }
for cell in collectionView.visibleCells {
    Self.resetTableColumns(in: cell)
    (cell as? SelfSizingCell)?.clearCachedHeight()
}
collectionView.collectionViewLayout.invalidateLayout()
}
private static func resetTableColumns(in view: UIView) {
for element in SelfSizingCell.subtree(of: view) {
    guard let text = element as? SelectableMarkdownTextView else { continue }
    let range = NSRange(location: 0, length: text.textStorage.length)
    var invalidatedTable = false
    text.textStorage.enumerateAttribute(.attachment, in: range) { value, _, _ in
        if let table = value as? TableAttachment {
            table.invalidateCachedLayoutForWidthChange()
            invalidatedTable = true
        }
    }
    guard invalidatedTable else { continue }
    text.layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
    text.setNeedsLayout()
}
}
}
