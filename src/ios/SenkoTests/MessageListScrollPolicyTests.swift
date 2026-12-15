import UIKit
import XCTest
@testable import Senko

/// Unit tests for `MessageListScrollPolicy`: bottom/top tests, the
/// content-size reaction, sub-viewport compensation and pinning, the
/// after-apply decision and the small helpers.
final class MessageListScrollPolicyTests: XCTestCase {
    private typealias P = MessageListScrollPolicy

    private func m(offset: CGFloat = 0, content: CGFloat = 2000, bounds: CGFloat = 700, top: CGFloat = 0,
                   bottom: CGFloat = 118, safeTop: CGFloat = 0, safeBottom: CGFloat = 0,
                   inset: CGFloat = 118) -> MessageListScrollMetrics {
        MessageListScrollMetrics(offsetY: offset, contentHeight: content, boundsHeight: bounds, adjustedTop: top,
                                 adjustedBottom: bottom, safeTop: safeTop, safeBottom: safeBottom, insetBottom: inset)
    }

    func testBottomAndTop() {
        XCTAssertEqual(m().maxOffset, 1418)
        XCTAssertTrue(m(offset: 1398.1).isWithinBottom(20))
        XCTAssertFalse(m(offset: 1398).isWithinBottom(20))
        XCTAssertTrue(m(offset: 1415).isWithinBottom(P.reacquireThreshold))
        XCTAssertFalse(m(offset: 1414).isWithinBottom(P.reacquireThreshold))
        XCTAssertEqual(m(content: 100).clampedMaxOffset, 0)
        XCTAssertTrue(m(offset: -42, top: 50).isAtTop())
        XCTAssertFalse(m(offset: -41.9, top: 50).isAtTop())
        XCTAssertEqual(P.streamingFlushInterval(.autoScrolling), 0.1)
        XCTAssertEqual(P.streamingFlushInterval(.userBrowsing), 3.0)
    }

    private func change(old: CGFloat, _ metrics: MessageListScrollMetrics, mode: MessageListScrollMode = .autoScrolling,
                        clamp: Bool = false, expired: Bool = false, animating: Bool = false, tracking: Bool = false,
                        decel: Bool = false, settled: Bool = false) -> P.ContentSizeChange {
        P.contentSizeChange(oldHeight: old, metrics: metrics, mode: mode, sessionClampActive: clamp, clampExpired: expired,
                            animatingToBottom: animating, tracking: tracking, decelerating: decel, justSettled: settled)
    }

    func testContentSizeChange() {
        // Session clamp: pin to the clamped max, end when expired, nothing else.
        var c = change(old: 1900, m(offset: 5), mode: .userBrowsing, clamp: true, expired: true)
        XCTAssertTrue(c.sessionClamp)
        XCTAssertEqual(c.pin, .offset(1418))
        XCTAssertTrue(c.endSessionClamp)
        c = change(old: 50, m(content: 100), clamp: true)
        XCTAssertEqual(c.pin, .none)
        XCTAssertFalse(c.endSessionClamp)
        // Growth while following: never pulls the offset back.
        XCTAssertEqual(change(old: 1900, m(offset: 1300)).pin, .offset(1418))
        XCTAssertEqual(change(old: 1900, m(offset: 1500)).pin, .offset(1500))
        XCTAssertEqual(change(old: 1900, m(offset: 1300), animating: true).pin, .deferUntilAnimationEnds)
        XCTAssertTrue(change(old: 1900, m(offset: 1300), tracking: true).pinnedDuringGesture)
        XCTAssertEqual(change(old: 90, m(content: 100)).pin, .none)
        // Growth while browsing: diagnostic only.
        c = change(old: 1900, m(offset: 300), mode: .userBrowsing)
        XCTAssertEqual(c.pin, .none)
        XCTAssertTrue(c.grewWhileBrowsing)
        // Shrinks clamp past-the-end offsets unless a gesture owns them.
        XCTAssertEqual(change(old: 2100, m(offset: 1500)).pin, .offset(1418))
        XCTAssertEqual(change(old: 2100, m(offset: 1500), decel: true).pin, .none)
        XCTAssertEqual(change(old: 2100, m(offset: 1500), tracking: true).pin, .offset(1418))
        XCTAssertEqual(change(old: 2100, m(offset: 1500), mode: .userBrowsing, tracking: true).pin, .none)
        XCTAssertEqual(change(old: 2100, m(offset: 1500), mode: .userBrowsing).pin, .offset(1418))
        XCTAssertEqual(change(old: 2100, m(offset: 1000)).pin, .none)
        // The post-settle clamp sees the offset after the first clamp, and needs
        // the same no-gesture condition, so it never has anything left to do.
        for mode in [MessageListScrollMode.autoScrolling, .userBrowsing] {
            for (t, d) in [(false, false), (true, false), (false, true)] {
                XCTAssertNil(change(old: 2100, m(offset: 1500), mode: mode, tracking: t, decel: d, settled: true).settleShrinkClamp)
            }
        }
    }

    func testCompensation() {
        // The overflow and the natural max offset are the same quantity
        // (contentHeight - bounds + safeTop + base), so "overflows but cannot
        // scroll" never holds: compensation never engages. What remains is
        // releasing an inset inflated by someone else.
        for content: CGFloat in [100, 532, 600, 2000] {
            let c = P.compensation(metrics: m(content: content, bounds: 700, safeTop: 50, inset: 118),
                                   baseBottomInset: 118, forceRelax: false)
            XCTAssertFalse(c.active)
            XCTAssertEqual(c.overflow, c.rawMaxOffset)
            XCTAssertEqual(c.reason, .none)
            XCTAssertEqual(c.bottomInset, 118)
        }
        // Inflated by 132 while the natural range (68) has not caught up: hold.
        var c = P.compensation(metrics: m(content: 600, bounds: 700, safeTop: 50, inset: 250), baseBottomInset: 118, forceRelax: false)
        XCTAssertEqual(c.reason, .hold)
        XCTAssertEqual(c.bottomInset, 250)
        XCTAssertEqual(c.inflation, 132)
        // Natural scrolling caught up: relax safely.
        c = P.compensation(metrics: m(content: 900, bounds: 700, safeTop: 50, inset: 250), baseBottomInset: 118, forceRelax: false)
        XCTAssertEqual(c.reason, .relaxSafe)
        XCTAssertEqual(c.bottomInset, 118)
        c = P.compensation(metrics: m(content: 500, bounds: 700, safeTop: 50, inset: 250), baseBottomInset: 118, forceRelax: true)
        XCTAssertEqual(c.reason, .relaxForced)
        XCTAssertEqual(c.bottomInset, 118)
    }

    func testPinOffset() {
        XCTAssertEqual(P.pinOffset(metrics: m(offset: 0, content: 2000, bottom: 118), baseBottomInset: 118), 1418)
        XCTAssertNil(P.pinOffset(metrics: m(offset: 1418, content: 2000, bottom: 118), baseBottomInset: 118))
        // Inflated inset: rest against the base, not the inflation.
        XCTAssertEqual(P.pinOffset(metrics: m(offset: 0, content: 650, bottom: 300), baseBottomInset: 118), 68)
        // Short content: the max offset is below the top limit, so nothing moves.
        XCTAssertNil(P.pinOffset(metrics: m(offset: 10, content: 100, top: 62, bottom: 118), baseBottomInset: 118))
        // Never past the inflated end.
        XCTAssertEqual(P.pinOffset(metrics: m(offset: 0, content: 2000, bottom: 150, safeBottom: 34), baseBottomInset: 118), 1450)
    }

    func testAfterApplyAndHelpers() {
        XCTAssertEqual(P.afterApply(metrics: m(offset: 1500), rowsShrank: true, mode: .autoScrolling), .clampAfterShrink(1418))
        XCTAssertEqual(P.afterApply(metrics: m(offset: 1000), rowsShrank: true, mode: .autoScrolling), .pin(1418))
        XCTAssertEqual(P.afterApply(metrics: m(offset: 1000), rowsShrank: false, mode: .userBrowsing), .compensate)
        XCTAssertEqual(P.afterApply(metrics: m(content: 100), rowsShrank: false, mode: .autoScrolling), .compensate)
        XCTAssertTrue(P.shouldRepinForInsetChange(mode: .userBrowsing, wasNearBottom: true))
        XCTAssertFalse(P.shouldRepinForInsetChange(mode: .userBrowsing, wasNearBottom: false))
        XCTAssertEqual(P.bottomTarget(m()), 1418)
        XCTAssertNil(P.bottomTarget(m(content: 100)))
        XCTAssertEqual(P.clampAfterAnimation(m(offset: 1500)), 1418)
        XCTAssertNil(P.clampAfterAnimation(m(offset: 1418)))
    }
}
