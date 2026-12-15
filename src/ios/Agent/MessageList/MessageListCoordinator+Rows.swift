import Combine
import SwiftUI
import UIKit

// Row configuration and the per-message state bridges.
extension CollectionViewMessageListV3.Coordinator {

    // MARK: Cell configuration

    /// The messages rows resolve against: the snapshot's, or the view
    /// model's before any snapshot exists.
    var rowMessages: [ChatMessage] {
        transcript.messages.isEmpty ? (vm?.messages ?? []) : transcript.messages
    }

    func configureCell(_ cell: SelfSizingCell, item: MessageListItem, indexPath: IndexPath) {
        guard let vm else { return }
        cell.accessibilityIdentifier = "messageCell.\(item)"
        let messages = rowMessages
        let width = maxContentWidth
        // Rows that cannot be resolved keep their old configuration and get no seed.
        guard let content = rowContent(for: item, vm: vm, width: width) else { return }
        cell.backgroundColor = .clear
        // Through applyContentConfiguration, so the cell's caches reset with it.
        cell.applyContentConfiguration(content)
        if case .assistantFooter(let id) = item {
            cell.heightFloor = { [weak self] in self?.footerHeightFloor(for: id) ?? 0 }
        } else {
            cell.heightFloor = nil
        }
        seedCell(cell, item: item, at: indexPath.item, messages: messages, vm: vm)
    }

    private func rowContent(for item: MessageListItem, vm: AIChatViewModel, width: CGFloat) -> (any UIContentConfiguration)? {
        switch item {
        case .wholeMessage(let id):
            guard let message = transcript.message(id) else { return nil }
            let bridge = bridge(for: message)
            return hostedRow(BridgedWholeMessageV3(message: message, bridge: bridge, maxWidth: width), vm: vm)
        case .assistantHeader(let id):
            guard let message = transcript.message(id) else { return nil }
            return hostedRow(BridgedAssistantHeaderV3(message: message, maxWidth: width,
                                                      onOpenSoulSettings: actions?.openSoulSettings == nil ? nil : { [weak self] in self?.actions?.openSoulSettings?() }), vm: vm)
        case .assistantBlock(let mid, let bid):
            guard let message = transcript.message(mid) else {
                AppLogger(category: "SnapshotDiag").warning("[SnapshotDiag] configureCell MISS msgId=\(mid.uuidString.prefix(8)) — messageIndex miss or OOB")
                return nil
            }
            guard let block = message.blocks.first(where: { $0.id == bid }) else {
                AppLogger(category: "SnapshotDiag").warning("[SnapshotDiag] configureCell MISS blockId=\(bid.uuidString.prefix(8)) in msg blocks=\(message.blocks.count) — block ID mismatch (vm.messages mutated since snapshot?)")
                return nil
            }
            let bridge = bridge(for: message)
            return hostedRow(BridgedAssistantBlockV3(block: block, message: message, bridge: bridge, maxWidth: width), vm: vm)
        case .assistantFooter(let id):
            guard let message = transcript.message(id) else { return nil }
            let bridge = bridge(for: message)
            return hostedRow(BridgedAssistantFooterV3(message: message, bridge: bridge, maxWidth: width), vm: vm)
        }
    }

    /// Each row is its own SwiftUI hierarchy: animations off (async geometry
    /// observation during reuse is the FB13213926 crash), the view model
    /// re-injected (tool capsules read it as an environment object, which a
    /// hosting configuration does not inherit), the owning chat's session id
    /// re-injected (media and cards read `\.chatSessionId`, which a hosting
    /// configuration does not inherit either), the chat's link gate, and the
    /// app font scale.
    private func hostedRow<Content: View>(_ content: Content, vm: AIChatViewModel) -> some UIContentConfiguration {
        UIHostingConfiguration {
            content
                .transaction { $0.disablesAnimations = true }
                .environmentObject(vm)
                .environment(\.chatSessionId, vm.sessionId)
                // Links in the row (and the tool sheets it presents): the chat's link gate (ChatLinkEntry).
                .environment(\.openSenkoURL, ChatLinkEntry.rowAction(vm))
                // A Code conversation's text views (and one whose kind isn't known yet) act only on http(s) links;
                // other chats keep the system's handling. Read when a link is used.
                .environment(\.chatLinksGated, ChatLinksGate { [weak vm] in vm?.linksGated ?? true })
                // Tool rows an attached editor host draws as its own cards (Code); none for any other chat.
                .environment(\.editorToolCards, EditorToolCardLookup.of(vm))
                .appFontScale()
        }
        .minSize(width: 0, height: 0)
        .margins(.all, 0)
    }

    /// Register the row's height key, then offer the cell a height this
    /// content measured before (never for a message that is still growing,
    /// whose memo is evicted instead), and give unmeasured rows an estimate.
    private func seedCell(_ cell: SelfSizingCell, item: MessageListItem, at index: Int,
                          messages: [ChatMessage], vm: AIChatViewModel) {
        guard let layout else { return }
        let boundsWidth = collectionView?.bounds.width ?? 390
        let key = MessageListPlan.heightKey(for: item, in: transcript)
        // Set here as well as at apply time: plain scrolling configures cells
        // without a snapshot change, and the memo write needs the key.
        layout.setContentKey(key, at: index)
        #if DEBUG
        if ScrollMetricsRecorder.shared.isEnabled {
            let tag = Self.stableCellTag(for: item, in: transcript)
            cell.metricsTag = tag
            layout.setMetricsTag(tag, at: index)
        }
        #endif
        let growing = growingMessages(in: messages, isProcessing: vm.isProcessing).contains(item.messageId)
        if growing {
            cell.contentKey = nil
            layout.invalidateMemo(forKey: key)
        } else {
            // Looked up under the same render-qualified key the measure writes.
            let memoKey = SelfSizingCell.renderQualifiedKey(key, for: cell)
            cell.contentKey = key
            if let memo = layout.measuredHeight(forKey: memoKey, width: boundsWidth) {
                cell.seedMeasuredHeight(memo, width: boundsWidth)
            }
        }
        // Precalculated heights are estimates; they position the row but are
        // never seeded into the cell (a short seed would truncate the text).
        if layout.cachedHeight(at: index) == nil, !layout.hasPrecalcHeight(at: index) {
            layout.setEstimatedHeight(MessageListHeightEstimator.estimate(item, in: messages, width: boundsWidth), at: index)
        }
    }

    /// `MessageListPlan.growingMessages`, memoized per (last message, count,
    /// snapshot generation) because cell configuration asks once per row.
    func growingMessages(in messages: [ChatMessage], isProcessing: Bool) -> Set<UUID> {
        guard isProcessing else { return [] }
        let key = "\(messages.last?.id.uuidString ?? "-")|\(messages.count)|\(streamGeneration)"
        if let memo = growingMemo, memo.key == key { return memo.ids }
        let ids = MessageListPlan.growingMessages(in: messages, isProcessing: isProcessing)
        growingMemo = (key, ids)
        return ids
    }

    #if DEBUG
    /// A content-hash identity that survives message objects being rebuilt
    /// (history reloads), for following one row through the metrics ring.
    static func stableCellTag(for item: MessageListItem, in transcript: MessageListTranscript) -> String {
        func digest(_ s: String) -> String {
            var h: UInt32 = 5381
            for byte in s.prefix(96).utf8 { h = (h &* 33) &+ UInt32(byte) }
            return String(h, radix: 36)
        }
        switch item {
        case .wholeMessage(let id):
            let text = transcript.message(id)?.content ?? ""
            return "w#\(digest(text))#\(text.count)"
        case .assistantHeader(let id):
            return "h#\(digest(transcript.message(id)?.blocks.first?.content ?? ""))"
        case .assistantFooter(let id):
            return "f#\(digest(transcript.message(id)?.blocks.first?.content ?? ""))"
        case .assistantBlock(let mid, let bid):
            guard let block = transcript.block(bid, of: mid) else { return "b#?" }
            return "b#\(digest(block.content))#\(block.content.count)#\(block.kind)"
        }
    }
    #endif

    // MARK: Bridges

    /// The message's bridge, created (and wired to the tool sheet) on first use.
    func bridge(for message: ChatMessage) -> CellStateBridgeV2 {
        if let existing = cellBridges[message.id] { return existing }
        let bridge = CellStateBridgeV2()
        cellBridges[message.id] = bridge
        updateBridge(bridge, message: message, in: rowMessages, initialSetup: true)
        // A tapped tool block lands in the bridge; route it a main turn later
        // (never inside the assignment) to the computer view or the sheet.
        bridgeSheetSubs[message.id] = bridge.$detailBlock
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tapped in
                guard let self, let tapped else { return }
                if let openComputer = self.openComputer {
                    openComputer(tapped.id)
                    bridge.detailBlock = nil
                    return
                }
                self.sheetPresenter.sheetData = ToolSheetPresenter.SheetData(
                    id: tapped.id,
                    block: tapped,
                    toolBlocks: message.blocks.filter { $0.toolStatus != nil },
                    toolSnapshots: bridge.toolSnapshots,
                    browserPool: bridge.browserPool)
            }
        if message.role == .assistant { observeFooterShape(of: message, bridge: bridge) }
        // The footer view reports what it drew, after drawing it. This is the
        // one signal that cannot be missed or arrive before the content.
        let id = message.id
        bridge.onFooterDrawnShapeChange = { [weak self] in
            DispatchQueue.main.async { self?.remeasureFooter(of: id) }
        }
        return bridge
    }

    /// The typing indicator, interrupt badge and error banner change on the
    /// message itself (between tool rounds, after a mid-stream retry), which
    /// neither changes the snapshot nor goes through `updateBridge`. Without a
    /// re-measure the footer keeps its old height and the taller content is
    /// centred over the row above it.
    private func observeFooterShape(of message: ChatMessage, bridge: CellStateBridgeV2) {
        let changes: [AnyPublisher<Void, Never>] = [
            message.$isAwaitingModelResponse.map { _ in () }.eraseToAnyPublisher(),
            message.$blocks.map { _ in () }.eraseToAnyPublisher(),
            message.$streamInterruptCount.map { _ in () }.eraseToAnyPublisher(),
            message.$error.map { _ in () }.eraseToAnyPublisher(),
        ]
        // @Published fires before the value is stored; hopping to the next
        // main-queue turn reads the new values.
        footerShapeSubs[message.id] = Publishers.MergeMany(changes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak message, weak bridge] in
                guard let self, let message, let bridge else { return }
                self.footerShapeMayHaveChanged(message, bridge: bridge)
            }
    }

    /// Re-measure the footer when what it draws changed shape.
    func footerShapeMayHaveChanged(_ message: ChatMessage, bridge: CellStateBridgeV2) {
        let shape = FooterShape(bridge: bridge, message: message)
        guard let previous = lastFooterShapeByMessage[message.id], previous != shape else {
            if lastFooterShapeByMessage[message.id] == nil { lastFooterShapeByMessage[message.id] = shape }
            return
        }
        lastFooterShapeByMessage[message.id] = shape
        remeasureFooter(of: message.id)
        AppLogger(category: "BottomGapDiag").info(
            "[BottomGapDiag][footer-shape-live] msg=\(message.id.uuidString.prefix(8)) "
            + "typing=\(previous.showsTypingIndicator)→\(shape.showsTypingIndicator) "
            + "interrupt=\(previous.hasInterruptBadge)→\(shape.hasInterruptBadge) "
            + "error=\(previous.hasError)→\(shape.hasError) — footer re-measured")
    }

    /// Drop the footer row's heights and the gap above it, and have the list
    /// measure it again.
    func remeasureFooter(of messageId: UUID) {
        invalidateFooterHeightCaches(messageId: messageId)
        guard let ds = dataSource else { return }
        var snapshot = ds.snapshot()
        let item = MessageListItem.assistantFooter(messageId)
        guard snapshot.itemIdentifiers.contains(item) else { return }
        snapshot.reconfigureItems([item])
        ds.apply(snapshot, animatingDifferences: false)
    }

    /// The least height a footer needs for what it draws now: one line of the
    /// working indicator plus the row's padding. 0 when it draws nothing.
    func footerHeightFloor(for messageId: UUID) -> CGFloat {
        guard let message = transcript.message(messageId), let bridge = cellBridges[messageId],
              FooterShape(bridge: bridge, message: message).showsTypingIndicator else { return 0 }
        return Self.typingFooterFloor
    }

    /// 15pt medium text is about 20pt tall, plus 2pt padding above and below.
    static var typingFooterFloor: CGFloat { UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 20) + 4 }

    /// The footer state that decides whether a footer draws anything (and so
    /// its height). A change drops the footer's cached heights, since the row
    /// re-renders in place without a snapshot change. The retry countdown only
    /// counts as zero / non-zero, so its ticks do not re-measure.
    struct FooterShape: Equatable {
        let isActiveMessage: Bool
        let canResume: Bool
        let showUsage: Bool
        let hasRetryRow: Bool
        let showsTypingIndicator: Bool
        /// The interrupt badge and the error banner are footer rows too.
        let hasInterruptBadge: Bool
        let hasError: Bool

        init(bridge: CellStateBridgeV2, message: ChatMessage) {
            isActiveMessage = bridge.isActiveMessage
            canResume = bridge.canResume
            showUsage = bridge.showUsage
            hasRetryRow = bridge.autoRetryAttempt != 0
            showsTypingIndicator = bridge.isActiveMessage && message.shouldShowTypingIndicator
            hasInterruptBadge = message.streamInterruptCount > 0
            hasError = message.error != nil
        }
    }

    func updateBridge(_ bridge: CellStateBridgeV2, message: ChatMessage, in messages: [ChatMessage],
                      initialSetup: Bool = false) {
        guard let vm else { return }
        let isLast = message.id == messages.last?.id
        let isActive = isLast && vm.isProcessing
        // The baseline is the shape at the previous update: the typing
        // indicator's other input lives on the message, which this method
        // does not change.
        let before = lastFooterShapeByMessage[message.id] ?? FooterShape(bridge: bridge, message: message)

        // Every chat action is looked up when tapped, so a row built before a
        // rebind reaches the current chat and holds nothing of the old one.
        // Whether actions exist only decides which buttons the row offers.
        let chat = actions != nil
        bridge.isActiveMessage = isActive
        bridge.commandStartTime = vm.commandStartTime
        bridge.onStop = chat && isActive ? { [weak self] in self?.actions?.stop() } : nil
        bridge.browserPool = vm.browserTabPool
        bridge.toolSnapshots = vm.toolSnapshots
        bridge.autoRetryAttempt = isLast ? vm.autoRetryAttempt : 0
        bridge.autoRetryCountdown = isLast ? vm.autoRetryCountdown : 0
        // Never offer Resume while the session tracker still reports the loop
        // as running (a reloaded view model can briefly see a tool-result tail).
        let trackerActive = isLast && vm.sessionId.map { SessionActivityTracker.shared.isActive($0) } == true
        bridge.canResume = isLast && vm.canResume && !vm.isProcessing && !trackerActive
        bridge.onResume = chat && isLast ? { [weak self] in self?.actions?.resume() } : nil
        bridge.onWithdraw = chat && message.isQueued ? { [weak self] in self?.actions?.withdraw(message.id) } : nil
        bridge.isStreaming = isActive
        bridge.onReadAloud = message.role == .assistant ? { [weak vm] in vm?.readReplyFromStart(message) } : nil
        bridge.onSpeakText = { [weak vm] text in vm?.speakText(text) }
        // Without chat actions (harness, test hosts) Copy Screenshot stays; a host whose actions leave it out hides it.
        bridge.onCopyScreenshot = chat && actions?.screenshot == nil ? nil : { [weak self, weak vm] in
            guard let self, let vm else { return }
            self.copyScreenshot(anchoredAt: message, messages: vm.messages)
        }
        bridge.onForceSync = actions?.forceSync != nil ? { [weak self] in self?.actions?.forceSync?() } : nil
        bridge.onShowCompactSummary = { [weak self] summary in
            guard let self else { return }
            // Re-pointed on every open so it always reaches the current view model.
            self.compactSummaryPresenter.onRevert = { [weak self] in self?.actions?.revertCompact() }
            self.compactSummaryPresenter.summary = summary
        }
        bridge.onShowFullError = { [weak self] text in self?.fullErrorPresenter.text = text }
        applyMessageActions(to: bridge, message: message, isLast: isLast, vm: vm)

        let after = FooterShape(bridge: bridge, message: message)
        lastFooterShapeByMessage[message.id] = after
        // A brand-new bridge is being configured from inside the cell
        // provider, mid-apply; its cell starts from scratch anyway.
        if !initialSetup, after != before {
            // Dropping the heights is not enough: nothing would measure the
            // row again, and the later observers see this shape as current.
            let id = message.id
            DispatchQueue.main.async { [weak self] in self?.remeasureFooter(of: id) }
            invalidateFooterHeightCaches(messageId: message.id)
            AppLogger(category: "BottomGapDiag").info(
                "[BottomGapDiag][footer-shape] msg=\(message.id.uuidString.prefix(8)) changed "
                + "active=\(before.isActiveMessage)→\(after.isActiveMessage) "
                + "typing=\(before.showsTypingIndicator)→\(after.showsTypingIndicator) "
                + "— footer height caches dropped")
        }
    }

    /// Retry / Edit / Delete-from / Compact: none on compacted history,
    /// dividers and info rows, or while a turn runs or compacts. Retry is for
    /// user messages and the last assistant reply; Delete-from skips queued
    /// messages (Withdraw removes those). Without chat actions (the harness
    /// and test hosts) the rows offer none of them.
    private func applyMessageActions(to bridge: CellStateBridgeV2, message: ChatMessage, isLast: Bool,
                                     vm: AIChatViewModel) {
        let readOnly = message.isCompactedHistory || message.role == .compactDivider || message.role == .systemInfo
        guard actions != nil, !readOnly, !vm.isProcessing, !vm.isCompacting else {
            bridge.onRetry = nil
            bridge.onEdit = nil
            bridge.onCompact = nil
            bridge.onDeleteFrom = nil
            return
        }
        let isUser = message.role == .user
        if isUser {
            bridge.onRetry = { [weak self] in self?.actions?.retryMessage(message.id) }
        } else if isLast {
            bridge.onRetry = { [weak self] in self?.actions?.retryLast() }
        } else {
            bridge.onRetry = nil
        }
        bridge.onEdit = isUser ? { [weak self] in self?.actions?.edit(message.id) } : nil
        bridge.onDeleteFrom = isUser && !message.isQueued && actions?.deleteFrom != nil
            ? { [weak self] in self?.actions?.deleteFrom?(message.id) } : nil
        bridge.onCompact = { [weak self] in self?.actions?.compact(message.id) }
    }

    /// After a processing / retry / resume state change: refresh the last
    /// message's bridge, retire the Resume offer and active flag on earlier
    /// messages, and refresh every user message (their actions depend on it).
    func updateLastCellBridge() {
        guard let vm else { return }
        let messages = vm.messages
        guard let last = messages.last else { return }
        if let bridge = cellBridges[last.id] { updateBridge(bridge, message: last, in: messages) }
        if messages.count >= 2, let previous = cellBridges[messages[messages.count - 2].id], previous.canResume {
            previous.canResume = false
            previous.onResume = nil
        }
        for message in messages.dropLast() where message.role == .assistant {
            if let bridge = cellBridges[message.id], bridge.isActiveMessage { bridge.isActiveMessage = false }
        }
        for message in messages where message.role == .user {
            if let bridge = cellBridges[message.id] { updateBridge(bridge, message: message, in: messages) }
        }
    }

    // MARK: Screenshot entry

    /// Long-press "Copy Screenshot": capture the user turn and its reply
    /// around `anchor` (either side of the pair).
    private func copyScreenshot(anchoredAt anchor: ChatMessage, messages: [ChatMessage]) {
        guard let index = messages.firstIndex(where: { $0.id == anchor.id }) else { return }
        let found = messages[index]
        let userId: UUID?, assistantId: UUID?
        switch found.role {
        case .user:
            userId = found.id
            assistantId = messages[(index + 1)...].first { $0.role == .assistant }?.id
        case .assistant:
            userId = messages[..<index].reversed().first { $0.role == .user }?.id
            assistantId = found.id
        default:
            return
        }
        guard let userId else { return }
        chatScreenshotLogger.info("[Entry-MenuCallback] anchor=\(anchor.id.uuidString.prefix(8)) role=\(found.role) anchorIdx=\(index)/\(messages.count) → userId=\(userId.uuidString.prefix(8)) assistantId=\(assistantId?.uuidString.prefix(8) ?? "nil")")
        if let image = captureScrollingTurnScreenshot(userMessageId: userId, assistantMessageId: assistantId) {
            actions?.screenshot?(image)
        }
    }
}
