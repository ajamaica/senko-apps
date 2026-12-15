import UIKit

/// Rules V: one real view over every attachment character.
extension SelectableMarkdownTextView {
    struct HostingState {
        /// What the text looked like when the last pass finished. Nil makes the next pass run whatever it finds.
        struct FinishedPass {
            let length: Int
            let lineWidth: CGFloat
            let viewCount: Int
            let tableGenerations: UInt64
        }

        /// What the last refresh that got as far as choosing between "in place" and "rebuild" saw.
        struct SeenByRefresh {
            let length: Int
            let lineWidth: CGFloat
        }

        var finishedPass: FinishedPass?
        var seenByRefresh: SeenByRefresh?
        /// The view last used for a code block, by the block's position among the code blocks.
        var codeViews: [Int: UIView] = [:]

        var refreshQueued = false
        var refreshesAbsorbed = 0
        var refreshRunning = false
        var refreshReentries = 0
        /// A refresh arrived while the view was in no window; it runs when the view is back in one.
        var refreshOwed = false
        var formulaRefreshQueued = false
    }

    /// Where an attachment's view belongs.
    struct Placement {
        /// What the layout manager reserves for the run, its width limited to the line.
        var box: CGRect
        /// The frame origin of the view.
        var origin: CGPoint
    }

    // MARK: Clearing (V13)

    func clearAllAttachmentViews() {
        for hosted in attachmentViews { hosted.removeFromSuperview() }
        attachmentViews = []
        attachmentViewMap = [:]
        hosting.codeViews = [:]
        hosting.finishedPass = nil
        hosting.seenByRefresh = nil
    }

    // MARK: A pass (V1–V8)

    func updateAttachmentViews() {
        let runs = attachmentRuns()
        let length = textStorage.length
        let lineWidth = textContainer.size.width

        if nothingToDo(for: runs, length: length, lineWidth: lineWidth) {
            SelectableMarkdownTextViewLog.hosting.info("pass skipped length=\(length) width=\(Int(lineWidth)) views=\(attachmentViewMap.count)")
            return
        }

        let pictures = runs.reduce(0) { $1.attachment is ImageAttachment ? $0 + 1 : $0 }
        if pictures > 0 {
            SelectableMarkdownTextViewLog.hosting.info("pass starts pictures=\(pictures) runs=\(runs.count) width=\(Int(lineWidth)) views=\(attachmentViewMap.count)")
        }

        // Positions are only right when the whole text is laid out with nothing cut off at the bottom.
        let heightBefore = textContainer.size.height
        let raisedHeight = heightBefore < CGFloat.greatestFiniteMagnitude
        if raisedHeight { textContainer.size.height = CGFloat.greatestFiniteMagnitude }
        layoutManager.invalidateGlyphs(forCharacterRange: wholeText, changeInLength: 0, actualCharacterRange: nil)
        layoutManager.ensureLayout(forCharacterRange: wholeText)

        let before = attachmentViewMap
        var views: [UIView] = []
        var map: [ObjectIdentifier: UIView] = [:]

        for run in runs {
            let key = ObjectIdentifier(run.attachment)
            let spot = placement(of: run)

            // One attachment object can fill several runs (a formula written twice). Each run is judged
            // against the view the object had before this pass, whatever an earlier run just did with it.
            let hosted: UIView?
            if let kept = before[key] {
                hosted = viewAfterReview(of: kept, for: run.attachment, at: spot)
            } else {
                hosted = firstView(for: run.attachment, at: spot)
            }
            guard let hosted else { continue }

            if hosted.superview !== self { addSubview(hosted) }
            views.append(hosted)
            map[key] = hosted
        }

        if raisedHeight { textContainer.size.height = heightBefore }

        // Views of attachments that left the text go, unless a code block took the view over by position.
        let listed = Set(views.map(ObjectIdentifier.init))
        for (key, old) in before where map[key] == nil && !listed.contains(ObjectIdentifier(old)) {
            old.removeFromSuperview()
        }

        attachmentViews = views
        attachmentViewMap = map
        hosting.finishedPass = HostingState.FinishedPass(
            length: length, lineWidth: lineWidth, viewCount: map.count,
            tableGenerations: tableGenerations(in: runs))
        setNeedsDisplay()

        #if DEBUG
        MessageListSnapshotCollector.captureIfEnabled(
            from: self, trigger: "mtv.updateAttachmentViews", triggerDetail: viewAddress)
        #endif
    }

    /// V2.
    private func nothingToDo(for runs: [AttachmentRun], length: Int, lineWidth: CGFloat) -> Bool {
        guard let last = hosting.finishedPass,
              last.length == length,
              abs(last.lineWidth - lineWidth) < 0.5,
              !attachmentViewMap.isEmpty,
              attachmentViewMap.count == last.viewCount
        else { return false }
        guard runs.allSatisfy({ attachmentViewMap[ObjectIdentifier($0.attachment)] != nil }) else { return false }
        return tableGenerations(in: runs) == last.tableGenerations
    }

    private func tableGenerations(in runs: [AttachmentRun]) -> UInt64 {
        runs.reduce(UInt64(0)) { sum, run in
            guard let table = run.attachment as? TableAttachment else { return sum }
            return sum &+ table.contentGeneration
        }
    }

    // MARK: Placement (V3)

    func placement(of run: AttachmentRun) -> Placement {
        let lineWidth = textContainer.size.width
        var glyphs = layoutManager.glyphRange(forCharacterRange: run.range, actualCharacterRange: nil)
        var box = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        if box.width < 1 || (lineWidth > 0 && box.width > lineWidth) { box.size.width = lineWidth }
        var origin = viewOrigin(of: run, glyphs: glyphs, box: box)

        if box.origin == .zero {
            // The layout manager can answer with a zero origin for a run it has not really placed yet.
            // Ask once more after making it lay that run out again.
            layoutManager.invalidateGlyphs(forCharacterRange: run.range, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.ensureLayout(forCharacterRange: wholeText)
            glyphs = layoutManager.glyphRange(forCharacterRange: run.range, actualCharacterRange: nil)
            let second = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            if second.origin != .zero {
                // Only the position is taken from the second answer; the size decided above stays.
                box.origin = second.origin
                origin = viewOrigin(of: run, glyphs: glyphs, box: box)
            }
        }
        return Placement(box: box, origin: origin)
    }

    /// The box's origin, except for a formula inside a line, which sits on its glyph's baseline.
    private func viewOrigin(of run: AttachmentRun, glyphs: NSRange, box: CGRect) -> CGPoint {
        guard let formula = run.attachment as? MathAttachment, !formula.isBlock, glyphs.length > 0 else {
            return box.origin
        }
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        guard line.height > 0 else { return box.origin }
        let glyphSpot = layoutManager.location(forGlyphAt: glyphs.location)
        let own = formula.attachmentBounds(
            for: textContainer, proposedLineFragment: line, glyphPosition: glyphSpot, characterIndex: run.range.location)
        guard own.height > 0 else { return box.origin }
        return CGPoint(
            x: line.minX + glyphSpot.x + own.origin.x + textContainerInset.left,
            y: line.minY + glyphSpot.y - own.height + textContainerInset.top)
    }

    // MARK: An attachment without a view (V4, V5)

    private func firstView(for attachment: NSTextAttachment, at spot: Placement) -> UIView? {
        if let code = attachment as? CodeBlockAttachment {
            return codeView(for: code, at: spot)
        }
        guard let provider = attachment as? AttachmentViewProviding else { return nil }

        switch attachment {
        case let table as TableAttachment:
            routeLinks(of: table)
        case let picture as ImageAttachment:
            followLoad(of: picture)
            logPicture(picture, "new")
        case let video as VideoAttachment:
            followLoad(of: video)
        case let formula as MathAttachment:
            followRender(of: formula)
        default:
            break
        }
        let made = provider.makeView(width: spot.box.width)
        made.frame.origin = spot.origin
        return made
    }

    /// A re-render makes a new attachment object for a code block that changed. Its view is found by the
    /// block's position instead, so code that is still streaming keeps its view and its scroll position.
    private func codeView(for code: CodeBlockAttachment, at spot: Placement) -> UIView {
        let hosted: UIView
        if let remembered = hosting.codeViews[code.blockIndex] {
            code.updateExistingView(remembered)
            // The attachment has just given the view its height; the box's can be out of date.
            remembered.frame = CGRect(
                x: spot.box.minX, y: spot.box.minY, width: spot.box.width, height: remembered.frame.height)
            hosted = remembered
        } else {
            hosted = code.makeView(width: spot.box.width)
            hosted.frame.origin = spot.origin
        }
        hosting.codeViews[code.blockIndex] = hosted
        return hosted
    }

    // MARK: An attachment already shown (V5, V7, V8)

    /// The view to show for an attachment that has `kept`: `kept` itself, moved, or a new one.
    private func viewAfterReview(of kept: UIView, for attachment: NSTextAttachment, at spot: Placement) -> UIView {
        let replacement: UIView?
        switch attachment {
        case let code as CodeBlockAttachment:
            hosting.codeViews[code.blockIndex] = kept
            replacement = nil
        case let table as TableAttachment:
            replacement = newTableView(insteadOf: kept, for: table, at: spot)
        case let picture as ImageAttachment:
            replacement = newPictureView(insteadOf: kept, for: picture, at: spot)
        case let video as VideoAttachment:
            followLoad(of: video)
            if video.thumbnail != nil, !showsPicture(kept) {
                kept.removeFromSuperview()
                replacement = video.makeView(width: spot.box.width)
            } else {
                replacement = nil
            }
        case let formula as MathAttachment:
            replacement = newFormulaView(insteadOf: kept, for: formula, at: spot)
        default:
            replacement = nil
        }
        let shown = replacement ?? kept
        shown.frame.origin = spot.origin
        return shown
    }

    /// V7. Nil keeps the view.
    private func newTableView(insteadOf kept: UIView, for table: TableAttachment, at spot: Placement) -> UIView? {
        let sizeIsOff = abs(kept.frame.height - spot.box.height) > 1 || abs(kept.frame.width - spot.box.width) > 1
        let scroll = TableAttachment.tableScrollView(in: kept)

        if let scroll, scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
            // A finger is on the table, or it is still gliding: swapping the view now would cut that off.
            if table.needsViewRebuild || sizeIsOff {
                scroll.onInteractionEnded = { [weak self] in
                    DispatchQueue.main.async { [weak self] in self?.refreshAttachmentViews() }
                }
            }
            return nil
        }

        if table.needsViewRebuild {
            table.needsViewRebuild = false
        } else if !sizeIsOff {
            return nil
        }

        kept.removeFromSuperview()
        if let scroll, scroll.contentOffset.x > 0 { table.preservedScrollOffset = scroll.contentOffset }
        routeLinks(of: table)
        return table.makeView(width: spot.box.width)
    }

    /// V8, pictures. Nil keeps the view.
    private func newPictureView(insteadOf kept: UIView, for picture: ImageAttachment, at spot: Placement) -> UIView? {
        var reason: String?
        if picture.needsViewRebuild {
            picture.needsViewRebuild = false
            reason = "marked for rebuild"
        }
        followLoad(of: picture)
        if reason == nil, picture.loadedImage != nil, !showsPicture(kept) {
            reason = "loaded, view shows none"
        }
        guard let reason else {
            logPicture(picture, "kept")
            return nil
        }
        logPicture(picture, "replaced (\(reason))")
        kept.removeFromSuperview()
        return picture.makeView(width: spot.box.width)
    }

    /// V8, formulas. Nil keeps the view.
    private func newFormulaView(insteadOf kept: UIView, for formula: MathAttachment, at spot: Placement) -> UIView? {
        var replace = false
        if formula.needsViewRebuild {
            formula.needsViewRebuild = false
            replace = true
        }
        followRender(of: formula)
        if !replace, formula.renderedImage != nil, !showsPicture(kept) { replace = true }
        guard replace else { return nil }
        kept.removeFromSuperview()
        return formula.makeView(width: spot.box.width)
    }

    /// Whether an image view sits one or two levels below `view`. `view` itself is not looked at.
    private func showsPicture(_ view: UIView) -> Bool {
        view.subviews.contains { child in
            child is UIImageView || child.subviews.contains { $0 is UIImageView }
        }
    }

    // MARK: Callbacks given to attachments (V6, V8)

    /// A link tapped in a table goes where the wrapper sends links at that moment.
    private func routeLinks(of table: TableAttachment) {
        // A Code conversation's table (or one whose wrapper is gone, failing closed) acts only on http(s) links with no
        // action installed; any other chat's opens as on main (ChatTextLinks).
        table.linksGate = ChatLinksGate { [weak self] in self?.wrapperCoordinator?.gatesLinks ?? true }
        table.onOpenURL = { [weak self] url in
            ChatTextLinks.open(url, handler: self?.wrapperCoordinator?.linkHandler, gated: self?.wrapperCoordinator?.gatesLinks ?? true)
        }
    }

    private func refreshOnNextTurn() -> () -> Void {
        return { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.refreshAttachmentViews() }
        }
    }

    private func followLoad(of picture: ImageAttachment) {
        if picture.loadedImage == nil {
            picture.onLoad = refreshOnNextTurn()
            picture.beginLoadingIfNeeded()
        } else {
            picture.onLoad = nil
        }
    }

    /// Asked on every pass, also when the thumbnail is already there.
    private func followLoad(of video: VideoAttachment) {
        video.onLoad = refreshOnNextTurn()
        video.beginLoadingIfNeeded()
    }

    private func followRender(of formula: MathAttachment) {
        formula.onLoad = { [weak self] in self?.requestFormulaRefresh() }
        formula.beginRenderingIfNeeded()
    }

    private func logPicture(_ picture: ImageAttachment, _ outcome: String) {
        let tag = ObjectIdentifier(picture).hashValue & 0xFFFF
        SelectableMarkdownTextViewLog.hosting.info("picture #\(tag) \(ImageAttachment.shortSrc(picture.source)): \(outcome)")
    }

    // MARK: Refreshing (V9–V11)

    /// Many formulas finish in the same turn; together they ask for one refresh.
    func requestFormulaRefresh() {
        guard !hosting.formulaRefreshQueued else { return }
        hosting.formulaRefreshQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hosting.formulaRefreshQueued = false
            self.refreshAttachmentViews()
        }
    }

    func refreshAttachmentViews() {
        guard !hosting.refreshQueued else {
            hosting.refreshesAbsorbed += 1
            return
        }
        hosting.refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let absorbed = self.hosting.refreshesAbsorbed
            self.hosting.refreshQueued = false
            self.hosting.refreshesAbsorbed = 0
            if absorbed > 0 {
                SelectableMarkdownTextViewLog.hosting.info("refresh took in \(absorbed) more requests")
            }
            self.refreshNow()
        }
    }

    private func refreshNow() {
        let length = textStorage.length
        let lineWidth = textContainer.size.width
        SelectableMarkdownTextViewLog.hosting.info("refresh starts length=\(length) width=\(Int(lineWidth)) views=\(attachmentViews.count)")

        guard window != nil else {
            hosting.refreshOwed = true
            return
        }
        guard !hosting.refreshRunning else {
            hosting.refreshReentries += 1
            SelectableMarkdownTextViewLog.hostingReentry.warning(
                "refresh entered again, hit \(hosting.refreshReentries) inWindow=\(window != nil) views=\(attachmentViews.count)")
            return
        }
        hosting.refreshRunning = true
        defer { hosting.refreshRunning = false }

        layoutManager.invalidateLayout(forCharacterRange: wholeText, actualCharacterRange: nil)
        layoutManager.ensureLayout(for: textContainer)

        lastComputedHeight = 0
        heightReport.measured = nil

        let inPlace: Bool
        if let seen = hosting.seenByRefresh {
            inPlace = seen.length == length && abs(seen.lineWidth - lineWidth) < 0.5 && !attachmentViewMap.isEmpty
        } else {
            inPlace = false
        }
        if inPlace {
            SelectableMarkdownTextViewLog.hosting.info("refresh in place length=\(length) width=\(Int(lineWidth)) views=\(attachmentViews.count)")
        } else {
            for hosted in attachmentViews { hosted.removeFromSuperview() }
            attachmentViews = []
            attachmentViewMap = [:]
            hosting.codeViews = [:]
        }
        hosting.seenByRefresh = HostingState.SeenByRefresh(length: length, lineWidth: lineWidth)

        hosting.finishedPass = nil
        updateAttachmentViews()

        dropCachedSizesAroundThisView()
        invalidateCellSizeIfNeeded()
    }

    /// V11: the row's remembered height and the wrapper's sizes were worked out for the old views.
    private func dropCachedSizesAroundThisView() {
        var ancestor: UIView? = self
        var row: SelfSizingCell?
        while let current = ancestor {
            if let found = current as? SelfSizingCell {
                row = found
                break
            }
            ancestor = current.superview
        }
        if let row,
           let list = row.superview as? UICollectionView,
           let layout = list.collectionViewLayout as? MessageListLayout,
           let key = row.contentKey {
            layout.invalidateMemo(forKey: SelfSizingCell.renderQualifiedKey(key, for: row))
            layout.invalidateMemo(forKey: key)
        }
        if let coordinator = wrapperCoordinator {
            coordinator.cachedSizes = [:]
            coordinator.cachedSizeMarkdownCount = -1
        }
    }
}
