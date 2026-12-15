import UIKit

/// The scroll state the policy reads, captured from the collection view.
struct MessageListScrollMetrics: Equatable {
    var offsetY: CGFloat
    var contentHeight: CGFloat
    var boundsHeight: CGFloat
    /// `adjustedContentInset` (inset + safe area).
    var adjustedTop: CGFloat
    var adjustedBottom: CGFloat
    var safeTop: CGFloat
    var safeBottom: CGFloat
    /// The raw `contentInset.bottom` (which compensation inflates).
    var insetBottom: CGFloat

    init(offsetY: CGFloat = 0, contentHeight: CGFloat = 0, boundsHeight: CGFloat = 0, adjustedTop: CGFloat = 0,
         adjustedBottom: CGFloat = 0, safeTop: CGFloat = 0, safeBottom: CGFloat = 0, insetBottom: CGFloat = 0) {
        self.offsetY = offsetY
        self.contentHeight = contentHeight
        self.boundsHeight = boundsHeight
        self.adjustedTop = adjustedTop
        self.adjustedBottom = adjustedBottom
        self.safeTop = safeTop
        self.safeBottom = safeBottom
        self.insetBottom = insetBottom
    }

    init(_ cv: UIScrollView) {
        self.init(offsetY: cv.contentOffset.y, contentHeight: cv.contentSize.height, boundsHeight: cv.bounds.height,
                  adjustedTop: cv.adjustedContentInset.top, adjustedBottom: cv.adjustedContentInset.bottom,
                  safeTop: cv.safeAreaInsets.top, safeBottom: cv.safeAreaInsets.bottom,
                  insetBottom: cv.contentInset.bottom)
    }

    /// The bottom resting offset (may be negative when content is short).
    var maxOffset: CGFloat { contentHeight - boundsHeight + adjustedBottom }

    /// `maxOffset` floored at zero, used for clamping.
    var clampedMaxOffset: CGFloat { max(0, maxOffset) }

    func isWithinBottom(_ threshold: CGFloat) -> Bool { maxOffset - offsetY < threshold }

    func isAtTop(_ threshold: CGFloat = 8) -> Bool { offsetY <= -adjustedTop + threshold }
}

/// Whether the list follows new content or holds still for a reading user.
enum MessageListScrollMode: Equatable {
    /// Content growth keeps the bottom pinned.
    case autoScrolling
    /// The user is reading above the bottom; layout changes keep the offset.
    case userBrowsing
}

/// Pure scroll decisions for the transcript. The coordinator reads the
/// geometry, asks here, and applies the answer.
enum MessageListScrollPolicy {
    /// Within this of the bottom counts as "at the bottom" for the
    /// jump-to-bottom button and for staying pinned.
    static let nearBottomThreshold: CGFloat = 20
    /// Re-arming auto-scroll after a gesture needs the content flush with the
    /// bottom; with the 20pt threshold a small trackpad scroll up snapped back.
    static let reacquireThreshold: CGFloat = 4

    /// How often streaming content re-flows the layout: briskly while the user
    /// watches the bottom, rarely while they read elsewhere.
    static func streamingFlushInterval(_ mode: MessageListScrollMode) -> TimeInterval {
        mode == .autoScrolling ? 0.1 : 3.0
    }

    /// Delay batching near-simultaneous scroll requests into one.
    static let coalescedScrollDelay: TimeInterval = 0.08
    /// How long after a session load the bottom stays clamped (async
    /// thumbnails and images keep correcting heights meanwhile).
    static let sessionLoadClampWindow: TimeInterval = 8.0
    /// Focusing the composer re-pins after the keyboard animation.
    static let focusRepinDelay: TimeInterval = 0.3
    /// A post-settle shrink clamp is only considered for this long.
    static let settleShrinkWindow: TimeInterval = 0.5
    /// The second up-button resync, after UIKit's scroll animation.
    static let jumpResyncDelay: TimeInterval = 0.4

    // MARK: Content size changes

    struct ContentSizeChange: Equatable {
        enum Pin: Equatable {
            /// Set the offset (plain assignment).
            case offset(CGFloat)
            /// An animated scroll is in flight: retry via the coalesced scroll.
            case deferUntilAnimationEnds
            case none
        }
        /// During the post-load clamp the rest of the reaction is skipped.
        var sessionClamp: Bool = false
        var endSessionClamp: Bool = false
        var pin: Pin = .none
        /// Pinning while the user is touching (diagnostic: mode should be browsing).
        var pinnedDuringGesture: Bool = false
        /// Growth seen while browsing (diagnostic only).
        var grewWhileBrowsing: Bool = false
        /// A shrink right after a settle: clamp without animation.
        var settleShrinkClamp: CGFloat?
    }

    /// How the list reacts to content height going from `oldHeight` to
    /// `metrics.contentHeight`. Browsing never moves the offset for growth;
    /// shrinking clamps an offset past the new end unless a gesture owns it.
    static func contentSizeChange(oldHeight: CGFloat, metrics: MessageListScrollMetrics, mode: MessageListScrollMode,
                                  sessionClampActive: Bool, clampExpired: Bool, animatingToBottom: Bool,
                                  tracking: Bool, decelerating: Bool, justSettled: Bool) -> ContentSizeChange {
        var change = ContentSizeChange()
        let newHeight = metrics.contentHeight
        let delta = newHeight - oldHeight
        if sessionClampActive {
            change.sessionClamp = true
            if metrics.clampedMaxOffset > 0 { change.pin = .offset(metrics.clampedMaxOffset) }
            change.endSessionClamp = clampExpired
            return change
        }
        var offset = metrics.offsetY
        if delta > 0, mode == .autoScrolling {
            if animatingToBottom {
                change.pin = .deferUntilAnimationEnds
            } else if metrics.maxOffset > 0 {
                change.pinnedDuringGesture = tracking || decelerating
                offset = max(offset, metrics.maxOffset)
                change.pin = .offset(offset)
            }
        } else if delta > 0 {
            change.grewWhileBrowsing = true
        } else if delta < 0 {
            let limit = metrics.clampedMaxOffset
            let gestureOwnsIt = mode == .autoScrolling ? decelerating : (tracking || decelerating)
            if offset > limit, !gestureOwnsIt {
                offset = limit
                change.pin = .offset(limit)
            }
        }
        if justSettled, delta < -1, !tracking, !decelerating, offset > metrics.clampedMaxOffset {
            change.settleShrinkClamp = metrics.clampedMaxOffset
        }
        return change
    }

    // MARK: Sub-viewport compensation

    struct Compensation: Equatable {
        enum Reason: Equatable { case engage, grow, relaxForced, relaxSafe, hold, none }
        /// The bottom inset to apply (equal to the current one when unchanged).
        let bottomInset: CGFloat
        let reason: Reason
        /// Content overflows the visible area while UIKit sees nothing to scroll.
        let active: Bool
        // Diagnostics
        let overflow: CGFloat
        let rawMaxOffset: CGFloat
        let inflation: CGFloat
        let canRelax: Bool
    }

    /// Short content that still reaches under the composer: UIKit thinks
    /// nothing needs scrolling (max offset ≤ 0), so the hidden rows could not
    /// be scrolled into view. Inflate the bottom inset by the overflow. The
    /// inflation only grows while needed and is released when forced or when
    /// natural scrolling has caught up (releasing then moves nothing), so a
    /// stream crossing the threshold does not snap by the overflow.
    static func compensation(metrics: MessageListScrollMetrics, baseBottomInset base: CGFloat,
                             forceRelax: Bool) -> Compensation {
        let visible = metrics.boundsHeight - metrics.safeTop - base
        let overflow = metrics.contentHeight - visible
        let rawMaxOffset = metrics.contentHeight - metrics.boundsHeight + base + metrics.safeTop
        let active = overflow > 0 && rawMaxOffset <= 0
        let current = metrics.insetBottom
        let inflation = max(0, current - base)
        let canRelax = rawMaxOffset >= inflation - 0.5
        let desired: CGFloat
        if active {
            desired = max(current, base + overflow)
        } else if forceRelax || canRelax {
            desired = base
        } else {
            desired = current
        }
        let reason: Compensation.Reason
        if abs(current - desired) > 0.5 {
            if desired < current {
                reason = forceRelax ? .relaxForced : .relaxSafe
            } else if active && current <= base + 0.5 {
                reason = .engage
            } else {
                reason = .grow
            }
        } else {
            reason = inflation > 0.5 ? .hold : .none
        }
        return Compensation(bottomInset: desired, reason: reason, active: active, overflow: overflow,
                            rawMaxOffset: rawMaxOffset, inflation: inflation, canRelax: canRelax)
    }

    /// While auto-scrolling, the offset that rests the last row on the
    /// composer: pinned against the BASE inset (the inflation is scroll room,
    /// not resting position), kept within [-top, the inflated max]. Nil when
    /// nothing should move. `metrics` must be read after the inset write.
    static func pinOffset(metrics: MessageListScrollMetrics, baseBottomInset base: CGFloat) -> CGFloat? {
        let raw = metrics.contentHeight - metrics.boundsHeight + base + metrics.safeBottom
        let top = -metrics.adjustedTop
        let target = min(max(raw, top), metrics.maxOffset)
        guard target > top - 0.5, abs(metrics.offsetY - target) > 0.5 else { return nil }
        return target
    }

    // MARK: After a snapshot apply

    enum AfterApply: Equatable {
        /// Rows were removed and the offset is past the new end.
        case clampAfterShrink(CGFloat)
        /// Following the bottom: pin, then re-check once self-sizing settles.
        case pin(CGFloat)
        /// Short content or browsing: let compensation track the content.
        case compensate
    }

    static func afterApply(metrics: MessageListScrollMetrics, rowsShrank: Bool,
                           mode: MessageListScrollMode) -> AfterApply {
        let limit = metrics.clampedMaxOffset
        if rowsShrank && metrics.offsetY > limit { return .clampAfterShrink(limit) }
        if mode == .autoScrolling && limit > 0 { return .pin(limit) }
        return .compensate
    }

    /// When the composer's height changes, re-pin if the user was following
    /// (or sitting at) the bottom, in both directions: growth enlarges the
    /// max offset, and a shrink would otherwise be clamped by UIKit as a jump.
    static func shouldRepinForInsetChange(mode: MessageListScrollMode, wasNearBottom: Bool) -> Bool {
        mode == .autoScrolling || wasNearBottom
    }

    /// The jump-to-bottom target; nil when the content does not scroll.
    static func bottomTarget(_ metrics: MessageListScrollMetrics) -> CGFloat? {
        metrics.maxOffset > 0 ? metrics.maxOffset : nil
    }

    /// An animated scroll that ended past the (possibly shrunk) end.
    static func clampAfterAnimation(_ metrics: MessageListScrollMetrics) -> CGFloat? {
        metrics.offsetY > metrics.clampedMaxOffset ? metrics.clampedMaxOffset : nil
    }
}
