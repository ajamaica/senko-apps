import Combine
import UIKit

// What makes the list update: view-model publishers and signals,
// notifications, the streaming subscription, and the deferred-snapshot flushes.
extension CollectionViewMessageListV3.Coordinator {

    // MARK: View model binding

    /// SwiftUI handed the reused coordinator a different view model: drop
    /// every subscription on the old one, bind the new one, and push the
    /// current snapshot and scroll flags into it (otherwise its isNearBottom
    /// would sit at the default and the jump buttons never show).
    func rebindViewModelIfNeeded(_ newVM: AIChatViewModel) {
        guard vm !== newVM else { return }
        let replaced = vm != nil
        #if DEBUG
        ScrollMetricsRecorder.shared.record(kind: "rebind", a: replaced ? 1 : 0, note: Self.nbDump(collectionView))
        #endif
        AppLogger(category: "ScrollDiag").info("[ScrollDiag][rebind] \(replaced ? "view model replaced" : "no view model before")")
        subscriptions.removeAll()
        lastMessageSub?.cancel()
        lastMessageSub = nil
        lastMessageBlockCountSub?.cancel()
        lastMessageBlockCountSub = nil
        lastMessageId = nil
        // From here the order matters: the bindings read self.vm, the
        // snapshot needs the bindings, the flags need the new rows.
        vm = newVM
        sheetOverlayHost?.rootView = sheetOverlay(vm: newVM)
        bindViewModel(newVM)
        if !newVM.isLoadingSession {
            applySnapshot(messages: newVM.messages, caller: "rebind")
        }
        syncScrollFlags()
    }

    func bindViewModel(_ vm: AIChatViewModel) {
        bindMessages(vm)
        bindSuspendResume(vm)
        bindScrollSignals(vm)
        bindSessionLoad(vm)
        bindStreaming(vm)
        bindState(vm)
        bindNotifications()
        bindContentFilled(vm)
        bindResnapshotRequests()
    }

    private func sink<P: Publisher>(_ publisher: P,
                                    _ body: @escaping (CollectionViewMessageListV3.Coordinator, P.Output) -> Void)
        where P.Failure == Never {
        publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let self else { return }
                body(self, value)
            }
            .store(in: &subscriptions)
    }

    /// New / removed messages re-snapshot. During a load the change is
    /// recorded as pending instead (the load's completion applies it).
    private func bindMessages(_ vm: AIChatViewModel) {
        sink(vm.$messages) { me, messages in
            if me.vm?.isLoadingSession == true {
                me.hasPendingSnapshot = true
                return
            }
            me.flushPendingSnapshotIfNeeded(caller: "bind1-messages")
            me.applySnapshot(messages: messages, caller: "bind1-messages")
        }
    }

    /// A snapshot deferred while streaming UI updates were suspended is
    /// applied the moment the suspension lifts, from whichever path lifts it,
    /// including while the agent loop is still running (it would otherwise
    /// stay frozen on the last rendered tool). Two hooks: the view model's
    /// objectWillChange (edge-detected here) and its explicit resume callback.
    private func bindSuspendResume(_ vm: AIChatViewModel) {
        lastSuspendedValue = vm.streamingUIUpdatesSuspended
        // The suspension flag is not published, so its end is noticed at the
        // view model's next publish of anything.
        let edgeWatch = vm.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let current = self.vm else { return }
                let wasSuspended = self.lastSuspendedValue
                let isSuspended = current.streamingUIUpdatesSuspended
                self.lastSuspendedValue = isSuspended
                guard wasSuspended, !isSuspended, self.hasPendingSnapshot else { return }
                AppLogger(category: "PendingSnap").info("[PendingSnap] suspension lifted (publish) isProcessing=\(current.isProcessing)")
                self.flushPendingSnapshotIfNeeded(caller: "suspend-resume")
            }
        suspendResumeSub = edgeWatch
        edgeWatch.store(in: &subscriptions)
        // The direct path: the view model calls this when it lifts the suspension.
        vm.onStreamingUIUpdatesResumed = { [weak self] in
            guard let self else { return }
            let flush = { [weak self] in
                guard let self, self.hasPendingSnapshot else { return }
                AppLogger(category: "PendingSnap").info("[PendingSnap] suspension lifted (hook) isProcessing=\(self.vm?.isProcessing == true)")
                self.flushPendingSnapshotIfNeeded(caller: "suspend-resume")
            }
            if Thread.isMainThread {
                flush()
            } else {
                DispatchQueue.main.async { flush() }
            }
        }

        // Retry from a tool block cuts blocks in place (the array does not
        // change), so the view model asks for a re-apply explicitly.
        sink(vm.retrySnapshotReloadSignal) { me, _ in
            guard let messages = me.vm?.messages else { return }
            let before = me.dataSource?.snapshot().itemIdentifiers.count ?? 0
            me.applySnapshot(messages: messages, caller: "retrySnapshotReload")
            let after = me.dataSource?.snapshot().itemIdentifiers.count ?? 0
            if after != before {
                let blocks = messages.reduce(0) { $0 + $1.blocks.count }
                AppLogger(category: "BlocksLost").info("[BlocksLost] SNAPSHOT REBUILT snapshotItems \(before)→\(after) memoryBlocks=\(blocks)")
            }
        }
    }

    private func bindScrollSignals(_ vm: AIChatViewModel) {
        // Content arrived: follow it if following.
        sink(vm.scrollToBottomSignal) { me, _ in
            guard me.scrollMode == .autoScrolling else { return }
            me.scrollToBottomNow()
        }
        // Chat screen scrolled away but this embedded list is following: follow too (the chat screen's list ignores it).
        sink(vm.embeddedFollowBottomSignal) { me, _ in
            guard !me.writesScrollFlagsToViewModel, me.scrollMode == .autoScrolling else { return }
            me.scrollToBottomNow()
        }
        // The jump-to-bottom button (and retry / resume): resume following.
        sink(vm.forceScrollToBottom) { me, _ in
            let cv = me.collectionView
            AppLogger(category: "ScrollDiag").info("[ScrollDiag][forceScrollToBottom] window=\(cv?.window != nil) contentSize=\(String(format: "%.0f", cv?.contentSize.height ?? 0)) bounds=\(String(format: "%.0f", cv?.bounds.height ?? 0)) adjInsetBot=\(String(format: "%.0f", cv?.adjustedContentInset.bottom ?? 0)) heightCache=\(me.layout?.debugCachedHeightCount ?? 0) precalc=\(me.layout?.debugPrecalcHeightCount ?? 0) visibleCells=\(cv?.visibleCells.count ?? 0)")
            me.vm?.setStreamingUIUpdatesSuspended(false)
            me.scrollMode = .autoScrolling
            me.lastJumpedUserId = nil
            me.scrollToBottomNow(animated: true)
        }
        // The up button walks back one user turn per tap; a browse action, so
        // the scroll mode is left alone.
        sink(vm.forceScrollToTop) { me, _ in me.scrollToPreviousUserTurn(animated: true) }
    }

    /// Session load finished (true → false only): reset heights and apply.
    /// The first load also pins to the bottom and clamps it there for 8s
    /// while thumbnails and images correct heights; a reload keeps position.
    private func bindSessionLoad(_ vm: AIChatViewModel) {
        sink(vm.$isLoadingSession.removeDuplicates().dropFirst()) { me, loading in
            guard !loading else { return }
            me.lastJumpedUserId = nil
            let firstLoad = me.previousSnapshotIds.isEmpty
            if let messages = me.vm?.messages {
                me.layout?.clearHeightCache()
                me.seeder.reset()
                // This apply carries the latest messages, satisfying any
                // snapshot deferred during the load.
                me.hasPendingSnapshot = false
                me.applySnapshot(messages: messages, caller: "bind3-sessionLoad")
            }
            if firstLoad {
                me.scrollMode = .autoScrolling
                me.clampAfterSessionLoad = true
                me.clampDeadline = Date().addingTimeInterval(MessageListScrollPolicy.sessionLoadClampWindow)
                me.scrollToLastItem()
            }
        }
    }

    /// Follow the latest assistant message (not simply the last message: a
    /// queued user message can follow a reply that is still streaming), and
    /// re-follow when processing restarts on the same message (retry/resume).
    private func bindStreaming(_ vm: AIChatViewModel) {
        sink(vm.$messages) { me, messages in
            me.followLatestReply(messages.last { $0.role == .assistant })
        }
        sink(vm.$isProcessing.removeDuplicates().filter { $0 }) { me, _ in
            me.lastMessageId = nil
            me.followLatestReply(me.vm?.messages.last { $0.role == .assistant })
        }
    }

    private func bindState(_ vm: AIChatViewModel) {
        Publishers.CombineLatest4(vm.$isProcessing, vm.$autoRetryAttempt, vm.$autoRetryCountdown, vm.$canResume)
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateLastCellBridge() }
            .store(in: &subscriptions)

        // Compaction finished: apply the divider / removed messages and
        // reconfigure for the dimmed history. Heights are kept so scrolling
        // back into the compacted zone does not jitter.
        sink(vm.$isCompacting.removeDuplicates().dropFirst()) { me, compacting in
            guard !compacting else { return }
            if let messages = me.vm?.messages { me.applySnapshot(messages: messages, caller: "bind6-compact") }
            me.reconfigureVisibleCells()
        }
    }

    private func bindNotifications() {
        let center = NotificationCenter.default
        // Message font size / Dynamic Type.
        sink(center.publisher(for: .fontSettingsMessageBaseChanged)) { me, _ in
            me.vm?.invalidateAttributedStringCaches()
            me.reconfigureAllCells()
        }
        // Background: note how much live content there is …
        sink(center.publisher(for: UIApplication.didEnterBackgroundNotification)) { me, _ in
            let length = me.liveContentLength()
            me.contentLengthAtBackground = length
            AppLogger(category: "FGLayout").info("[FGLayout] → background, snapshotLen=\(length)")
        }
        // … and on return (before the first layout pass), re-measure the
        // visible rows if any of it changed, shrinks included.
        sink(center.publisher(for: UIApplication.willEnterForegroundNotification)) { me, _ in
            let current = me.liveContentLength()
            let atBackground = me.contentLengthAtBackground ?? current
            me.contentLengthAtBackground = nil
            let delta = current - atBackground
            AppLogger(category: "FGLayout").info("[FGLayout] → foreground, bgLen=\(atBackground) currentLen=\(current) accumulated=\(delta)")
            guard delta != 0 else {
                AppLogger(category: "FGLayout").info("[FGLayout] skip layout (content unchanged)")
                return
            }
            me.remeasureVisibleCells(reason: "foreground(delta=\(delta))")
        }
    }

    /// The usage row toggled. The footer usually exists already, so the diff
    /// is empty and only an explicit drop re-measures it.
    private func bindResnapshotRequests() {
        sink(NotificationCenter.default.publisher(for: .messageListNeedsResnapshot)) { me, _ in
            guard let vm = me.vm else { return }
            me.invalidateFooterHeightCaches()
            me.applySnapshot(messages: vm.messages)
        }
    }

    /// A text block went from empty to non-empty: drop its heights (layout
    /// and cell, on both sides of the reconfigure — the provider may not run
    /// when the row cannot be resolved) so it does not stay at ~0pt.
    private func bindContentFilled(_ vm: AIChatViewModel) {
        sink(vm.blockContentFilledSignal) { me, filled in
            guard let ds = me.dataSource else { return }
            let item = MessageListItem.assistantBlock(filled.messageId, filled.blockId)
            var snapshot = ds.snapshot()
            guard let index = snapshot.itemIdentifiers.firstIndex(of: item) else { return }
            me.layout?.invalidateHeight(at: index)
            me.cell(at: index)?.clearCachedHeight()
            snapshot.reconfigureItems([item])
            ds.apply(snapshot, animatingDifferences: false)
            me.cell(at: index)?.clearCachedHeight()
        }
    }

    func cell(at index: Int) -> SelfSizingCell? {
        collectionView?.cellForItem(at: IndexPath(item: index, section: 0)) as? SelfSizingCell
    }

    // MARK: Lazily installed observers

    /// Installed by the first snapshot apply (nothing to adjust before it).
    func installRowObserversIfNeeded() {
        let center = NotificationCenter.default
        if attachmentSizeChangedSub == nil {
            // Media reports sizes in bursts; collect them and refresh once.
            attachmentSizeChangedSub = center.publisher(for: .senkoAttachmentSizeChanged)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] note in
                    guard let self else { return }
                    self.pendingAttachmentSizeUrls.append(note.object as? String ?? "(no source)")
                    guard !self.attachmentSizeRefreshScheduled else { return }
                    self.attachmentSizeRefreshScheduled = true
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.attachmentSizeRefreshScheduled = false
                        let collected = self.pendingAttachmentSizeUrls
                        self.pendingAttachmentSizeUrls.removeAll()
                        self.attachmentSizesChanged(collected)
                    }
                }
        }
        if attachMountSub == nil {
            attachMountSub = center.publisher(for: .senkoUserAttachmentsMounted)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] note in
                    guard let id = note.object as? UUID else { return }
                    self?.userAttachmentsMounted(id)
                }
        }
        if blockResizedSub == nil {
            // A host's tool card changed in place: the same re-measure as a thinking block's toggle.
            blockResizedSub = NotificationCenter.default.publisher(for: .messageListBlockResized)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] note in
                    guard let self, let id = note.object as? UUID else { return }
                    // A list following the bottom keeps following once the row grew (a card in place of the capsule:
                    // its buttons come into view, never under the composer). A row that brings itself into view
                    // (Code's approval card, its top first: `MessageListViewport`) is only measured again.
                    let following = self.scrollMode == .autoScrolling || self.isNearBottom()
                    let keepsPosition = note.userInfo?[MessageListBlockResize.keepsPosition] as? Bool == true
                    guard self.thinkingBlockToggled(id, log: AppLogger(category: "ToolCard"), tag: "ToolCard"),
                          following, !keepsPosition else { return }
                    self.collectionView?.layoutIfNeeded()
                    self.scrollToBottomNow()
                    DispatchQueue.main.async { [weak self] in self?.scrollToBottomNow() }
                }
        }
        if thinkingToggleSub == nil {
            thinkingToggleSub = center.publisher(for: .thinkingBlockToggled)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] note in
                    let log = AppLogger(category: "ThinkingCollapse")
                    guard let self else {
                        log.warning("[ThinkingCollapse] toggle ignored: the list is gone")
                        return
                    }
                    guard let blockId = note.object as? UUID else {
                        log.warning("[ThinkingCollapse] toggle ignored: the notification's object is not a block id")
                        return
                    }
                    self.thinkingBlockToggled(blockId, log: log)
                }
        }
    }

    /// Every visible row drops both height layers, every row's layout height
    /// is forgotten (an under-estimated media row may be offscreen after the
    /// cold scroll to the bottom), and everything is reconfigured. The layout
    /// invalidation waits a turn so the hosting views hold the new content
    /// when they re-measure; inside the load clamp the bottom is re-pinned.
    private func attachmentSizesChanged(_ urls: [String]) {
        let log = AppLogger(category: "AttachmentSize")
        guard let cv = collectionView, let layout = cv.collectionViewLayout as? MessageListLayout else {
            log.warning("[AttachmentSize] infra missing")
            return
        }
        let visible = cv.indexPathsForVisibleItems.sorted()
        var cleared = 0
        for ip in visible {
            guard let cell = cv.cellForItem(at: ip) as? SelfSizingCell else { continue }
            let height = cell.frame.size.height
            cell.clearCachedHeight()
            layout.invalidateHeight(at: ip.item)
            cleared += 1
            log.info("[AttachmentSize] clear idx=\(ip.item) frameH=\(String(format: "%.1f", height))")
        }
        let total = dataSource?.snapshot().itemIdentifiers.count ?? 0
        for i in 0..<total { layout.invalidateHeight(at: i) }
        if var snapshot = dataSource?.snapshot() {
            snapshot.reconfigureItems(snapshot.itemIdentifiers)
            dataSource?.apply(snapshot, animatingDifferences: false)
        }
        DispatchQueue.main.async {
            for ip in cv.indexPathsForVisibleItems { (cv.cellForItem(at: ip) as? SelfSizingCell)?.clearCachedHeight() }
            layout.invalidateLayout()
            if self.clampAfterSessionLoad { self.scrollToLastItem() }
        }
        log.info("[AttachmentSize] coalesced=\(urls.count) cleared=\(cleared)/\(visible.count) totalInvalidated=\(total) clamp=\(self.clampAfterSessionLoad)")
    }

    /// One user message's attachment tiles mounted: invalidate just that row
    /// (both layers) and reconfigure it.
    private func userAttachmentsMounted(_ id: UUID) {
        let log = AppLogger(category: "AttachMount")
        guard let layout, let ds = dataSource, collectionView != nil else { return }
        var snapshot = ds.snapshot()
        let item = MessageListItem.wholeMessage(id)
        guard let index = snapshot.itemIdentifiers.firstIndex(of: item) else {
            log.info("[AttachMount] msg=\(id.uuidString.prefix(8)) not in snapshot — nothing to invalidate")
            return
        }
        cell(at: index)?.clearCachedHeight()
        layout.invalidateHeight(at: index)
        snapshot.reconfigureItems([item])
        ds.apply(snapshot, animatingDifferences: false)
        layout.invalidateLayout()
        log.info("[AttachMount] msg=\(id.uuidString.prefix(8)) idx=\(index) invalidated + reconfigured")
    }

    /// A thinking block expanded or collapsed: drop both height layers for
    /// its row and reconfigure, then log the height a turn later.
    @discardableResult
    private func thinkingBlockToggled(_ blockId: UUID, log: AppLogger, tag: String = "ThinkingCollapse") -> Bool {
        guard let cv = collectionView, let layout = cv.collectionViewLayout as? MessageListLayout,
              let snapshot = dataSource?.snapshot() else {
            log.warning("[\(tag)] block=\(blockId.uuidString.prefix(8)) infra missing: cv=\(self.collectionView != nil) ds=\(self.dataSource != nil)")
            return false
        }
        let row = snapshot.itemIdentifiers.enumerated().first { _, item in
            if case .assistantBlock(_, let id) = item { return id == blockId }
            return false
        }
        guard let row else {
            log.warning("[\(tag)] MISS block=\(blockId.uuidString.prefix(8)) not in snapshot (items=\(snapshot.itemIdentifiers.count))")
            return false
        }
        let (index, item) = row
        let measuredBefore = layout.cachedHeight(at: index)
        let precalcBefore = layout.precalcHeight(at: index)
        let ip = IndexPath(item: index, section: 0)
        let found = cv.cellForItem(at: ip) as? SelfSizingCell
        let frameBefore = found?.frame.size.height ?? -1
        found?.clearCachedHeight()
        layout.invalidateHeight(at: index)
        var updated = snapshot
        updated.reconfigureItems([item])
        dataSource?.apply(updated, animatingDifferences: false)
        layout.invalidateLayout()
        func f(_ v: CGFloat?) -> String { v.map { String(format: "%.1f", $0) } ?? "nil" }
        log.info("[\(tag)] HIT block=\(blockId.uuidString.prefix(8)) idx=\(index) cellFound=\(found != nil) frameH=\(String(format: "%.1f", frameBefore)) beforeLayout=\(f(measuredBefore)) beforePrecalc=\(f(precalcBefore))")
        DispatchQueue.main.async { [weak cv, weak layout] in
            let after = cv?.cellForItem(at: ip)?.frame.size.height ?? -1
            log.info("[\(tag)] POST block=\(blockId.uuidString.prefix(8)) idx=\(index) frameH=\(String(format: "%.1f", after)) layoutCache=\(f(layout?.cachedHeight(at: index))) delta=\(String(format: "%.1f", after - frameBefore))")
        }
        return true
    }

    // MARK: Footers and re-measuring

    /// Drop the cached heights (layout side always, cell side when realised)
    /// of every footer row, or only `messageId`'s. Footer height follows
    /// bridge state that re-renders in place, so nothing else would. The gap
    /// above the footer follows the same state (a typing indicator that
    /// appears between tool rounds must not hug the pill above it), and is
    /// otherwise only decided when a snapshot is applied.
    func invalidateFooterHeightCaches(messageId: UUID? = nil) {
        guard collectionView != nil, let layout, let ds = dataSource else { return }
        let lastMessage = transcript.messages.last?.id
        for (i, item) in ds.snapshot().itemIdentifiers.enumerated() {
            guard case .assistantFooter(let id) = item, messageId == nil || id == messageId else { continue }
            if let vm {
                let prominent = MessageListPlan.footerIsProminent(
                    transcript.message(id), isLastMessage: lastMessage == id,
                    canResume: vm.canResume, isProcessing: vm.isProcessing)
                layout.setFooterHug(!prominent, at: i)
            }
            cell(at: i)?.clearCachedHeight()
            layout.invalidateHeight(at: i)
        }
    }

    /// Characters across every message that can still grow (or the last
    /// assistant reply when nothing runs: a turn may have ended while away).
    func liveContentLength() -> Int {
        guard let vm else { return 0 }
        let messages = vm.messages
        let growing = MessageListPlan.growingMessages(in: messages, isProcessing: vm.isProcessing)
        let considered = growing.isEmpty
            ? messages.last { $0.role == .assistant }.map { [$0] } ?? []
            : messages.filter { growing.contains($0.id) }
        return considered.reduce(0) { total, m in total + m.blocks.reduce(0) { $0 + $1.content.count } }
    }

    /// Re-measure the visible rows from scratch: both height layers dropped
    /// before and after a reconfigure. Visible rows only — every measure is a
    /// hosting-graph re-entry.
    func remeasureVisibleCells(reason: String) {
        guard let cv = collectionView, let layout else { return }
        let visible = cv.indexPathsForVisibleItems
        for ip in visible {
            layout.invalidateHeight(at: ip.item)
            (cv.cellForItem(at: ip) as? SelfSizingCell)?.clearCachedHeight()
        }
        layout.invalidateLayout()
        reconfigureVisibleCells()
        // The reconfigure can let a cell answer with its old height again.
        for ip in cv.indexPathsForVisibleItems {
            (cv.cellForItem(at: ip) as? SelfSizingCell)?.clearCachedHeight()
        }
        AppLogger(category: "FGLayout").info("[FGLayout] re-measured visible rows reason=\(reason) rows=\(visible.count)")
    }

    // MARK: Streaming

    /// Watch the reply that is streaming: its content changes re-flow the
    /// layout (throttled), and a change in its block count re-snapshots (or,
    /// while suspended, is recorded as pending). When processing has ended,
    /// the next change is the last: both subscriptions end with a final flush.
    func followLatestReply(_ message: ChatMessage?) {
        guard let message, message.id != lastMessageId else { return }
        lastMessageId = message.id
        lastMessageSub?.cancel()
        lastMessageBlockCountSub?.cancel()
        guard vm?.isProcessing == true else { return }
        // Content: re-flow while the turn runs; the first change after it
        // ended is the last one.
        lastMessageSub = message.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.vm?.isProcessing == true {
                    self.flushStreamingLayout()
                } else {
                    self.streamEnded()
                }
            }
        // Structure: a different number of blocks means different rows. The
        // count at subscription is the baseline (filtered, then dropped).
        lastMessageBlockCountSub = message.$blocks
            .map(\.count)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .dropFirst()
            .sink { [weak self] count in
                guard let self, let messages = self.vm?.messages else { return }
                if self.vm?.streamingUIUpdatesSuspended == true {
                    AppLogger(category: "PendingSnap").info("[PendingSnap] block count deferred (suspended) count=\(count) wasPending=\(self.hasPendingSnapshot)")
                    self.hasPendingSnapshot = true
                    return
                }
                self.applySnapshot(messages: messages, caller: "bind4b-blockCount")
            }
    }

    /// The stream is over: stop following, flush once, and rescue a snapshot
    /// deferred during a suspend — unless still suspended, in which case the
    /// resume path owns it.
    private func streamEnded() {
        let cv = collectionView
        AppLogger(category: "StreamDiag").info("[StreamSub] END — isProcessing=false, cancelling subs, final flush. pendingLayout=\(self.pendingStreamingLayout != nil) tracking=\(cv?.isTracking ?? false) decel=\(cv?.isDecelerating ?? false)")
        lastMessageSub?.cancel()
        lastMessageSub = nil
        lastMessageBlockCountSub?.cancel()
        lastMessageBlockCountSub = nil
        flushStreamingLayout()
        let suspended = vm?.streamingUIUpdatesSuspended == true
        AppLogger(category: "PendingSnap").info("[PendingSnap] STREAM-END terminal rescue check — hasPendingSnapshot=\(self.hasPendingSnapshot) suspended=\(suspended)")
        guard hasPendingSnapshot else { return }
        if !suspended {
            flushPendingSnapshotIfNeeded(caller: "stream-end")
        } else {
            AppLogger(category: "PendingSnap").warning("[PendingSnap] ⚠️ STREAM-END left pending (still suspended) — content in DB, UI frozen until suspend-resume (or next openSession clears it)")
        }
    }

    /// Apply a deferred snapshot, if one is pending.
    func flushPendingSnapshotIfNeeded(caller: String = "?") {
        guard hasPendingSnapshot else { return }
        hasPendingSnapshot = false
        let blocks = vm?.messages.last { $0.role == .assistant }?.blocks.count ?? -1
        AppLogger(category: "PendingSnap").info("[PendingSnap] FLUSH caller=\(caller) blockCount=\(blocks) isProcessing=\(vm?.isProcessing == true) — applying deferred snapshot")
        if let messages = vm?.messages { applySnapshot(messages: messages, caller: "flushPending(\(caller))") }
    }

    /// Re-flow for streamed content, at most every 100ms while following
    /// (3s while browsing), with a trailing pass so the last change lands.
    func flushStreamingLayout() {
        flushPendingSnapshotIfNeeded(caller: "flushStreamingLayout")
        guard collectionView != nil, layout != nil else { return }
        let interval = MessageListScrollPolicy.streamingFlushInterval(scrollMode)
        if Date().timeIntervalSince(lastStreamingLayoutTime) < interval {
            // Too soon: one trailing pass covers every change held back.
            guard pendingStreamingLayout == nil else { return }
            let trailing = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingStreamingLayout = nil
                self.performStreamingLayout()
            }
            pendingStreamingLayout = trailing
            DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: trailing)
            return
        }
        pendingStreamingLayout?.cancel()
        pendingStreamingLayout = nil
        performStreamingLayout()
    }

    /// Invalidate even mid-gesture (the layout withholds offset corrections
    /// then; skipping left freshly filled text blocks at ~0pt), then follow.
    private func performStreamingLayout() {
        lastStreamingLayoutTime = Date()
        guard let layout else { return }
        layout.invalidateLayout()
        if scrollMode == .autoScrolling { scheduleCoalescedScroll() }
    }

    /// Batch near-simultaneous scroll requests into one, 80ms later, unless
    /// the user has taken over by then.
    func scheduleCoalescedScroll() {
        pendingScrollWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.scrollMode != .autoScrolling || (self.collectionView?.isTracking ?? false) { return }
            self.scrollToBottomNow()
        }
        pendingScrollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + MessageListScrollPolicy.coalescedScrollDelay, execute: work)
    }
}
