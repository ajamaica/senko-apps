import UIKit

// "Copy Screenshot": one image of a user turn and its reply, stitched from
// viewport snapshots while scrolling the live list through the turn.
extension CollectionViewMessageListV3.Coordinator {

    /// The first text view holding a non-empty selection (diagnostics only).
    @MainActor
    private func selectedTextView(in cv: UICollectionView) -> UITextView? {
        SelfSizingCell.subtree(of: cv).lazy.compactMap { $0 as? UITextView }.first { $0.selectedRange.length > 0 }
    }

    /// Hide selection handles, loupes and tinted ranges from the capture.
    @MainActor
    private func clearTextSelection(in cv: UICollectionView) {
        cv.window?.endEditing(true)
        UIMenuController.shared.hideMenu()
        for case let tv as UITextView in SelfSizingCell.subtree(of: cv) {
            if tv.isFirstResponder { tv.resignFirstResponder() }
            // A zero-length range first: nil alone does not always clear it.
            if let start = tv.position(from: tv.beginningOfDocument, offset: 0) {
                tv.selectedTextRange = tv.textRange(from: start, to: start)
            }
            tv.selectedTextRange = nil
        }
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    /// Capture from the user message through the last row of the reply.
    ///
    /// The list is scrolled page by page; each page is cropped below the
    /// navigation bar (+10pt) and above the composer, and pages abut exactly.
    /// Auto-scroll and the load clamp are suspended for the duration (they
    /// would pull the offset back to the bottom), and the original offset,
    /// mode, appearance and backgrounds are restored before returning.
    @MainActor
    func captureScrollingTurnScreenshot(userMessageId: UUID, assistantMessageId: UUID?) -> UIImage? {
        let t0 = CACurrentMediaTime()
        func ms() -> String { String(format: "%6.1fms", (CACurrentMediaTime() - t0) * 1000) }
        func f(_ v: CGFloat) -> String { String(format: "%.1f", v) }
        let log = chatScreenshotLogger

        guard let cv = collectionView, let snapshot = dataSource?.snapshot() else {
            screenshotLogger.info("captureScrolling: no cv or snapshot")
            log.info("[Stage1-Entry] \(ms()) ABORT — no cv or snapshot")
            return nil
        }
        let rows = snapshot.itemIdentifiers
        guard let first = rows.firstIndex(of: .wholeMessage(userMessageId)) else {
            screenshotLogger.info("captureScrolling: user item not found")
            log.info("[Stage1-Entry] \(ms()) ABORT — user message id=\(userMessageId.uuidString.prefix(8)) not found in snapshot")
            return nil
        }
        // The reply's last row of any kind: earlier turns have no footer row.
        let last = assistantMessageId.flatMap { id in rows.lastIndex { $0.messageId == id } } ?? first
        guard last >= first else { return nil }

        let savedOffset = cv.contentOffset
        let savedMode = scrollMode
        let savedClamp = clampAfterSessionLoad
        scrollMode = .userBrowsing
        clampAfterSessionLoad = false
        func restoreScrollState() {
            scrollMode = savedMode
            clampAfterSessionLoad = savedClamp
        }

        log.info("[Stage1-Entry] \(ms()) userMsg=\(userMessageId.uuidString.prefix(8)) startIdx=\(first) endIdx=\(last) totalItems=\(rows.count) scrollMode=\(savedMode == .autoScrolling ? "auto" : "browse")→browse(suspended) clampAfterSessionLoad=\(savedClamp)→false")
        log.info("[Stage1-Entry] \(ms()) cv.contentOffset=(\(f(savedOffset.x)),\(f(savedOffset.y)))")
        log.info("[Stage1-Entry] \(ms()) cv.bounds=\(String(format: "%.0fx%.0f", cv.bounds.width, cv.bounds.height)) cv.contentSize=\(String(format: "%.0fx%.0f", cv.contentSize.width, cv.contentSize.height))")
        log.info("[Stage1-Entry] \(ms()) cv.adjustedContentInset=(t=\(f(cv.adjustedContentInset.top)) b=\(f(cv.adjustedContentInset.bottom)))")
        let frameAt = { (i: Int) in cv.layoutAttributesForItem(at: IndexPath(item: i, section: 0))?.frame }
        let entryFirst = frameAt(first), entryLast = frameAt(last)
        func describe(_ r: CGRect?) -> String { r.map { String(format: "y=%.1f h=%.1f", $0.minY, $0.height) } ?? "nil" }
        log.info("[Stage1-Entry] \(ms()) PRE-warm firstFrame=\(describe(entryFirst)) lastFrame=\(describe(entryLast))")
        if let frame = entryFirst {
            let top = savedOffset.y, bottom = savedOffset.y + cv.bounds.height
            let onScreen = frame.maxY >= top && frame.minY <= bottom
            log.info("[Stage1-Entry] \(ms()) userMessage visibleAtLongPress=\(onScreen) frameRange=[\(f(frame.minY)),\(f(frame.maxY))] viewportRange=[\(f(top)),\(f(bottom))]")
        }
        if let tv = selectedTextView(in: cv) {
            let r = tv.selectedRange
            log.info("[Stage1-Entry] \(ms()) selection ACTIVE on textView=\(String(format: "%p", Int(bitPattern: Unmanaged.passUnretained(tv).toOpaque()))) range=(loc=\(r.location), len=\(r.length)) textLen=\(tv.textStorage.length)")
        } else {
            log.info("[Stage1-Entry] \(ms()) no active text selection")
        }

        clearTextSelection(in: cv)
        cv.layoutIfNeeded()
        // One turn for the selection to release, or the next scroll can no-op.
        wait(0.05)

        let viewportHeight = cv.bounds.height
        let bottomMask = max(0, cv.adjustedContentInset.bottom)
        let topMask = max(0, cv.adjustedContentInset.top)
        let cropTop = topMask + 10
        let pageHeight = max(1, viewportHeight - cropTop - bottomMask)
        log.info("[Stage2-Warming] \(ms()) BEGIN viewportH=\(f(viewportHeight)) topMask=\(f(topMask)) bottomMask=\(f(bottomMask)) cropTop=\(f(cropTop)) usableH=\(f(pageHeight))")

        // Warm: scroll the turn through once so every row exists and its
        // frame is measured, not estimated.
        let beforeWarm = cv.contentOffset.y
        cv.scrollToItem(at: IndexPath(item: first, section: 0), at: .top, animated: false)
        cv.layoutIfNeeded()
        wait(0.15)
        log.info("[Stage2-Warming] \(ms()) STEP1 scrollToItem(startIdx) offset: \(f(beforeWarm)) → \(f(cv.contentOffset.y)) Δ=\(f(cv.contentOffset.y - beforeWarm))")
        let estimatedEnd = frameAt(last)?.maxY ?? (cv.contentOffset.y + viewportHeight * 3)
        var warmY = cv.contentOffset.y + cropTop
        var warmSteps = 0
        log.info("[Stage2-Warming] \(ms()) STEP2 begin estLast=\(f(estimatedEnd)) initialWarmY=\(f(warmY))")
        while warmY < estimatedEnd && warmSteps < 200 {
            warmSteps += 1
            cv.contentOffset = CGPoint(x: 0, y: warmY - cropTop)
            cv.layoutIfNeeded()
            wait(0.1)
            let reached = cv.contentOffset.y + cropTop
            if reached + pageHeight >= estimatedEnd { break }
            if reached <= warmY - 0.5 && warmSteps > 1 { break }
            warmY = reached + pageHeight
        }
        cv.layoutIfNeeded()
        screenshotLogger.info("captureScrolling: warming pass complete (\(warmSteps) steps)")
        log.info("[Stage2-Warming] \(ms()) END steps=\(warmSteps) finalOffset=\(f(cv.contentOffset.y)) estLast=\(f(estimatedEnd))")

        // Back to the user message, then read the measured frames.
        let beforeAnchor = cv.contentOffset.y
        cv.scrollToItem(at: IndexPath(item: first, section: 0), at: .top, animated: false)
        cv.layoutIfNeeded()
        wait(0.05)
        log.info("[Stage3-ReAnchor] \(ms()) scrollToItem(startIdx, .top) offset: \(f(beforeAnchor)) → \(f(cv.contentOffset.y)) Δ=\(f(cv.contentOffset.y - beforeAnchor))")
        guard let firstFrame = frameAt(first), let lastFrame = frameAt(last) else {
            screenshotLogger.info("captureScrolling: missing layout attributes")
            log.info("[Stage3-ReAnchor] \(ms()) ABORT — missing layout attributes (firstAttrs=\(frameAt(first) == nil ? "nil" : "ok") lastAttrs=\(frameAt(last) == nil ? "nil" : "ok"))")
            cv.contentOffset = savedOffset
            restoreScrollState()
            return nil
        }
        let turnTop = firstFrame.minY - 10
        let turnBottom = lastFrame.maxY
        let turnHeight = turnBottom - turnTop
        log.info("[Stage3-ReAnchor] \(ms()) MEASURED firstFrame=\(String(format: "y=%.1f h=%.1f maxY=%.1f", firstFrame.minY, firstFrame.height, firstFrame.maxY)) lastFrame=\(String(format: "y=%.1f h=%.1f maxY=%.1f", lastFrame.minY, lastFrame.height, lastFrame.maxY))")
        log.info("[Stage3-ReAnchor] \(ms()) DERIVED turnTopY=\(f(turnTop)) turnBottomY=\(f(turnBottom)) totalH=\(f(turnHeight))")
        let expectedOffset = turnTop - cropTop
        let misalignment = cv.contentOffset.y - expectedOffset
        log.info("[Stage3-ReAnchor] \(ms()) ALIGN cv.contentOffset.y=\(f(cv.contentOffset.y)) expected=(turnTopY - cropTop)=\(f(expectedOffset)) DELTA=\(f(misalignment)) (positive=scrolled past top)")
        let maxOff = max(0, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
        let recognizers = (cv.gestureRecognizers ?? []).map { "\(type(of: $0)):\($0.state.rawValue)" }.joined(separator: ",")
        log.info("[Stage3-ReAnchor] \(ms()) PIN-STATE scrollMode=\(self.scrollMode == .autoScrolling ? "auto" : "browse") clampAfterSessionLoad=\(self.clampAfterSessionLoad) isAnimatingScrollToBottom=\(self.isAnimatingScrollToBottom) maxOff=\(f(maxOff)) currentOffset.y=\(f(cv.contentOffset.y)) nearBottom=\((maxOff - cv.contentOffset.y) < 60) tracking=\(cv.isTracking) decel=\(cv.isDecelerating) dragging=\(cv.isDragging) GRs=\(recognizers)")
        if abs(misalignment) > 1 { forceOffset(expectedOffset, in: cv, log: log, ms: ms) }
        guard turnHeight > 0 else {
            cv.contentOffset = savedOffset
            restoreScrollState()
            return nil
        }
        screenshotLogger.info("captureScrolling: turn=[\(Int(turnTop)),\(Int(turnBottom))] totalH=\(Int(turnHeight)) usableH=\(Int(pageHeight))")

        let scale = WindowMetrics.displayScale(of: cv.window)
        let width = cv.bounds.width
        let style = cv.traitCollection.userInterfaceStyle
        logAppearance(cv, style: style)
        // style: exception (Chat content: the conversation screenshot's page colour)
        let background = UIColor.systemBackground.resolvedColor(with: cv.traitCollection)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        background.getRed(&r, green: &g, blue: &b, alpha: &a)
        screenshotLogger.info("captureScrolling [DEBUG] resolved systemBackground RGBA=(\(r),\(g),\(b),\(a))")

        // Lock the appearance, and swap the transparent backgrounds for the
        // real one: drawHierarchy renders this subtree alone, so a clear
        // background would come out black.
        let savedStyle = cv.overrideUserInterfaceStyle
        let savedBackground = cv.backgroundColor
        let savedParentBackground = cv.superview?.backgroundColor
        cv.overrideUserInterfaceStyle = style == .dark ? .dark : .light
        cv.backgroundColor = background
        cv.superview?.backgroundColor = background

        let pages = capturePages(cv, from: turnTop, to: turnBottom, cropTop: cropTop, pageHeight: pageHeight,
                                 scale: scale, background: background, log: log, ms: ms)
        let image = composite(pages, width: width, turnTop: turnTop, turnHeight: turnHeight, scale: scale,
                              background: background, log: log, ms: ms)

        cv.overrideUserInterfaceStyle = savedStyle
        cv.backgroundColor = savedBackground
        cv.superview?.backgroundColor = savedParentBackground
        if let pixel = Self.samplePixel(image.cgImage, x: 10, y: 10) {
            screenshotLogger.info("captureScrolling [DEBUG] FINAL image pixel(10,10) RGBA=(\(pixel.r),\(pixel.g),\(pixel.b),\(pixel.a)) bpp=\(pixel.bpp) size=\(pixel.width)x\(pixel.height)")
        }
        cv.contentOffset = savedOffset
        cv.layoutIfNeeded()
        restoreScrollState()
        log.info("[Stage6-Exit] \(ms()) restored cv.contentOffset=\(f(savedOffset.y)) scrollMode=\(savedMode == .autoScrolling ? "auto" : "browse") returning image=\(String(format: "%.0fx%.0f", image.size.width, image.size.height))")
        return image
    }

    /// The re-anchor scroll did not land (a selection long-press can hold the
    /// scroll view): with gestures disabled, set the offset, and if something
    /// put it back, assign it directly. Each attempt is traced.
    @MainActor
    private func forceOffset(_ expected: CGFloat, in cv: UICollectionView, log: AppLogger, ms: () -> String) {
        func f(_ v: CGFloat) -> String { String(format: "%.1f", v) }
        clearTextSelection(in: cv)
        let recognizers = (cv.gestureRecognizers ?? []).map { ($0, $0.isEnabled) }
        recognizers.forEach { $0.0.isEnabled = false }
        let a0 = cv.contentOffset.y
        cv.setContentOffset(CGPoint(x: 0, y: max(0, expected)), animated: false)
        let a1 = cv.contentOffset.y
        cv.layoutIfNeeded()
        let a2 = cv.contentOffset.y
        wait(0.1)
        let a3 = cv.contentOffset.y
        var b: (CGFloat, CGFloat, CGFloat)?
        if abs(a3 - expected) > 1 {
            let b0 = cv.contentOffset.y
            cv.contentOffset = CGPoint(x: 0, y: max(0, expected))
            let b1 = cv.contentOffset.y
            wait(0.1)
            b = (b0, b1, cv.contentOffset.y)
        }
        recognizers.forEach { $0.0.isEnabled = $0.1 }
        log.info("[Stage3-ReAnchor] \(ms()) FORCE-COMMIT-A setContentOffset(animated:false) target=\(f(expected)) trace: pre=\(f(a0)) postSet=\(f(a1)) postLayout=\(f(a2)) postRunloop=\(f(a3))")
        if let b {
            log.info("[Stage3-ReAnchor] \(ms()) FORCE-COMMIT-B contentOffset= assignment target=\(f(expected)) trace: pre=\(f(b.0)) postSet=\(f(b.1)) postRunloop=\(f(b.2))")
        }
        log.info("[Stage3-ReAnchor] \(ms()) FORCE-COMMIT FINAL offset=\(f(cv.contentOffset.y)) postDelta=\(f(cv.contentOffset.y - expected)) (postDelta=0 means commit succeeded)")
    }

    private func logAppearance(_ cv: UICollectionView, style: UIUserInterfaceStyle) {
        let log = screenshotLogger
        log.info("captureScrolling [DEBUG] cv.traitCollection.userInterfaceStyle=\(style.rawValue) (0=unspec,1=light,2=dark)")
        log.info("captureScrolling [DEBUG] window.traitCollection.userInterfaceStyle=\(cv.window?.traitCollection.userInterfaceStyle.rawValue ?? -1)")
        log.info("captureScrolling [DEBUG] window.overrideUserInterfaceStyle=\(cv.window?.overrideUserInterfaceStyle.rawValue ?? -1)")
        log.info("captureScrolling [DEBUG] cv.overrideUserInterfaceStyle=\(cv.overrideUserInterfaceStyle.rawValue)")
        log.info("captureScrolling [DEBUG] cv.backgroundColor=\(String(describing: cv.backgroundColor))")
        var view = cv.superview
        var depth = 0
        while let v = view, depth < 5 {
            let bg = v.backgroundColor?.resolvedColor(with: v.traitCollection)
            log.info("captureScrolling [DEBUG] superview[\(depth)] \(type(of: v)) bg=\(String(describing: bg)) overrideStyle=\(v.overrideUserInterfaceStyle.rawValue)")
            view = v.superview
            depth += 1
        }
    }

    /// One page of the capture: its viewport snapshot and the content range it covers.
    private struct Page {
        let snapshot: UIImage
        /// Content y at the viewport's top.
        let viewportY: CGFloat
        let start: CGFloat
        let end: CGFloat
    }

    /// Snapshot pages until the turn's bottom, then recover any tail the
    /// offset clamp kept out of reach. Pages are captured with no outer
    /// graphics context (nested drawHierarchy produced black pages) and
    /// composited afterwards.
    @MainActor
    private func capturePages(_ cv: UICollectionView, from turnTop: CGFloat, to turnBottom: CGFloat, cropTop: CGFloat,
                              pageHeight: CGFloat, scale: CGFloat, background: UIColor, log: AppLogger,
                              ms: () -> String) -> [Page] {
        func f(_ v: CGFloat) -> String { String(format: "%.1f", v) }
        func snapshotViewport() -> UIImage {
            let size = cv.bounds.size
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = true
            format.preferredRange = .standard
            return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                background.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                cv.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
        }
        func settlePage() {
            cv.layoutIfNeeded()
            cv.layer.displayIfNeeded()
            wait(0.15)
            clearTextSelection(in: cv)
        }

        log.info("[Stage4-PageLoop] \(ms()) BEGIN turnTopY=\(f(turnTop)) turnBottomY=\(f(turnBottom)) finalCanvas=\(String(format: "%.0fx%.0f", cv.bounds.width, turnBottom - turnTop)) scale=\(scale)")
        var pages: [Page] = []
        var covered = turnTop
        var next = turnTop
        var previous = -CGFloat.greatestFiniteMagnitude
        var count = 0
        while next < turnBottom && count < 200 {
            count += 1
            let started = CACurrentMediaTime()
            let target = next - cropTop
            let before = cv.contentOffset.y
            cv.contentOffset = CGPoint(x: 0, y: target)
            settlePage()
            // UIKit clamps near the ends; work from where it actually is.
            let reached = cv.contentOffset.y + cropTop
            log.info("[Stage4-PageLoop] \(ms()) page=\(count) nextContentY=\(f(next)) target=(offset=\(f(target))) before=\(f(before)) after=\(f(cv.contentOffset.y)) clampDelta=\(f(cv.contentOffset.y - target)) actualY=\(f(reached))")
            if reached <= previous + 0.5 && count > 1 {
                log.info("[Stage4-PageLoop] \(ms()) page=\(count) BREAK — actualY=\(f(reached)) <= lastActualY=\(f(previous))+0.5 (no progress)")
                break
            }
            previous = reached
            let end = min(turnBottom, reached + pageHeight)
            guard end - reached > 0 else {
                log.info("[Stage4-PageLoop] \(ms()) page=\(count) BREAK — sliceH=\(f(end - reached)) <= 0")
                break
            }
            let snapStarted = CACurrentMediaTime()
            let snap = snapshotViewport()
            log.info("[Stage4-PageLoop] \(ms()) page=\(count) slice=[\(f(reached)),\(f(end))] sliceH=\(f(end - reached)) snap=\(String(format: "%.0fx%.0f", snap.size.width, snap.size.height)) snapTime=\(f((CACurrentMediaTime() - snapStarted) * 1000))ms pageTime=\(f((CACurrentMediaTime() - started) * 1000))ms")
            if count <= 2, let pixel = Self.samplePixel(snap.cgImage, x: Int(10 * scale), y: Int((cropTop + 10) * scale)) {
                screenshotLogger.info("captureScrolling [DEBUG] page\(count) snap pixel(\(Int(10 * scale)),\(Int((cropTop + 10) * scale))) RGBA=(\(pixel.r),\(pixel.g),\(pixel.b),\(pixel.a)) bpp=\(pixel.bpp) size=\(pixel.width)x\(pixel.height) colorSpace=\(String(describing: snap.cgImage?.colorSpace?.name))")
            }
            pages.append(Page(snapshot: snap, viewportY: reached - cropTop, start: reached, end: end))
            covered = max(covered, end)
            if end >= turnBottom { break }
            next = reached + pageHeight
        }
        if covered < turnBottom - 0.5 {
            let maxScroll = max(0, cv.contentSize.height - cv.bounds.height)
            log.info("[Stage4-PageLoop] \(ms()) tail-clamp NEEDED drawnEndY=\(f(covered)) < turnBottomY=\(f(turnBottom)) maxScrollY=\(f(maxScroll))")
            cv.contentOffset = CGPoint(x: 0, y: maxScroll)
            settlePage()
            let snap = snapshotViewport()
            let end = min(turnBottom, maxScroll + cv.bounds.height)
            pages.append(Page(snapshot: snap, viewportY: maxScroll, start: covered, end: end))
            screenshotLogger.info("captureScrolling: tail-clamp recovery added [\(Int(covered)),\(Int(end))] (was missing)")
            covered = max(covered, end)
        }
        screenshotLogger.info("captureScrolling: \(count) pages → \(Int(cv.bounds.width))x\(Int(turnBottom - turnTop)) drawnEnd=\(Int(covered))/turnBottom=\(Int(turnBottom))")
        log.info("[Stage4-PageLoop] \(ms()) END pages=\(count) slices=\(pages.count) drawnEnd=\(f(covered)) turnBottom=\(f(turnBottom)) coverageGap=\(f(turnBottom - covered))")
        for (i, page) in pages.enumerated() {
            log.info("[Stage4-PageLoop] \(ms()) slice[\(i)] contentStart=\(f(page.start)) contentEnd=\(f(page.end)) viewportContentY=\(f(page.viewportY)) snap=\(String(format: "%.0fx%.0f", page.snapshot.size.width, page.snapshot.size.height))")
        }
        if let firstPage = pages.first {
            log.info("[Stage4-PageLoop] \(ms()) TOP-GAP=\(f(firstPage.start - turnTop)) (first slice content start minus turnTopY; positive = top of turn missing from canvas)")
        }
        return pages
    }

    /// Blit each page's covered range into a standard-range, opaque canvas
    /// (wide-color 16bpc PNGs paste as black or white in other apps).
    private func composite(_ pages: [Page], width: CGFloat, turnTop: CGFloat, turnHeight: CGFloat, scale: CGFloat,
                           background: UIColor, log: AppLogger, ms: () -> String) -> UIImage {
        func f(_ v: CGFloat) -> String { String(format: "%.1f", v) }
        let size = CGSize(width: width, height: turnHeight)
        log.info("[Stage5-Composite] \(ms()) BEGIN finalCanvas=\(String(format: "%.0fx%.0f", size.width, size.height)) sliceCount=\(pages.count)")
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            background.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            for (i, page) in pages.enumerated() {
                let height = page.end - page.start
                guard height > 0, let cg = page.snapshot.cgImage else {
                    log.info("[Stage5-Composite] \(ms()) slice[\(i)] SKIP sliceH=\(f(height)) hasCG=\(page.snapshot.cgImage != nil)")
                    continue
                }
                let inViewport = page.start - page.viewportY
                let source = CGRect(x: 0, y: inViewport * scale, width: width * scale, height: height * scale)
                let destinationY = page.start - turnTop
                let rect = String(format: "%.0fx%.0f@%.0f,%.0f", source.width, source.height, source.minX, source.minY)
                if let cropped = cg.cropping(to: source) {
                    UIImage(cgImage: cropped, scale: scale, orientation: .up)
                        .draw(in: CGRect(x: 0, y: destinationY, width: width, height: height))
                    log.info("[Stage5-Composite] \(ms()) slice[\(i)] BLIT viewportYStart=\(f(inViewport)) srcPx=\(rect) dstY=\(f(destinationY)) dstH=\(f(height))")
                } else {
                    log.info("[Stage5-Composite] \(ms()) slice[\(i)] CROP FAILED srcPx=\(rect) cgSize=\(cg.width)x\(cg.height)")
                }
            }
        }
        log.info("[Stage5-Composite] \(ms()) END image=\(String(format: "%.0fx%.0f", image.size.width, image.size.height)) scale=\(image.scale)")
        return image
    }

    private struct Pixel { let r, g, b, a: UInt8; let bpp, width, height: Int }

    /// One pixel's bytes, for the [DEBUG] colour traces.
    private static func samplePixel(_ image: CGImage?, x: Int, y: Int) -> Pixel? {
        guard let image, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
              y < image.height, x < image.width else { return nil }
        let bpp = image.bitsPerPixel / 8
        let at = y * image.bytesPerRow + x * bpp
        return Pixel(r: bytes[at], g: bytes[at + 1], b: bytes[at + 2], a: bpp >= 4 ? bytes[at + 3] : 255,
                     bpp: bpp, width: image.width, height: image.height)
    }
}
