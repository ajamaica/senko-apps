import UIKit
import XCTest
@testable import Senko

/// Unit tests for the layout's pure parts: the height ledger, streaming
/// spans, frame stacking / visibility / offset correction, the self-sizing
/// shortcut and the collection view's pass and edge-scroll decisions.
final class MessageListLayoutModelTests: XCTestCase {

    func testLedgerResolutionAndSeedGuards() {
        var l = MessageListHeightLedger()
        XCTAssertEqual(l.height(at: 0), 200)
        XCTAssertEqual(l.source(at: 0), .def)
        l.seedEstimate(30, at: 0)
        XCTAssertEqual(l.source(at: 0), .est)
        l.seedPrecalculated(40, at: 0)
        XCTAssertEqual(l.height(at: 0), 40)
        l.recordMeasured(50, at: 0)
        l.seedEstimate(1, at: 0)
        l.seedPrecalculated(2, at: 0)
        XCTAssertEqual(l.height(at: 0), 50)
        XCTAssertEqual(l.precalculated[0], 40)
        l.defaultHeight = 10
        XCTAssertEqual(l.height(at: 9), 10)
    }

    func testLedgerRemapForgetAndReset() {
        var l = MessageListHeightLedger()
        let a = MessageListItem.wholeMessage(UUID()), b = MessageListItem.assistantHeader(UUID())
        let c = MessageListItem.assistantFooter(UUID())
        l.recordMeasured(11, at: 0)
        l.seedPrecalculated(22, at: 1)
        l.seedEstimate(33, at: 2)
        l.remap(from: [a, b, c], to: [c, a])
        XCTAssertEqual(l.measured, [1: 11])
        XCTAssertEqual(l.precalculated, [:])
        XCTAssertEqual(l.estimated, [0: 33])
        l.setKey("b:k", at: 1)
        l.memoize(90, forKey: "b:k", boundsWidth: 390)
        l.forgetMeasured(at: 1)
        XCTAssertNil(l.measured[1])
        XCTAssertNil(l.memoHeight(forKey: "b:k", width: 390))
        l.memoize(90, forKey: "b:z", boundsWidth: 390)
        l.setFooterHug(false, at: 3)
        l.dropWidthDependentHeights()
        XCTAssertEqual(l.memoHeight(forKey: "b:z", width: 390.5), 90)
        l.reset()
        XCTAssertNil(l.memoHeight(forKey: "b:z", width: 390))
        XCTAssertNil(l.key(at: 1))
    }

    func testLedgerMemoRulesAndHug() {
        var l = MessageListHeightLedger()
        l.memoize(3.9, forKey: "b:a", boundsWidth: 390)
        l.memoize(50, forKey: "b:b", boundsWidth: 1)
        l.memoize(50, forKey: "f:c", boundsWidth: 390)
        XCTAssertNil(l.memoHeight(forKey: "b:a", width: 390))
        XCTAssertNil(l.memoHeight(forKey: "b:b", width: 1))
        XCTAssertNil(l.memoHeight(forKey: "f:c", width: 390))
        l.memoize(50, forKey: "w:D", boundsWidth: 390)
        XCTAssertEqual(l.memoHeight(forKey: "w:D", width: 389.1), 50)
        XCTAssertNil(l.memoHeight(forKey: "w:D", width: 391))
        l.setKey("f:x", at: 4)
        XCTAssertTrue(l.hugsPrevious(4))
        l.setFooterHug(false, at: 4)
        XCTAssertFalse(l.hugsPrevious(4))
        l.setKey("b:x", at: 5)
        l.setFooterHug(true, at: 5)
        XCTAssertFalse(l.hugsPrevious(5))
    }

    func testAdmitAndThaw() {
        var l = MessageListHeightLedger()
        XCTAssertFalse(l.admit(preferred: 100.4, original: 100, at: 0, deferring: false))
        XCTAssertTrue(l.admit(preferred: 100.6, original: 100, at: 0, deferring: true))
        l.recordMeasured(100, at: 0)
        XCTAssertFalse(l.admit(preferred: 101.9, original: 100, at: 0, deferring: false))
        XCTAssertTrue(l.admit(preferred: 97, original: 100, at: 0, deferring: false))
        XCTAssertFalse(l.admit(preferred: 80, original: 100, at: 0, deferring: true))
        XCTAssertFalse(l.admit(preferred: 100.3, original: 100, at: 0, deferring: true))
        XCTAssertEqual(l.deferred, [0: 80])
        XCTAssertTrue(l.admit(preferred: 150, original: 100, at: 0, deferring: true))
        l.recordMeasured(80.2, at: 1)
        _ = l.admit(preferred: 80, original: 100, at: 1, deferring: true)
        let thawed = l.thawDeferred().sorted { $0.index < $1.index }
        XCTAssertEqual(thawed.map(\.applied), [true, false])
        XCTAssertEqual(thawed[0].old, 100)
        XCTAssertEqual(l.measured[0], 80)
        XCTAssertEqual(l.measured[1], 80.2)
        XCTAssertTrue(l.deferred.isEmpty)
    }

    func testStreamingSpans() {
        var s = MessageListStreamingSpans()
        XCTAssertFalse(s.contains(0))
        XCTAssertNil(s.tailStart)
        s.ranges = [2..<4, 7..<9]
        XCTAssertEqual((0..<12).map { s.contains($0) }, [false, false, true, true, false, false, false, true, true, true, true, true])
        XCTAssertEqual(s.tailStart, 7)
    }

    func testStacking() {
        let heights: [CGFloat] = [10, 20, 0, 5, 30]
        let r = MessageListFrames.stack(count: 5, width: 100, spacing: 8, height: { heights[$0] },
                                        hugsPrevious: { $0 == 3 || $0 == 4 }, isStreaming: { $0 == 4 })
        XCTAssertEqual(r.frames.map(\.minY), [0, 18, 46, 46, 59])
        XCTAssertEqual(r.contentHeight, 89)
        XCTAssertEqual(r.frames.map(\.width), Array(repeating: 100, count: 5))
        XCTAssertEqual(MessageListFrames.stack(count: 0, width: 1, spacing: 8, height: { _ in 1 },
                                               hugsPrevious: { _ in false }, isStreaming: { _ in false }).contentHeight, 0)
    }

    func testVisibleIndices() {
        let frames = (0..<10).map { CGRect(x: 0, y: CGFloat($0) * 100, width: 10, height: 100) }
        XCTAssertEqual(MessageListFrames.indices(in: frames, near: CGRect(x: 0, y: 300, width: 10, height: 200)), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(MessageListFrames.indices(in: frames, near: CGRect(x: 0, y: 5000, width: 10, height: 100)), [])
    }

    func testOffsetCorrection() {
        func c(_ y: CGFloat, _ h: CGFloat, _ d: CGFloat, streaming: Bool = false, pinned: Bool = false) -> CGFloat? {
            MessageListFrames.offsetCorrection(rowFrame: CGRect(x: 0, y: y, width: 1, height: h), viewportTop: 1000,
                                               viewportHeight: 600, delta: d, isStreaming: streaming, pinnedToBottom: pinned)
        }
        XCTAssertEqual(c(600, 400, 50), 50)                       // above (bottom on the line)
        XCTAssertEqual(c(1000, 0, 50), 50)                        // zero-height at the top is "inside"
        XCTAssertNil(c(900, 200, 50))                             // straddles the top
        XCTAssertEqual(c(1200, 100, -20), -20)                    // inside
        XCTAssertNil(c(1200, 100, 20, streaming: true))           // streaming inside
        XCTAssertEqual(c(1200, 100, 20, streaming: true, pinned: true), 20)
        XCTAssertNil(c(1200, 100, -20, streaming: true, pinned: true))
        XCTAssertNil(c(1700, 100, 20))                            // below
        XCTAssertEqual(c(1700, 100, 20, streaming: true, pinned: true), 20)
        XCTAssertEqual(MessageListFrames.position(of: CGRect(x: 0, y: 0, width: 1, height: 1000), viewportTop: 1000, viewportHeight: 600), "above")
        XCTAssertEqual(MessageListFrames.position(of: CGRect(x: 0, y: 1599, width: 1, height: 1), viewportTop: 1000, viewportHeight: 600), "inside")
        XCTAssertEqual(MessageListFrames.position(of: CGRect(x: 0, y: 1600, width: 1, height: 1), viewportTop: 1000, viewportHeight: 600), "below")
    }

    func testSelfSizingShortcutOrder() {
        typealias S = SelfSizingShortcut
        var x = S.Inputs(proposedWidth: 358, cachedHeight: 80, cachedWidth: 358.5, isAttached: false,
                         isStreamingRow: true, precalculated: 70, seedHeight: 60, seedWidth: 390, collectionWidth: 390)
        XCTAssertEqual(S.decide(x), .cached(height: 80, width: 358.5))    // even detached, even streaming
        x.cachedWidth = 300
        XCTAssertEqual(S.decide(x), .proposal)
        x.isAttached = true
        XCTAssertEqual(S.decide(x), .precalculated(70))
        x.precalculated = nil
        XCTAssertEqual(S.decide(x), .seeded(60))
        x.collectionWidth = 391
        XCTAssertEqual(S.decide(x), .measure)
        x.isStreamingRow = false
        x.precalculated = 70
        x.collectionWidth = 390.9
        XCTAssertEqual(S.decide(x), .seeded(60))
    }

    func testPassStyleAndEdgeScroll() {
        typealias V = NoAnimationCollectionView
        func style(applying: Bool = false, bg: Bool = false, window: Bool = true, touch: Bool = false,
                   glide: Bool = true, streaming: Bool = true, overflows: Bool = true, nested: Bool = false) -> V.PassStyle {
            V.passStyle(applyingSnapshot: applying, backgrounded: bg, inWindow: window, interacting: touch,
                        glideEnabled: glide, streaming: streaming, overflows: overflows, nested: nested)
        }
        XCTAssertEqual(style(applying: true), .skip)
        XCTAssertEqual(style(bg: true), .skip)
        XCTAssertEqual(style(window: false), .skip)
        XCTAssertEqual(style(touch: true), .gesture)
        XCTAssertEqual(style(), .glide)
        XCTAssertEqual(style(glide: false), .still)
        XCTAssertEqual(style(streaming: false), .still)
        XCTAssertEqual(style(overflows: false), .still)
        XCTAssertEqual(style(nested: true), .still)

        let bounds = CGRect(x: 0, y: 500, width: 390, height: 600)
        func dir(_ y: CGFloat, offset: CGFloat = 500) -> CGFloat {
            V.edgeDirection(touchY: y, bounds: bounds, offsetY: offset, insetTop: 0, insetBottom: 100, contentHeight: 2000)
        }
        XCTAssertEqual(dir(570), -1)
        XCTAssertEqual(dir(570, offset: 0.4), 0)
        XCTAssertEqual(dir(600), 0)
        XCTAssertEqual(dir(1030), 1)
        XCTAssertEqual(dir(1030, offset: 1499.6), 0)
        XCTAssertEqual(V.edgeDirection(touchY: 10, bounds: .zero, offsetY: 0, insetTop: 0, insetBottom: 0, contentHeight: 10), 0)
        XCTAssertEqual(V.edgeStep(direction: 1, offsetY: 1495, insetTop: 0, insetBottom: 100, contentHeight: 2000, boundsHeight: 600), 1500)
        XCTAssertNil(V.edgeStep(direction: 1, offsetY: 1499.8, insetTop: 0, insetBottom: 100, contentHeight: 2000, boundsHeight: 600))
        XCTAssertEqual(V.edgeStep(direction: -1, offsetY: 5, insetTop: 20, insetBottom: 0, contentHeight: 2000, boundsHeight: 600), -7)
    }
}
