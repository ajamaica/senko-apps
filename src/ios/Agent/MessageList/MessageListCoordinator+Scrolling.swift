import UIKit

// Scroll position, insets, the jump buttons, and the scroll-view delegate.
extension CollectionViewMessageListV3.Coordinator {
    typealias Policy = MessageListScrollPolicy

    // MARK: Insets and composer

    /// The composer / floating bar height changed: apply the new base inset
    /// and, if the user was following the bottom (or sitting at it, measured
    /// before the inset moved the max offset), re-pin in either direction.
    func composerHeightChanged(to base: CGFloat, inputBarHeight: CGFloat) {
        guard abs(baseBottomInset - base) > 0.5, let cv = collectionView else { return }
        let previous = baseBottomInset
        let wasNearBottom = isNearBottom()
        baseBottomInset = base
        cv.contentInset.bottom = base
        guard Policy.shouldRepinForInsetChange(mode: scrollMode, wasNearBottom: wasNearBottom) else { return }
        if previous >= base {
            AppLogger(category: "ScrollDiag").info("[ScrollDiag][baseInsetShrink] \(String(format: "%.2f", previous))→\(String(format: "%.2f", base)) inputBar=\(String(format: "%.2f", inputBarHeight)) offset=\(String(format: "%.1f", cv.contentOffset.y)) — re-pinning to hide the UIKit clamp")
        }
        scrollMode = .autoScrolling
        scrollToBottomNow(animated: false)
    }

    /// iOS 26+ places content under the bars itself; older systems needed
    /// 8pt so the first bubble did not touch an opaque navigation bar.
    var baseContentInsetTop: CGFloat {
        if #available(iOS 26, *) { return 0 } else { return 8 }
    }

    func applyTopInset() {
        guard let cv = collectionView, abs(cv.contentInset.top - baseContentInsetTop) > 0.5 else { return }
        cv.contentInset.top = baseContentInsetTop
    }

    /// Focusing the composer while following the bottom re-pins (animated)
    /// once the keyboard has moved the composer.
    func inputFocusChanged(to focused: Bool) {
        guard focused != lastInputFocused else { return }
        let following = scrollMode == .autoScrolling && isNearBottom()
        lastInputFocused = focused
        guard following else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Policy.focusRepinDelay) { [weak self] in
            self?.scrollToBottomNow(animated: true)
        }
    }

    /// The only writer of `contentInset.bottom` besides a composer change:
    /// base plus any sub-viewport inflation (`MessageListScrollPolicy.compensation`),
    /// then, while following, the resting offset. Returns whether
    /// compensation is active.
    @discardableResult
    func applySubViewportCompensation(caller: String = "?", forceRelax: Bool = false) -> Bool {
        guard let cv = collectionView else { return false }
        let base = baseBottomInset
        let before = cv.contentInset.bottom
        let c = Policy.compensation(metrics: MessageListScrollMetrics(cv), baseBottomInset: base, forceRelax: forceRelax)
        switch c.reason {
        case .engage, .grow, .relaxForced, .relaxSafe:
            let reason: String
            switch c.reason {
            case .relaxForced: reason = "RELAX-FORCED"
            case .relaxSafe: reason = "RELAX-SAFE (rawMaxOff≥priorInfl)"
            case .engage: reason = "ENGAGE (overflow=\(String(format: "%.0f", c.overflow)))"
            default: reason = "GROW (overflow=\(String(format: "%.0f", c.overflow)))"
            }
            AppLogger(category: "SubViewport").info("[CHANGE] from=\(caller) bottomInset \(String(format: "%.1f", before))→\(String(format: "%.1f", c.bottomInset)) Δ\(String(format: "%+.1f", c.bottomInset - before)) — \(reason)")
            cv.contentInset.bottom = c.bottomInset
        case .hold:
            // Inflation held by the grow-only rule: reserved space under the
            // last bubble that nothing on screen explains.
            AppLogger(category: "BottomGapDiag").info(
                "[BottomGapDiag][HOLD] from=\(caller) inflation=\(String(format: "%.1f", c.inflation)) "
                + "inset=\(String(format: "%.1f", before)) base=\(String(format: "%.1f", base)) "
                + "rawMaxOff=\(String(format: "%.1f", c.rawMaxOffset)) overflow=\(String(format: "%.1f", c.overflow)) "
                + "needsComp=\(c.active) canRelax=\(c.canRelax) — inflated inset retained")
        case .none:
            break
        }
        if scrollMode == .autoScrolling,
           let target = Policy.pinOffset(metrics: MessageListScrollMetrics(cv), baseBottomInset: base) {
            cv.contentOffset.y = target
        }
        return c.active
    }

    // MARK: Content size

    /// The content-size observer: follow growth while auto-scrolling, clamp
    /// shrinks, hold the bottom during the post-load window, keep the
    /// compensation and bottom flags current.
    func contentSizeChanged(_ cv: UICollectionView, from oldHeight: CGFloat, to newHeight: CGFloat) {
        guard !isFlushing, newHeight != oldHeight else { return }
        let delta = newHeight - oldHeight
        var metrics = MessageListScrollMetrics(cv)
        metrics.contentHeight = newHeight
        let change = Policy.contentSizeChange(
            oldHeight: oldHeight, metrics: metrics, mode: scrollMode, sessionClampActive: clampAfterSessionLoad,
            clampExpired: Date() >= clampDeadline, animatingToBottom: isAnimatingScrollToBottom,
            tracking: cv.isTracking, decelerating: cv.isDecelerating, justSettled: settleJustFinished)

        if change.sessionClamp {
            if case .offset(let y) = change.pin { cv.contentOffset.y = y }
            if change.endSessionClamp { clampAfterSessionLoad = false }
            vm?.contentSizeDeltaSignal.send(delta)
            return
        }
        switch change.pin {
        case .offset(let y):
            if change.pinnedDuringGesture {
                AppLogger(category: "StreamDiag").info("[KVO] ⚠️ PIN-WHILE-SCROLLING contentSize grew +\(String(format: "%.0f", delta)) offset \(String(format: "%.0f", cv.contentOffset.y))→\(String(format: "%.0f", metrics.maxOffset)) tracking=\(cv.isTracking) decel=\(cv.isDecelerating) — MODE SHOULD BE userBrowsing")
            }
            cv.contentOffset.y = y
        case .deferUntilAnimationEnds:
            scheduleCoalescedScroll()
        case .none:
            break
        }
        if change.grewWhileBrowsing {
            AppLogger(category: "StreamDiag").info("[KVO] contentSize grew +\(String(format: "%.0f", delta)) IN BROWSE MODE — no pin. offset=\(String(format: "%.0f", cv.contentOffset.y)) tracking=\(cv.isTracking) decel=\(cv.isDecelerating)")
        }
        if let y = change.settleShrinkClamp {
            // UIKit would hard-clamp the offset after the settle re-flow; doing
            // it first, unanimated, avoids the visible jump.
            AppLogger(category: "Settle").debug("[Settle] POST-SETTLE SHRINK clamp offset \(String(format: "%.1f→%.1f", cv.contentOffset.y, y)) contentSize \(String(format: "%.1f→%.1f", oldHeight, newHeight))")
            UIView.performWithoutAnimation { cv.contentOffset.y = y }
        }
        vm?.contentSizeDeltaSignal.send(delta)
        applySubViewportCompensation(caller: "contentSizeKVO")
        // UIKit only reports scrolling when the offset moves; short content
        // can grow past the viewport without that, so sync here too.
        if let vm {
            publishNearBottom(isNearBottom(), to: vm)
        }
        syncScrollFlags()
    }

    // MARK: Position queries

    func isNearBottom() -> Bool { isWithinBottom(Policy.nearBottomThreshold) }

    /// True with no collection view (nothing to scroll to).
    func isWithinBottom(_ threshold: CGFloat) -> Bool {
        guard let cv = collectionView else { return true }
        return MessageListScrollMetrics(cv).isWithinBottom(threshold)
    }

    /// The first message's top is showing (hides the up button).
    func isAtContentTop(_ threshold: CGFloat = 8) -> Bool {
        guard let cv = collectionView else { return false }
        return MessageListScrollMetrics(cv).isAtTop(threshold)
    }

    /// Push near-bottom / at-top to the view model, only on change (each
    /// write re-evaluates every observing SwiftUI view).
    func syncScrollFlags() {
        guard let vm else { return }
        let nearBottom = isNearBottom()
        if currentNearBottomFlag(vm) != nearBottom {
            AppLogger(category: "ScrollDiag").info("[ScrollDiag][syncScrollFlags] isNearBottom \(currentNearBottomFlag(vm))→\(nearBottom) \(Self.nbDump(collectionView))")
            publishNearBottom(nearBottom, to: vm)
        }
        publishAtFirstTurn(isAtContentTop(), to: vm)
    }

    private func currentNearBottomFlag(_ vm: AIChatViewModel) -> Bool {
        writesScrollFlagsToViewModel ? vm.isNearBottom : listNearBottom
    }

    /// The near-bottom flag: this list's, and the view model's too when this is the chat screen's list.
    func publishNearBottom(_ value: Bool, to vm: AIChatViewModel) {
        listNearBottom = value
        if writesScrollFlagsToViewModel, vm.isNearBottom != value { vm.isNearBottom = value }
    }

    func publishAtFirstTurn(_ value: Bool, to vm: AIChatViewModel) {
        listAtFirstTurn = value
        if writesScrollFlagsToViewModel, vm.isAtFirstTurn != value { vm.isAtFirstTurn = value }
    }

    /// The near-bottom inputs, for logs.
    static func nbDump(_ cv: UICollectionView?) -> String {
        guard let cv else { return "cv=nil→isWithinBottom RETURNS TRUE" }
        let m = MessageListScrollMetrics(cv)
        func f(_ v: CGFloat) -> String { String(format: "%.0f", v) }
        return "off=\(f(m.offsetY)) cs=\(f(m.contentHeight)) bh=\(f(m.boundsHeight)) adjBot=\(f(m.adjustedBottom)) maxOff=\(f(m.maxOffset)) diff=\(f(m.maxOffset - m.offsetY))"
    }

    // MARK: Scrolling

    func scrollToLastItem(animated: Bool = false) {
        guard let cv = collectionView else { return }
        let section = cv.numberOfSections - 1
        guard section >= 0 else { return }
        let count = cv.numberOfItems(inSection: section)
        guard count > 0 else { return }
        cv.scrollToItem(at: IndexPath(item: count - 1, section: section), at: .bottom, animated: animated)
    }

    /// To the bottom: through compensation when the content is short,
    /// otherwise to the max offset (animated for the jump button, with a
    /// flag resync once it settles).
    func scrollToBottomNow(animated: Bool = false) {
        guard let cv = collectionView else { return }
        if applySubViewportCompensation(caller: "scrollToBottom") {
            syncScrollFlags()
            return
        }
        guard let y = Policy.bottomTarget(MessageListScrollMetrics(cv)) else { return }
        let target = CGPoint(x: 0, y: y)
        // Already there, no animation would run and so nothing would clear the mark: a plain jump instead.
        if animated, abs(cv.contentOffset.y - y) > 0.5 {
            // Cleared by the end-of-animation callback, not here.
            isAnimatingScrollToBottom = true
            cv.setContentOffset(target, animated: true)
            DispatchQueue.main.async { [weak self] in self?.syncScrollFlags() }
        } else {
            cv.contentOffset = target
            syncScrollFlags()
        }
    }

    /// The message of the row at the top of the viewport.
    private func topVisibleMessage(_ cv: UICollectionView) -> UUID? {
        cv.indexPathsForVisibleItems.min().flatMap { dataSource?.itemIdentifier(for: $0) }?.messageId
    }

    /// Diagnostics: (index of the user turn at the viewport top, turn count).
    func currentViewportUserTurn() -> (index: Int, total: Int) {
        guard let cv = collectionView, let vm, dataSource != nil else { return (-1, 0) }
        let messages = vm.messages
        let userIds = messages.compactMap { $0.role == .user ? $0.id : nil }
        guard let anchor = MessageListPlan.turnAnchor(topMessage: topVisibleMessage(cv), messages: messages,
                                                      userIds: userIds) else { return (-1, 0) }
        return (userIds.firstIndex(of: anchor) ?? -1, userIds.count)
    }

    /// The up button: the current turn's user message, then one turn further
    /// back per tap (staying at the first). Leaves the scroll mode alone.
    func scrollToPreviousUserTurn(animated: Bool = true) {
        guard let cv = collectionView, let vm, let ds = dataSource else { return }
        let messages = vm.messages
        guard !messages.isEmpty else { return }
        let userIds = messages.compactMap { $0.role == .user ? $0.id : nil }
        guard let anchor = MessageListPlan.turnAnchor(topMessage: topVisibleMessage(cv), messages: messages,
                                                      userIds: userIds) else {
            // No user message in the chat: the top is the only place to go.
            if cv.numberOfSections > 0, cv.numberOfItems(inSection: 0) > 0 {
                cv.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: animated)
            }
            return
        }
        let target = MessageListPlan.upButtonTarget(anchor: anchor, lastJumped: lastJumpedUserId, userIds: userIds)
        guard let row = ds.snapshot().itemIdentifiers.first(where: { $0 == .wholeMessage(target) }),
              let ip = ds.indexPath(for: row) else {
            AppLogger(category: "ScrollDiag").info("[ScrollDiag][prevUserTurn] no row for target=\(target.uuidString.prefix(8))")
            return
        }
        lastJumpedUserId = target
        let fromTurn = userIds.firstIndex(of: anchor) ?? -1
        let toTurn = userIds.firstIndex(of: target) ?? -1
        let topIndex = topVisibleMessage(cv).flatMap { id in messages.firstIndex { $0.id == id } } ?? 0
        AppLogger(category: "ScrollDiag").info("[ScrollDiag][prevUserTurn][CALL] curTurn=\(fromTurn) targetTurn=\(toTurn)/\(userIds.count) topMsgIdx=\(topIndex) currentAnchor=\(anchor.uuidString.prefix(8)) target=\(target.uuidString.prefix(8)) ip=\(ip.section).\(ip.item) \(Self.nbDump(cv))")
        #if DEBUG
        ScrollMetricsRecorder.shared.record(kind: "prevUserTurn", idx: toTurn, a: Double(fromTurn), b: Double(userIds.count),
                                            pos: "call buttonsVisible=\(!messages.isEmpty && !isNearBottom())",
                                            offset: Double(cv.contentOffset.y), note: Self.nbDump(cv))
        #endif
        cv.scrollToItem(at: ip, at: .top, animated: animated)
        // Resync the button flags now, and again after UIKit's animation
        // (which may not report a final scroll at the settled offset).
        DispatchQueue.main.async { [weak self] in self?.resyncAfterJump("sync-immediate") }
        if animated {
            DispatchQueue.main.asyncAfter(deadline: .now() + Policy.jumpResyncDelay) { [weak self] in
                self?.resyncAfterJump("sync-0.4s")
            }
        }
    }

    private func resyncAfterJump(_ phase: String) {
        #if DEBUG
        let cv = collectionView
        ScrollMetricsRecorder.shared.record(kind: "prevUserTurn", a: isNearBottom() ? 1 : 0,
                                            b: listNearBottom ? 1 : 0, pos: phase,
                                            offset: Double(cv?.contentOffset.y ?? -9999), note: Self.nbDump(cv))
        #endif
        syncScrollFlags()
    }

    // MARK: Prefetching

    /// Estimates for rows about to appear, unless they already have a real or
    /// precalculated height (estimates of rich markdown can be expensive).
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard vm != nil, let layout else { return }
        let messages = rowMessages
        for ip in indexPaths {
            let i = ip.item
            guard layout.cachedHeight(at: i) == nil, !layout.hasPrecalcHeight(at: i),
                  i < previousSnapshotIds.count else { continue }
            layout.setEstimatedHeight(MessageListHeightEstimator.estimate(previousSnapshotIds[i], in: messages,
                                                                          width: maxContentWidth), at: i)
        }
    }

    // MARK: Gestures

    /// A drag starts: stop following, end the load clamp and the up-button
    /// walk, freeze shrinking rows, and hold streaming UI updates.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        AppLogger(category: "ScrollDiag").info("[ScrollDiag][willBeginDragging] offset=\(String(format: "%.0f", scrollView.contentOffset.y)) contentSize=\(String(format: "%.0f", scrollView.contentSize.height)) visibleCells=\(self.collectionView?.visibleCells.count ?? -1)")
        #if DEBUG
        decelMeter?.stop()
        #endif
        scrollMode = .userBrowsing
        clampAfterSessionLoad = false
        lastJumpedUserId = nil
        layout?.deferSelfSizing = true
        vm?.setStreamingUIUpdatesSuspended(true)
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        decelTargetOffset = targetContentOffset.pointee.y
        #if DEBUG
        AppLogger(category: "ScrollDecel").info("[ScrollDecel][willEndDragging] vy=\(String(format: "%.0f", velocity.y))pt/s offset=\(String(format: "%.0f", scrollView.contentOffset.y)) → target=\(String(format: "%.0f", self.decelTargetOffset)) projDist=\(String(format: "%.0f", self.decelTargetOffset - scrollView.contentOffset.y)) cs=\(String(format: "%.0f", scrollView.contentSize.height))")
        #endif
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settleAfterInteraction(scrollView) }
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) {
        let now = CACurrentMediaTime()
        decelStartTime = now
        decelLastFrameTime = now
        decelStartOffset = scrollView.contentOffset.y
        decelFrameCount = 0
        decelSlowFrameCount = 0
        #if DEBUG
        AppLogger(category: "ScrollDecel").info("[ScrollDecel][BEGIN] offset=\(String(format: "%.0f", self.decelStartOffset)) target=\(String(format: "%.0f", self.decelTargetOffset)) decelDist=\(String(format: "%.0f", self.decelTargetOffset - self.decelStartOffset)) visibleCells=\(self.collectionView?.visibleCells.count ?? -1) deferSelfSizing=\((self.layout?.deferSelfSizing ?? false) ? 1 : 0)")
        startDecelMeter()
        #endif
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if decelStartTime > 0 {
            #if DEBUG
            let ms = (CACurrentMediaTime() - decelStartTime) * 1000
            AppLogger(category: "ScrollDecel").info("[ScrollDecel][END] dur=\(String(format: "%.0f", ms))ms frames=\(self.decelFrameCount) slowFrames=\(self.decelSlowFrameCount) offset \(String(format: "%.0f→%.0f", self.decelStartOffset, scrollView.contentOffset.y)) (target was \(String(format: "%.0f", self.decelTargetOffset)))")
            decelMeter?.logSummary()
            decelMeter?.stop()
            #endif
            decelStartTime = 0
        }
        DispatchQueue.main.async { [weak self] in self?.settleAfterInteraction(scrollView) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        logDecelFrameIfSlow(scrollView)
        #if DEBUG
        ScrollMetricsRecorder.shared.record(kind: "scroll", a: scrollView.contentOffset.y, b: scrollView.contentSize.height,
                                            pos: scrollView.isDecelerating ? "decel" : (scrollView.isTracking ? "drag" : "idle"),
                                            offset: scrollView.contentOffset.y)
        #endif
        if let vm {
            // Change-gated: every write re-renders every observing view.
            let nearBottom = isNearBottom()
            if currentNearBottomFlag(vm) != nearBottom {
                #if DEBUG
                let turn = currentViewportUserTurn()
                ScrollMetricsRecorder.shared.record(kind: "nbChange", idx: turn.index, a: nearBottom ? 1 : 0,
                                                    b: Double(turn.total),
                                                    pos: "buttonsVisible=\(!vm.messages.isEmpty && !nearBottom)",
                                                    offset: Double(scrollView.contentOffset.y),
                                                    note: Self.nbDump(collectionView))
                #endif
                publishNearBottom(nearBottom, to: vm)
            }
            publishAtFirstTurn(isAtContentTop(), to: vm)
            vm.contentOffsetYSignal.send(scrollView.contentOffset.y)
        }
        if settleJustFinished {
            let jump = scrollView.contentOffset.y - lastLoggedOffset
            if abs(jump) > 2 {
                AppLogger(category: "Settle").debug("[Settle] POST-SETTLE JUMP offset \(String(format: "%.1f→%.1f", self.lastLoggedOffset, scrollView.contentOffset.y)) delta=\(String(format: "%.1f", jump)) tracking=\(scrollView.isTracking) decel=\(scrollView.isDecelerating) contentSize=\(String(format: "%.1f", scrollView.contentSize.height))")
                settleJustFinished = false
            }
        }
        sampleScrollTrajectory(scrollView)
    }

    /// [ScrollStall] One line per second: offset, distance, mode, phase.
    private func sampleScrollTrajectory(_ scrollView: UIScrollView) {
        scrollSamples += 1
        let now = CACurrentMediaTime()
        guard now - lastScrollFlush > 1.0 else { return }
        let offset = scrollView.contentOffset.y
        AppLogger(category: "ScrollStall").debug("[SCR] last1s samples=\(self.scrollSamples) offset=\(String(format: "%.0f", offset)) Δdist=\(String(format: "%.0f", abs(offset - self.lastScrollFlushOffset))) cs=\(String(format: "%.0f", scrollView.contentSize.height)) mode=\(self.scrollMode == .autoScrolling ? "auto" : "browse") tracking=\(scrollView.isTracking ? 1 : 0) decel=\(scrollView.isDecelerating ? 1 : 0) deferred=\((self.layout?.deferSelfSizing ?? false) ? 1 : 0)")
        scrollSamples = 0
        lastScrollFlushOffset = offset
        lastScrollFlush = now
    }

    /// The animated scroll ended; clamp if the content shrank meanwhile.
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isAnimatingScrollToBottom = false
        guard let cv = collectionView, let y = Policy.clampAfterAnimation(MessageListScrollMetrics(cv)) else { return }
        cv.contentOffset.y = y
    }

    /// Status-bar tap scrolled to the top: the user is browsing.
    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        scrollMode = .userBrowsing
    }

    // MARK: Settle

    /// A gesture ended. Re-follow only when flush with the bottom; thaw the
    /// layout and apply the heights held back while browsing (keeping the
    /// numeric offset when browsing); let markdown views apply corrections
    /// they skipped; resume streaming UI; flush a deferred snapshot.
    func settleAfterInteraction(_ scrollView: UIScrollView) {
        let atBottom = isWithinBottom(Policy.reacquireThreshold)
        let nearBottom = isNearBottom()
        if atBottom { scrollMode = .autoScrolling }
        guard let layout, let cv = collectionView else { return }
        AppLogger(category: "Settle").debug("[Settle] BEGIN mode=\(self.scrollMode == .autoScrolling ? "auto" : "browse") nearBottom=\(nearBottom) offset=\(String(format: "%.1f", cv.contentOffset.y)) contentSize=\(String(format: "%.1f", cv.contentSize.height)) deferredHeights=\(layout.deferredHeightCount) hasPendingSnapshot=\(self.hasPendingSnapshot)")
        layout.deferSelfSizing = false
        for cell in cv.visibleCells {
            for case let markdown as SelectableMarkdownTextView in SelfSizingCell.subtree(of: cell) {
                markdown.consumeDeferredCorrectionIfNeeded()
            }
        }
        // How far the row at the top moves on screen across the flush (the
        // settle jitter users see).
        let anchor = cv.indexPathsForVisibleItems.min()
        let anchorY = anchor.flatMap { layout.layoutAttributesForItem(at: $0)?.frame.minY }
        let savedOffset = cv.contentOffset.y
        isFlushing = true
        layout.applyDeferredHeights()
        layout.suppressContentOffsetAdjustment = true
        layout.invalidateLayout()
        // The pass the two marks are for runs while they are still on.
        cv.layoutIfNeeded()
        layout.suppressContentOffsetAdjustment = false
        isFlushing = false
        if scrollMode == .userBrowsing {
            // The rows being read stay where they were: the offset follows the top row's move.
            let moved = anchor.flatMap { layout.layoutAttributesForItem(at: $0)?.frame.minY }.map { after in
                after - (anchorY ?? after)
            } ?? 0
            // Kept between the top and the bottom, should the rows above have shrunk past either.
            let top = -cv.adjustedContentInset.top
            let bottom = max(cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom, top)
            cv.contentOffset.y = min(max(savedOffset + moved, top), bottom)
        }
        if let anchor, let before = anchorY {
            cv.layoutIfNeeded()
            let after = layout.layoutAttributesForItem(at: anchor)?.frame.minY ?? before
            let shift = (after - cv.contentOffset.y) - (before - savedOffset)
            #if DEBUG
            ScrollMetricsRecorder.shared.record(kind: "settle", idx: anchor.item, a: shift, b: after - before,
                                                offset: Double(cv.contentOffset.y),
                                                note: String(format: "savedOff=%.0f", savedOffset))
            #endif
            if abs(shift) > 0.5 {
                AppLogger(category: "SettleJitter").info("[SettleJitter][settle-shift] anchor=idx\(anchor.item) screenΔ=\(String(format: "%+.1f", shift)) frameY \(String(format: "%.0f", before))→\(String(format: "%.0f", after)) offset \(String(format: "%.0f", savedOffset))→\(String(format: "%.0f", cv.contentOffset.y))")
            }
        }
        vm?.setStreamingUIUpdatesSuspended(false)
        if hasPendingSnapshot {
            DispatchQueue.main.async { [weak self] in self?.flushPendingSnapshotIfNeeded(caller: "settle") }
        }
        lastLoggedOffset = cv.contentOffset.y
        settleJustFinished = true
        settleMarkGeneration += 1
        let mark = settleMarkGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + Policy.settleShrinkWindow) { [weak self] in
            guard let self, self.settleMarkGeneration == mark else { return }
            self.settleJustFinished = false
        }
        AppLogger(category: "Settle").debug("[Settle] END offset=\(String(format: "%.1f", cv.contentOffset.y)) contentSize=\(String(format: "%.1f", cv.contentSize.height))")
    }

    // MARK: Deceleration diagnostics

    /// [ScrollDecel] A long gap between scroll callbacks during deceleration.
    /// (Not necessarily a dropped frame: UIKit stops calling back when the
    /// offset stops changing; the DEBUG display-link meter measures frames.)
    private func logDecelFrameIfSlow(_ scrollView: UIScrollView) {
        #if DEBUG
        guard decelStartTime > 0, scrollView.isDecelerating else { return }
        let now = CACurrentMediaTime()
        let gap = now - decelLastFrameTime
        decelLastFrameTime = now
        decelFrameCount += 1
        guard gap > decelSlowFrameThreshold else { return }
        decelSlowFrameCount += 1
        let offset = scrollView.contentOffset.y
        AppLogger(category: "ScrollDecel").warning("[ScrollDecel][SLOW] +\(String(format: "%.0f", (now - self.decelStartTime) * 1000))ms into decel gap=\(String(format: "%.1f", gap * 1000))ms offset=\(String(format: "%.0f", offset)) pastStart=\(offset >= self.decelStartOffset) remainToTarget=\(String(format: "%.0f", self.decelTargetOffset - offset)) visibleCells=\(self.collectionView?.visibleCells.count ?? -1) frame#\(self.decelFrameCount)")
        #endif
    }

    #if DEBUG
    private func startDecelMeter() {
        decelMeter?.stop()
        decelMeter = DecelFrameMeter { [weak self] in
            (self?.collectionView?.contentOffset.y ?? 0, self?.decelTargetOffset ?? 0, self?.decelStartTime ?? 0)
        }
        decelMeter?.start()
    }
    #endif
}

#if DEBUG
/// [DecelDisplayLink] Measures real frame intervals during a deceleration;
/// a gap over 1.5× the vsync interval is a dropped frame.
final class DecelFrameMeter: NSObject {
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var frames = 0
    private var drops = 0
    private var minGap: Double = .infinity
    private var maxGap: Double = 0
    private var expected: Double = 16.67
    /// (offset, decel target, decel start time)
    private let context: () -> (CGFloat, CGFloat, CFTimeInterval)

    init(context: @escaping () -> (CGFloat, CGFloat, CFTimeInterval)) {
        self.context = context
    }

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard lastTimestamp != 0 else {
            lastTimestamp = link.timestamp
            expected = (link.targetTimestamp - link.timestamp) * 1000
            return
        }
        let gap = (link.timestamp - lastTimestamp) * 1000
        lastTimestamp = link.timestamp
        frames += 1
        minGap = min(minGap, gap)
        maxGap = max(maxGap, gap)
        guard gap > expected * 1.5 else { return }
        drops += 1
        let (offset, target, start) = context()
        let missed = Int((gap / expected).rounded()) - 1
        AppLogger(category: "ScrollDecel").warning("[DecelDisplayLink][DROP] +\(String(format: "%.0f", (CACurrentMediaTime() - start) * 1000))ms into decel gap=\(String(format: "%.1f", gap))ms (expected \(String(format: "%.1f", self.expected))ms, ~\(missed) frame(s) dropped) offset=\(String(format: "%.0f", offset)) remainToTarget=\(String(format: "%.0f", target - offset)) frame#\(self.frames)")
    }

    func logSummary() {
        guard frames > 0 else { return }
        let (_, _, start) = context()
        let ms = (CACurrentMediaTime() - start) * 1000
        let fps = Double(frames) / (ms / 1000)
        AppLogger(category: "ScrollDecel").info("[DecelDisplayLink][SUMMARY] dur=\(String(format: "%.0f", ms))ms frames=\(self.frames) drops=\(self.drops) actualFps=\(String(format: "%.1f", fps)) gapRange=[\(String(format: "%.1f", self.minGap.isFinite ? self.minGap : 0))..\(String(format: "%.1f", self.maxGap))]ms expected=\(String(format: "%.1f", self.expected))ms")
    }
}
#endif

// MARK: - Viewport

/// What part of a transcript's content shows, and a way to bring a part of it into view, for a row that has to know
/// (Code's approval card: Allow waits until the whole command has been on screen). Found as the delegate of the
/// collection view a row sits in; nothing else asks, so other chats behave as before.
@MainActor
protocol MessageListViewport: AnyObject {
    /// The content showing, in the collection view's coordinates: under the top bars and above the composer (not the
    /// empty inset a short transcript adds below its content).
    func visibleContentRect() -> CGRect
    /// Stops following the bottom and scrolls so `rect` (collection view coordinates) shows: all of it when it fits,
    /// otherwise its top.
    func reveal(_ rect: CGRect)
}

extension CollectionViewMessageListV3.Coordinator: MessageListViewport {
    func visibleContentRect() -> CGRect {
        guard let cv = collectionView else { return .zero }
        let top = cv.adjustedContentInset.top
        let bottom = baseBottomInset + cv.safeAreaInsets.bottom
        return CGRect(x: cv.bounds.minX, y: cv.bounds.minY + top, width: cv.bounds.width,
                      height: max(0, cv.bounds.height - top - bottom))
    }

    func reveal(_ rect: CGRect) {
        guard let cv = collectionView else { return }
        let visible = visibleContentRect()
        let gap: CGFloat = 8
        var y = cv.contentOffset.y
        if rect.height + 2 * gap <= visible.height {
            // Fits: the least scroll that shows all of it.
            if rect.minY - gap < visible.minY { y -= visible.minY - (rect.minY - gap) }
            else if rect.maxY + gap > visible.maxY { y += (rect.maxY + gap) - visible.maxY }
        } else {
            // Taller than the view: its top at the top.
            y += (rect.minY - gap) - visible.minY
        }
        let metrics = MessageListScrollMetrics(cv)
        y = min(max(y, -metrics.adjustedTop), max(-metrics.adjustedTop, metrics.maxOffset))
        scrollMode = .userBrowsing
        guard abs(y - cv.contentOffset.y) > 0.5 else { return }
        cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: y), animated: false)
        syncScrollFlags()
    }
}
