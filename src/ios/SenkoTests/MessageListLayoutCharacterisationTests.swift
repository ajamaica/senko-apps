import UIKit
import XCTest
@testable import Senko

/// Characterisation of `MessageListLayout`, recorded on the layout as it was
/// before the chat-core PR 7 rewrite: frame computation (height sources,
/// spacing, footer hug, zero-height rows), cache remapping, the self-sizing
/// gate and deferral, offset adjustment, streaming spans, the content-keyed
/// memo, the visible-rect query and the debounced width purge.
@MainActor
final class MessageListLayoutCharacterisationTests: XCTestCase {

    func testFrameResolutionAndSpacing() {
        let rig = MLLayoutRig(count: 8)
        rig.layout.setEstimatedHeight(50, at: 1)
        rig.layout.setEstimatedHeight(30, at: 2)
        rig.layout.setPrecalcHeight(80, at: 2)
        rig.layout.setPrecalcHeight(90, at: 3)
        rig.relayout()
        rig.commit(3, 120)
        rig.layout.setEstimatedHeight(0, at: 4)
        rig.layout.setContentKey("f:x", at: 5)
        rig.layout.setEstimatedHeight(4, at: 5)
        rig.layout.setEstimatedHeight(36, at: 6)
        rig.layout.setContentKey("b:y", at: 7)
        rig.layout.setEstimatedHeight(10, at: 7)
        rig.relayout()
        MLGolden.check("layoutResolution", rig.frames() + "\n" + rig.caches(), MLGoldens.layoutResolution)
    }

    func testFooterHugPolicy() {
        let rig = MLLayoutRig(count: 9)
        for i in 0..<9 { rig.layout.setEstimatedHeight(20, at: i) }
        rig.layout.setContentKey("f:a", at: 2)          // hugs (default)
        rig.layout.setContentKey("f:b", at: 4)
        rig.layout.setFooterHug(false, at: 4)            // prominent: keeps spacing
        rig.layout.setContentKey("f:c", at: 6)
        rig.layout.setFooterHug(true, at: 6)
        rig.layout.setContentKey("f:d", at: 8)           // inside the streaming tail
        rig.layout.setContentKey("f:e", at: 0)           // first item: nothing precedes it
        rig.layout.streamingCellRanges = [7..<9]
        rig.relayout()
        var out = rig.frames()
        rig.layout.streamingCellRanges = []
        rig.relayout()
        out += "\n--- no streaming\n" + rig.frames()
        MLGolden.check("layoutFooterHug", out, MLGoldens.layoutFooterHug)
    }

    func testSeedGuardsAndRemap() {
        let rig = MLLayoutRig(count: 4)
        rig.commit(0, 111)
        rig.layout.setEstimatedHeight(10, at: 0)     // ignored: measured
        rig.layout.setPrecalcHeight(12, at: 0)       // ignored: measured
        rig.layout.setPrecalcHeight(44, at: 1)
        rig.layout.setEstimatedHeight(33, at: 1)
        rig.layout.setEstimatedHeight(55, at: 2)
        rig.relayout()
        rig.commit(3, 66)
        var out = rig.caches()
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), x = UUID()
        let old: [MessageListItem] = [.wholeMessage(a), .assistantHeader(b), .assistantBlock(b, c), .assistantFooter(d)]
        let new: [MessageListItem] = [.wholeMessage(x), .wholeMessage(a), .assistantBlock(b, c), .assistantFooter(d),
                                      .assistantHeader(x)]
        rig.layout.updateCacheForSnapshot(oldIds: old, newIds: new)
        rig.setCount(5)
        out += "\n--- remapped\n" + rig.caches() + "\n" + rig.frames()
        rig.layout.invalidateHeight(at: 2)
        rig.relayout()
        out += "\n--- invalidated 2\n" + rig.caches()
        rig.layout.clearHeightCache()
        rig.relayout()
        out += "\n--- cleared\n" + rig.caches() + "\n" + rig.frames()
        out += "\ncounts cached=\(rig.layout.debugCachedHeightCount) precalc=\(rig.layout.debugPrecalcHeightCount)"
        MLGolden.check("layoutSeedRemap", out, MLGoldens.layoutSeedRemap)
    }

    func testSelfSizingGate() {
        var out: [String] = []
        let pairs: [(CGFloat, CGFloat)] = [(100, 100.4), (100, 100.6), (100, 101.5), (100, 102.5),
                                           (100, 99.6), (100, 99), (100, 97), (100, 250), (100, 0)]
        for deferring in [false, true] {
            for cached in [false, true] {
                let rig = MLLayoutRig(count: 2)
                if cached { rig.commit(0, 100) }
                rig.layout.deferSelfSizing = deferring
                for (o, p) in pairs {
                    let r = rig.shouldInvalidate(0, from: o, to: p)
                    out.append("defer=\(deferring) cached=\(cached) \(MLGolden.f(o))→\(MLGolden.f(p)) = \(r) deferred=\(rig.layout.deferredHeightCount)")
                }
                rig.layout.applyDeferredHeights()
                rig.relayout()
                out.append("  after apply: deferred=\(rig.layout.deferredHeightCount) cache0=\(rig.layout.cachedHeight(at: 0).map(MLGolden.f) ?? "-")")
            }
        }
        MLGolden.check("layoutGate", out.joined(separator: "\n"), MLGoldens.layoutGate)
    }

    func testDeferredHeightsApplyOnThaw() {
        let rig = MLLayoutRig(count: 4)
        for i in 0..<4 { rig.commit(i, 100) }
        rig.relayout()
        rig.layout.deferSelfSizing = true
        _ = rig.shouldInvalidate(1, from: 100, to: 80)      // shrink → deferred
        _ = rig.shouldInvalidate(2, from: 100, to: 100.2)   // stable → not stored
        _ = rig.shouldInvalidate(3, from: 100, to: 140)     // growth → passes through
        var out = "deferred=\(rig.layout.deferredHeightCount)\n" + rig.frames()
        rig.layout.deferSelfSizing = false
        rig.layout.applyDeferredHeights()
        rig.relayout()
        out += "\n--- thawed\n" + rig.frames() + "\n" + rig.caches()
        MLGolden.check("layoutDeferred", out, MLGoldens.layoutDeferred)
    }

    func testOffsetAdjustment() {
        var out: [String] = []
        func rig() -> MLLayoutRig {
            let r = MLLayoutRig(count: 12, height: 600)
            for i in 0..<12 { r.commit(i, 200) }
            r.relayout()
            r.cv.contentOffset = CGPoint(x: 0, y: 1000)
            return r
        }
        // index 3: frame 624..824 (above viewport 1000..1600); 5: 1040 inside; 9: 1872 below
        for (label, idx, h) in [("above-grow", 3, 260.0), ("above-shrink", 3, 150.0), ("inside-grow", 5, 260.0),
                                ("inside-shrink", 5, 150.0), ("below", 9, 260.0), ("top-straddle", 4, 260.0)] {
            let r = rig()
            out.append("\(label) idx=\(idx) adj=\(MLGolden.f(r.commit(idx, CGFloat(h))))")
        }
        for pinning in [false, true] {
            for (label, h) in [("grow", 260.0), ("shrink", 150.0)] {
                let r = rig()
                r.layout.streamingCellRanges = [5..<7]
                r.layout.isAutoScrollPinning = pinning
                out.append("streaming-inside pin=\(pinning) \(label) adj=\(MLGolden.f(r.commit(5, CGFloat(h))))")
                let r2 = rig()
                r2.layout.streamingCellRanges = [2..<4, 9..<10]
                r2.layout.isAutoScrollPinning = pinning
                out.append("earlier-streaming-above pin=\(pinning) \(label) adj=\(MLGolden.f(r2.commit(3, CGFloat(h))))")
                out.append("tail-streaming-below pin=\(pinning) \(label) adj=\(MLGolden.f(r2.commit(11, CGFloat(h))))")
            }
        }
        let r = rig()
        r.layout.suppressContentOffsetAdjustment = true
        out.append("suppressed above adj=\(MLGolden.f(r.commit(3, 260)))")
        out.append("suppressed inside adj=\(MLGolden.f(r.commit(5, 260)))")
        out.append("cache after suppressed: \(r.layout.cachedHeight(at: 3).map(MLGolden.f) ?? "-") \(r.layout.cachedHeight(at: 5).map(MLGolden.f) ?? "-")")
        MLGolden.check("layoutOffsetAdjustment", out.joined(separator: "\n"), MLGoldens.layoutOffsetAdjustment)
    }

    func testStreamingSpans() {
        let rig = MLLayoutRig(count: 1)
        var out: [String] = []
        for ranges in [[], [4..<6], [2..<4, 7..<9], [1..<2, 3..<5, 8..<9]] as [[Range<Int>]] {
            rig.layout.streamingCellRanges = ranges
            let flags = (0..<12).map { rig.layout.isStreamingCell($0) ? "1" : "0" }.joined()
            out.append("\(ranges) → \(flags) index=\(rig.layout.streamingCellIndex.map(String.init) ?? "nil") active=\(rig.layout.hasActiveStreaming)")
        }
        MLGolden.check("layoutStreaming", out.joined(separator: "\n"), MLGoldens.layoutStreaming)
    }

    func testMeasuredHeightMemo() {
        let rig = MLLayoutRig(count: 3)
        let l = rig.layout
        var out: [String] = []
        l.recordMeasuredHeight(forKey: "b:1", height: 120, boundsWidth: 390)
        l.recordMeasuredHeight(forKey: "w:2", height: 3.9, boundsWidth: 390)   // too small
        l.recordMeasuredHeight(forKey: "w:3", height: 50, boundsWidth: 1)      // no width
        l.recordMeasuredHeight(forKey: "f:4", height: 48, boundsWidth: 390)    // footers never memoized
        l.recordMeasuredHeight(forKey: "h:5", height: 28, boundsWidth: 390)
        for (k, w) in [("b:1", 390.0), ("b:1", 390.9), ("b:1", 391.0), ("b:1", 389.2), ("w:2", 390), ("w:3", 1),
                       ("f:4", 390), ("h:5", 390), ("zz", 390)] {
            out.append("\(k)@\(w) → \(l.measuredHeight(forKey: k, width: CGFloat(w)).map(MLGolden.f) ?? "nil")")
        }
        l.setContentKey("b:1", at: 0)
        l.invalidateHeight(at: 0)
        out.append("after invalidateHeight(0): b:1 → \(l.measuredHeight(forKey: "b:1", width: 390).map(MLGolden.f) ?? "nil")")
        l.invalidateMemo(forKey: "h:5")
        out.append("after invalidateMemo(h:5): \(l.measuredHeight(forKey: "h:5", width: 390).map(MLGolden.f) ?? "nil")")
        l.recordMeasuredHeight(forKey: "b:9", height: 70, boundsWidth: 390)
        l.recordMeasuredHeight(forKey: "b:9", height: 75, boundsWidth: 600)
        out.append("overwrite b:9 @390 → \(l.measuredHeight(forKey: "b:9", width: 390).map(MLGolden.f) ?? "nil") @600 → \(l.measuredHeight(forKey: "b:9", width: 600).map(MLGolden.f) ?? "nil")")
        l.setFooterHug(false, at: 2)
        l.setContentKey("f:z", at: 2)
        l.clearHeightCache()
        out.append("after clear: b:9 → \(l.measuredHeight(forKey: "b:9", width: 600).map(MLGolden.f) ?? "nil")")
        MLGolden.check("layoutMemo", out.joined(separator: "\n"), MLGoldens.layoutMemo)
    }

    func testVisibleRectQuery() {
        let rig = MLLayoutRig(count: 20, height: 600)
        for i in 0..<20 { rig.layout.setEstimatedHeight(CGFloat(50 + (i % 4) * 25), at: i) }
        rig.relayout()
        var out: [String] = []
        for rect in [CGRect(x: 0, y: 0, width: 390, height: 600), CGRect(x: 0, y: 300, width: 390, height: 200),
                     CGRect(x: 0, y: 1200, width: 390, height: 600), CGRect(x: 0, y: 5000, width: 390, height: 100),
                     CGRect(x: 0, y: -200, width: 390, height: 100)] {
            let got = (rig.layout.layoutAttributesForElements(in: rect) ?? []).map { "\($0.indexPath.item)" }
            out.append("\(rect.minY)+\(rect.height): \(got.joined(separator: ","))")
        }
        out.append("item 25 → \(rig.layout.layoutAttributesForItem(at: IndexPath(item: 25, section: 0)) == nil ? "nil" : "attrs")")
        let empty = MLLayoutRig(count: 0)
        out.append("empty → \(empty.layout.layoutAttributesForElements(in: CGRect(x: 0, y: 0, width: 10, height: 10)).map { "\($0.count)" } ?? "nil")")
        MLGolden.check("layoutVisibleRect", out.joined(separator: "\n"), MLGoldens.layoutVisibleRect)
    }

    func testWidthChangePurgeIsDebounced() async throws {
        let rig = MLLayoutRig(count: 4, width: 390)
        rig.commit(0, 100)
        rig.layout.setPrecalcHeight(70, at: 1)
        rig.layout.setEstimatedHeight(60, at: 2)
        rig.layout.recordMeasuredHeight(forKey: "b:k", height: 99, boundsWidth: 390)
        rig.layout.setContentKey("f:q", at: 3)
        rig.layout.setFooterHug(false, at: 3)
        rig.relayout()
        var out: [String] = []
        let same = rig.layout.shouldInvalidateLayout(forBoundsChange: CGRect(x: 0, y: 50, width: 390, height: 600))
        out.append("scroll-only bounds change → \(same)")
        // First settle: the purge baseline starts at width 0, so the current width counts as a change.
        rig.cv.frame.size.width = 500
        let wide = rig.layout.shouldInvalidateLayout(forBoundsChange: CGRect(x: 0, y: 0, width: 600, height: 600))
        out.append("width 390→600 (view now 500) → \(wide)")
        try await Task.sleep(for: .milliseconds(120))
        rig.relayout()
        out.append("purge skipped while width differs:\n" + rig.caches())
        let again = rig.layout.shouldInvalidateLayout(forBoundsChange: CGRect(x: 0, y: 0, width: 500, height: 600))
        out.append("width →500 matches view → \(again)")
        try await Task.sleep(for: .milliseconds(120))
        rig.relayout()
        out.append("after settle:\n" + rig.caches() + "\n" + rig.frames())
        out.append("memo b:k@390 → \(rig.layout.measuredHeight(forKey: "b:k", width: 390).map(MLGolden.f) ?? "nil")")
        // Changing back and forth within the debounce window keeps only the last.
        rig.commit(0, 100)
        rig.relayout()
        rig.cv.frame.size.width = 390
        _ = rig.layout.shouldInvalidateLayout(forBoundsChange: CGRect(x: 0, y: 0, width: 300, height: 600))
        _ = rig.layout.shouldInvalidateLayout(forBoundsChange: CGRect(x: 0, y: 0, width: 390, height: 600))
        try await Task.sleep(for: .milliseconds(120))
        rig.relayout()
        out.append("bounce 500→390:\n" + rig.caches())
        let zero = rig.layout.shouldInvalidateLayout(forBoundsChange: CGRect(x: 0, y: 0, width: 0, height: 600))
        out.append("zero width → \(zero)")
        MLGolden.check("layoutWidthPurge", out.joined(separator: "\n"), MLGoldens.layoutWidthPurge)
    }

    func testZeroWidthSkipsPrepare() {
        let rig = MLLayoutRig(count: 3, width: 390)
        rig.layout.setEstimatedHeight(40, at: 0)
        rig.relayout()
        let before = rig.frames()
        rig.cv.frame.size.width = 0
        rig.layout.setEstimatedHeight(10, at: 1)
        rig.relayout()
        MLGolden.check("layoutZeroWidth", before + "\n--- zero width\n" + rig.frames(), MLGoldens.layoutZeroWidth)
    }
}
