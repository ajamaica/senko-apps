import UIKit

/// Rules H: telling the message list that this block's height changed, so the row is measured again.
extension SelectableMarkdownTextView {
    struct HeightReportState {
        /// What a height was last measured for. While none of it changed there is nothing to measure.
        struct Measured {
            let length: Int
            let width: CGFloat
            let contentSum: UInt64
        }

        var measured: Measured?
        /// A new height was found while the list was settling a scroll and has not been handed over yet.
        var correctionOwed = false
        var running = false
        var reentries = 0
        var retryPending = false
    }

    private static let retryDelay: TimeInterval = 0.6
    private static let retryLimit = 10

    /// The message list's layout when it is one that can hold back row heights, and is doing so right now.
    private var listIsHoldingBackHeights: Bool {
        (enclosingList?.collectionViewLayout as? MessageListLayout)?.deferSelfSizing ?? false
    }

    func invalidateCellSizeIfNeeded() {
        let lineWidth = textContainer.size.width
        guard lineWidth > 1 else { return }

        guard !heightReport.running else {
            // The list's layout can call back into this view while it is being told.
            heightReport.reentries += 1
            SelectableMarkdownTextViewLog.height.warning(
                "height check entered again, hit \(heightReport.reentries) inWindow=\(window != nil)")
            return
        }
        heightReport.running = true
        defer { heightReport.running = false }

        let length = textStorage.length
        let measureWidth = bounds.width > 1 ? bounds.width : lineWidth
        let contentSum = sizedContentSum()

        if let last = heightReport.measured,
           !heightReport.correctionOwed,
           last.length == length,
           abs(last.width - measureWidth) < 0.5,
           last.contentSum == contentSum,
           lastComputedHeight > 0 {
            SelectableMarkdownTextViewLog.height.info(
                "nothing changed length=\(length) width=\(Self.short(measureWidth)) height=\(Self.short(lastComputedHeight))")
            return
        }

        let newHeight = sizeThatFits(CGSize(width: measureWidth, height: .greatestFiniteMagnitude)).height
        makeContainerHeightUnlimited()
        let nowMeasured = HeightReportState.Measured(length: length, width: measureWidth, contentSum: contentSum)

        // H5: within a point of what the row already has.
        if abs(newHeight - lastComputedHeight) <= 1 {
            heightReport.measured = nowMeasured
            if heightReport.correctionOwed { settleOwedCorrection(height: newHeight) }
            return
        }

        // H6: a row that changes height under a scroll that is coming to rest makes the list jump.
        let delta = newHeight - lastComputedHeight
        if listIsHoldingBackHeights, !(delta > 30 && holdsPictureOrVideo()) {
            heightReport.correctionOwed = true
            SelectableMarkdownTextViewLog.height.info(
                "list is settling, owing delta=\(Self.short(delta)) height=\(Self.short(newHeight)) length=\(length) inWindow=\(window != nil)")
            armRetry(attempt: 0)
            return
        }

        // H8
        let heightBefore = lastComputedHeight
        heightReport.measured = nowMeasured
        lastComputedHeight = newHeight
        if heightReport.correctionOwed {
            heightReport.correctionOwed = false
            SelectableMarkdownTextViewLog.height.info("owed correction paid by a commit, height=\(Self.short(newHeight))")
        }
        if let coordinator = wrapperCoordinator {
            coordinator.cachedSizes = [Int(measureWidth.rounded()): newHeight]
            coordinator.cachedSizeMarkdownCount = rawMarkdown.isEmpty ? length : rawMarkdown.utf16.count
        }

        // H9
        if heightBefore <= 0 {
            // A first measurement: the row was sized from this text already, unless it visibly disagrees.
            guard let row = enclosingRow as? SelfSizingCell,
                  row.bounds.height > 4,
                  abs(row.bounds.height - newHeight) > 8
            else { return }
            SelectableMarkdownTextViewLog.height.info(
                "first measurement disagrees with the row: row=\(Self.short(row.bounds.height)) height=\(Self.short(newHeight)) width=\(Self.short(measureWidth))")
        }
        (enclosingRow as? SelfSizingCell)?.clearCachedHeight()
        enclosingList?.collectionViewLayout.invalidateLayout()
    }

    func consumeDeferredCorrectionIfNeeded() {
        guard heightReport.correctionOwed else { return }
        SelectableMarkdownTextViewLog.height.info("taking up the owed correction, length=\(textStorage.length) inWindow=\(window != nil)")
        invalidateCellSizeIfNeeded()
    }

    /// H5 with a debt: the height is the committed one again, but the row may still show an older one.
    private func settleOwedCorrection(height: CGFloat) {
        if listIsHoldingBackHeights {
            SelectableMarkdownTextViewLog.height.info("owed correction held, list still settling, height=\(Self.short(height))")
            armRetry(attempt: 0)
            return
        }
        (enclosingRow as? SelfSizingCell)?.clearCachedHeight()
        enclosingList?.collectionViewLayout.invalidateLayout()
        heightReport.correctionOwed = false
        SelectableMarkdownTextViewLog.height.info("owed correction applied, height=\(Self.short(height))")
    }

    /// H7: one timer at most per view. `attempt` counts the firings in a row that found the list still settling.
    private func armRetry(attempt: Int) {
        guard !heightReport.retryPending else { return }
        heightReport.retryPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in
            guard let self else { return }
            self.heightReport.retryPending = false
            guard self.heightReport.correctionOwed else { return }
            guard self.listIsHoldingBackHeights else {
                self.invalidateCellSizeIfNeeded()
                return
            }
            let attempts = attempt + 1
            if attempts >= Self.retryLimit {
                SelectableMarkdownTextViewLog.height.info("giving up timed retries after \(attempts) attempts, correction stays owed")
            } else {
                self.armRetry(attempt: attempts)
            }
        }
    }

    /// H3: changes when a table or a code block changed, also when the text length did not.
    private func sizedContentSum() -> UInt64 {
        attachmentRuns().reduce(UInt64(0)) { sum, run in
            switch run.attachment {
            case let table as TableAttachment: return sum &+ table.contentGeneration
            case let code as CodeBlockAttachment: return sum &+ UInt64(bitPattern: Int64(code.contentFingerprint))
            default: return sum
            }
        }
    }

    private func holdsPictureOrVideo() -> Bool {
        attachmentRuns().contains { $0.attachment is ImageAttachment || $0.attachment is VideoAttachment }
    }

    private static func short(_ value: CGFloat) -> String {
        String(format: "%.1f", Double(value))
    }
}
