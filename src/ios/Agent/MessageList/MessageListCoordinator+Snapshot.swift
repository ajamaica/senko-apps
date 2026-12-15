import UIKit

// Turning the messages into a diffable snapshot.
extension CollectionViewMessageListV3.Coordinator {

    /// Rebuild the rows from `rawMessages` and apply them. Every path that
    /// shows messages comes through here. Skipped while a session loads (the
    /// load's completion applies).
    func applySnapshot(messages rawMessages: [ChatMessage], caller: String = "?") {
        guard let vm, !vm.isLoadingSession else { return }
        let messages = MessageListPlan.visibleMessages(rawMessages)
        // New content: the up button's walk restarts.
        lastJumpedUserId = nil
        installRowObserversIfNeeded()

        let next = MessageListTranscript(messages)
        transcript = next
        pruneBridges(keeping: Set(messages.map(\.id)))

        let orphan = MessageListPlan.orphanedTailUser(in: messages, canResume: vm.canResume, isProcessing: vm.isProcessing)
        let rows = MessageListPlan.items(for: messages, orphanedTailUser: orphan) { [cellBridges] id in
            cellBridges[id]?.showUsage == true
        }

        if let layout {
            layout.updateCacheForSnapshot(oldIds: previousSnapshotIds, newIds: rows)
            collapseFootersOnFirstBlock(messages: messages, rows: rows, layout: layout)
            streamGeneration &+= 1
            seedHeights(rows: rows, transcript: next, layout: layout, vm: vm)
        }

        // Rows of messages still growing: no offset correction for them, no
        // memoized heights, and the open-ended tail.
        let growing = vm.isProcessing ? MessageListPlan.growingMessages(in: messages, isProcessing: true) : []
        layout?.streamingCellRanges = MessageListPlan.streamingSpans(in: rows, growing: growing)
        // The mode's didSet can run before the layout exists.
        layout?.isAutoScrollPinning = scrollMode == .autoScrolling

        let previousCount = previousSnapshotIds.count
        guard rows != previousSnapshotIds else {
            AppLogger(category: "SnapshotDiag").info("[SnapshotDiag] SKIP caller=\(caller) items unchanged (count=\(rows.count)) — no re-apply")
            // Unchanged rows, but content may have grown in place across a
            // deferred window, or a reload just wiped the heights: the cells
            // would keep answering with their old heights.
            if caller.hasPrefix("flushPending") || caller.hasPrefix("suspend-resume") || caller == "bind3-sessionLoad" {
                remeasureVisibleCells(reason: "skip-after-defer(\(caller))")
            }
            return
        }
        let inserted = MessageListPlan.inserted(from: previousSnapshotIds, to: rows)
        previousSnapshotIds = rows
        logSnapshot(rows: rows, messages: messages, caller: caller)
        apply(rows, caller: caller)
        logRenderedTools(inserted, vm: vm, caller: caller)
        // The apply's own layout pass was suppressed; mark layout dirty again.
        collectionView?.setNeedsLayout()

        guard let cv = collectionView else {
            layout?.suppressContentOffsetAdjustment = false
            isFlushing = false
            return
        }
        // During the apply UIKit can self-size an OLD cell still sitting at an
        // inserted row's index, writing its height there. Forget those.
        if let layout {
            for item in inserted { if let i = rows.firstIndex(of: item) { layout.invalidateHeight(at: i) } }
        }
        // A message that gained a block may have just lost its typing indicator.
        for id in MessageListPlan.messagesGainingBlocks(inserted) { invalidateFooterHeightCaches(messageId: id) }

        cv.layoutIfNeeded()
        layout?.suppressContentOffsetAdjustment = false
        isFlushing = false
        let metrics = MessageListScrollMetrics(cv)
        switch MessageListScrollPolicy.afterApply(metrics: metrics, rowsShrank: rows.count < previousCount, mode: scrollMode) {
        case .clampAfterShrink(let offset):
            cv.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            // Inflation from streaming growth is no longer needed.
            applySubViewportCompensation(caller: "snapshot-shrink", forceRelax: true)
        case .pin(let offset):
            cv.contentOffset.y = offset
            // Self-sizing may still land after this pass, while a following
            // apply suppresses the content-size observer; re-check shortly.
            scheduleCoalescedScroll()
        case .compensate:
            applySubViewportCompensation(caller: "snapshot-subVP")
        }
        // The observer is suppressed during applies, so sync here.
        let nearBottom = isNearBottom()
        publishNearBottom(nearBottom, to: vm)
        syncScrollFlags()
        if previousCount > 0, !caller.hasPrefix("bind3") { animateEntrance(inserted, after: previousCount, in: rows) }
    }

    /// New messages and blocks fade in and rise slightly. Visual only: it animates the cell's content
    /// view (alpha and transform), never its frame, so measured heights and scroll pinning are untouched.
    /// Only rows appended at the end animate; loading or paging history does not.
    private func animateEntrance(_ inserted: [MessageListItem], after previousCount: Int, in rows: [MessageListItem]) {
        guard !UIAccessibility.isReduceMotionEnabled, let cv = collectionView, !inserted.isEmpty else { return }
        let tailStart = max(previousCount - 2, 0)
        for item in inserted {
            switch item {
            case .wholeMessage, .assistantHeader, .assistantBlock: break
            default: continue
            }
            guard let index = rows.firstIndex(of: item), index >= tailStart,
                  let cell = cv.cellForItem(at: IndexPath(item: index, section: 0)) else { continue }
            let content = cell.contentView
            content.alpha = 0
            content.transform = CGAffineTransform(translationX: 0, y: 8)
            SenkoMotion.animate(.emphasized, options: [.allowUserInteraction, .beginFromCurrentState]) {
                content.alpha = 1
                content.transform = .identity
            }
        }
    }

    private func pruneBridges(keeping ids: Set<UUID>) {
        for id in Set(cellBridges.keys).subtracting(ids) { bridgeSheetSubs.removeValue(forKey: id) }
        for id in Set(cellBridges.keys).subtracting(ids) { footerShapeSubs.removeValue(forKey: id) }
        cellBridges = cellBridges.filter { ids.contains($0.key) }
        lastFooterShapeByMessage = lastFooterShapeByMessage.filter { ids.contains($0.key) }
    }

    /// When a turn's first block arrives its footer stops drawing the typing
    /// indicator, but the footer row's identity does not change, so nothing
    /// re-measures it: drop its heights now, refresh the bridge so the footer
    /// shape sees the transition, and next turn (not re-entrantly inside the
    /// apply, and once the cell is realised) clear and reconfigure it.
    private func collapseFootersOnFirstBlock(messages: [ChatMessage], rows: [MessageListItem], layout: MessageListLayout) {
        let arrivals = MessageListPlan.firstBlockArrivals(in: messages, counts: &lastBlockCountByMessage)
        for id in arrivals {
            guard let footer = rows.firstIndex(of: .assistantFooter(id)),
                  let message = transcript.message(id) else { continue }
            layout.invalidateHeight(at: footer)
            cell(at: footer)?.clearCachedHeight()
            AppLogger(category: "BottomGapDiag").info(
                "[BottomGapDiag][footer-collapse] msg=\(id.uuidString.prefix(8)) "
                + "blocks 0→\(message.blocks.count) footerIdx=\(footer) — invalidated (typing indicator just unmounted)")
            if let bridge = cellBridges[id] { updateBridge(bridge, message: message, in: messages) }
            DispatchQueue.main.async { [weak self] in
                guard let self, let ds = self.dataSource else { return }
                self.invalidateFooterHeightCaches(messageId: id)
                var snapshot = ds.snapshot()
                let item = MessageListItem.assistantFooter(id)
                guard snapshot.itemIdentifiers.contains(item) else { return }
                snapshot.reconfigureItems([item])
                ds.apply(snapshot, animatingDifferences: false)
                AppLogger(category: "BottomGapDiag").info(
                    "[BottomGapDiag][footer-reconfig] msg=\(id.uuidString.prefix(8)) "
                    + "— caches cleared + cell reconfigured, footer must re-measure now")
            }
        }
    }

    /// Register every row's height key and footer spacing, then give each
    /// unmeasured row a height: its memoized real height at this width when
    /// there is one, else the seeder's.
    private func seedHeights(rows: [MessageListItem], transcript: MessageListTranscript,
                             layout: MessageListLayout, vm: AIChatViewModel) {
        let width = collectionView?.bounds.width ?? 390
        let lastMessage = transcript.messages.last?.id
        for (i, item) in rows.enumerated() {
            let key = MessageListPlan.heightKey(for: item, in: transcript)
            layout.setContentKey(key, at: i)
            // Spacing is decided for measured footers too, or a banner would
            // fall back to hugging on the next pass.
            var prominent = false
            if case .assistantFooter(let id) = item {
                prominent = MessageListPlan.footerIsProminent(transcript.message(id), isLastMessage: lastMessage == id,
                                                              canResume: vm.canResume, isProcessing: vm.isProcessing)
                layout.setFooterHug(!prominent, at: i)
            }
            guard layout.cachedHeight(at: i) == nil else { continue }
            if let memo = layout.measuredHeight(forKey: key, width: width) {
                layout.setPrecalcHeight(memo, at: i)
                continue
            }
            switch seeder.seed(for: item, in: transcript, width: width, contentWidth: maxContentWidth,
                               footerIsProminent: prominent) {
            case .precalc(let h):
                layout.setPrecalcHeight(h, at: i)
                #if DEBUG
                recordSeed(item, index: i, height: h, key: key, transcript: transcript)
                #endif
            case .estimate(let h):
                layout.setEstimatedHeight(h, at: i)
                #if DEBUG
                if item.isFooter {
                    AppLogger(category: "BottomGapDiag").info(
                        "[BottomGapDiag][footer] idx=\(i) seeded=\(prominent ? 48 : 4) "
                        + "prominent=\(prominent) isProcessing=\(vm.isProcessing) "
                        + "cached=\(layout.cachedHeight(at: i).map { String(format: "%.1f", $0) } ?? "-") "
                        + "precalc=\(layout.precalcHeight(at: i).map { String(format: "%.1f", $0) } ?? "-")")
                }
                #endif
            case .none:
                break
            }
        }
    }

    #if DEBUG
    /// Content features at the seed site, so the metrics ring can attribute
    /// estimate misses to markdown constructs / bubble contents.
    private func recordSeed(_ item: MessageListItem, index: Int, height: CGFloat, key: String,
                            transcript: MessageListTranscript) {
        guard ScrollMetricsRecorder.shared.isEnabled else { return }
        let tag = Self.stableCellTag(for: item, in: transcript)
        func has(_ pattern: String, in text: String) -> Int {
            text.range(of: pattern, options: .regularExpression) != nil ? 1 : 0
        }
        switch item {
        case .assistantBlock(let mid, let bid):
            guard let c = transcript.block(bid, of: mid)?.content else { return }
            let features = "code=\(c.contains("```") ? 1 : 0)|tbl=\(c.contains("|") ? 1 : 0)|list=\(has(#"(?m)^\s*[-*+] "#, in: c))|head=\(has(#"(?m)^#{1,6} "#, in: c))|icode=\(c.contains("`") ? 1 : 0)|bold=\(c.contains("**") ? 1 : 0)|nl=\(c.filter { $0 == "\n" }.count)|n=\(c.count)"
            ScrollMetricsRecorder.shared.record(kind: "seed", idx: index, a: height, key: key, src: "tv",
                                                note: features, tag: tag)
        case .wholeMessage(let id):
            guard let m = transcript.message(id) else { return }
            let c = m.content
            let cjk = c.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
            let features = "cjk=\(cjk ? 1 : 0)|nl=\(c.filter { $0 == "\n" }.count)|n=\(c.count)|att=\(m.attachments.count)|inAtt=\(m.inputAttachments.count)|tag=\(c.contains("<user-attached-files>") ? 1 : 0)"
            ScrollMetricsRecorder.shared.record(kind: "seed", idx: index, a: height, key: key, src: "bubble",
                                                note: features, tag: tag)
        default:
            break
        }
    }
    #endif

    /// The structural apply. Editing ends first, outside the batch update
    /// (both TestFlight crash families need a live first responder in the list
    /// at apply time); layout passes are skipped during the apply and offset
    /// corrections suppressed until the follow-up layout below.
    private func apply(_ rows: [MessageListItem], caller: String) {
        var snapshot = NSDiffableDataSourceSnapshot<CollectionViewMessageListV3.Section, MessageListItem>()
        snapshot.appendSections([.main])
        snapshot.appendItems(rows, toSection: .main)
        layout?.suppressContentOffsetAdjustment = true
        isFlushing = true
        if let cv = listView, let responder = cv.trackedTextResponder, responder.isFirstResponder {
            AppLogger(category: "Responder").info("[Responder] pre-apply endEditing (caller=\(caller))")
            cv.endEditing(true)
        }
        listView?.isApplyingSnapshot = true
        dataSource.apply(snapshot, animatingDifferences: false)
        listView?.isApplyingSnapshot = false
    }

    /// Debug-only dump of the latest reply's blocks: kinds and lengths, never their content.
    private func logSnapshot(rows: [MessageListItem], messages: [ChatMessage], caller: String) {
        let log = AppLogger(category: "SnapshotDiag")
        guard let reply = messages.last(where: { $0.role == .assistant }) else { return }
        let blockRows = rows.filter { if case .assistantBlock = $0 { return true }; return false }.count
        log.debug("[SnapshotDiag] caller=\(caller) totalItems=\(rows.count) blockItems=\(blockRows) lastAssistantBlocks=\(reply.blocks.count) msgCount=\(messages.count)")
        for (i, block) in reply.blocks.enumerated() {
            log.debug("[SnapshotDiag]   block[\(i)] kind=\(ToolStatusLine.name(block.kind)) id=\(block.id.uuidString.prefix(8)) contentLen=\(block.content.count)")
        }
    }

    /// [ToolLifecycle] stage 5: newly inserted tool rows are now in the list.
    private func logRenderedTools(_ inserted: [MessageListItem], vm: AIChatViewModel, caller: String) {
        guard !inserted.isEmpty else { return }
        let session = vm.sessionId?.prefix(8) ?? "nil"
        let appState = UIApplication.shared.applicationState == .active ? "fg" : "bg"
        let suspended = vm.streamingUIUpdatesSuspended
        let processing = vm.isProcessing
        for case .assistantBlock(let mid, let bid) in inserted {
            guard let block = transcript.block(bid, of: mid), block.toolUseId != nil else { continue }
            AppLogger(category: "ToolLC").info("[ToolLifecycle] RENDERED_CHATUI toolId=\(block.toolUseId?.prefix(20) ?? "nil") tool=\(MessageListPlan.toolLogName(block.kind)) sid=\(session) appState=\(appState) suspended=\(suspended) isProcessing=\(processing) caller=\(caller)")
        }
    }

    /// Font change: every height is stale.
    func reconfigureAllCells() {
        layout?.clearHeightCache()
        seeder.reset()
        reconfigureVisibleCells()
    }

    /// Reconfigure every row in place, keeping measured heights (after a
    /// compaction only opacity changes).
    func reconfigureVisibleCells() {
        var snapshot = dataSource.snapshot()
        guard !snapshot.itemIdentifiers.isEmpty else { return }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        listView?.isApplyingSnapshot = true
        dataSource.apply(snapshot, animatingDifferences: false)
        listView?.isApplyingSnapshot = false
    }
}
