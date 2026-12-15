import UIKit

/// One text block of a chat reply.
///
/// Written from `docs/cleanroom/ios/chat-markdown-textview.md`; the rule ids in the comments (K, V, L, H, B, S)
/// are that document's. The class is split by area:
///
/// - this file: construction, the layout pass, window and appearance changes, the render signal;
/// - `+Hosting`: the views that sit over attachment characters;
/// - `+HeightReport`: telling the message list that the height changed;
/// - `+QuoteBars`: the bars beside quoted text;
/// - `+Selection`: selection, gestures, the edit menu and copying.
///
/// Positions the layout manager reports are in container coordinates. The container sits four points below
/// the view's top edge, yet those positions are used as view coordinates as they are, except where a rule
/// adds the inset itself. That offset is part of the documented picture.
final class SelectableMarkdownTextView: UITextView, UIGestureRecognizerDelegate {
    // MARK: What other code reads and writes

    var attachmentViewMap: [ObjectIdentifier: UIView] = [:]
    var attachmentViews: [UIView] = []
    var hasScheduledRecoveryForCurrentContent = false
    var rawMarkdown: String = ""
    var lastComputedHeight: CGFloat = 0
    var onTapBlank: ((CGPoint) -> Void)?
    var onCopyScreenshot: (() -> Void)?
    var onReadAloud: (() -> Void)?
    var onSpeakText: ((String) -> Void)?

    // MARK: Working state, one value per area

    var hosting = HostingState()
    var heightReport = HeightReportState()
    var selectionMemo = SelectionMemo()
    /// The line width the last width change (L4) was handled for.
    var handledLineWidth: CGFloat = 0

    /// The recogniser list owns both.
    weak var codeTapRecogniser: UITapGestureRecognizer?
    weak var fingerTracker: UILongPressGestureRecognizer?

    // MARK: Construction (K1–K5)

    init() {
        let storage = NSTextStorage()
        let manager = SenkoLayoutManager()
        let container = NSTextContainer(size: .zero)
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        super.init(frame: .zero, textContainer: container)

        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        container.lineBreakMode = .byWordWrapping
        textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        contentInset = .zero

        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        textDragInteraction?.isEnabled = false
        linkTextAttributes = [
            .foregroundColor: SelectableMarkdownTheme().linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleInlineCodeTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
        codeTapRecogniser = tap

        // Watches the finger without ever taking the touch away from anything.
        let tracker = UILongPressGestureRecognizer(target: self, action: #selector(handleSelectionDragTrack(_:)))
        tracker.delegate = self
        tracker.minimumPressDuration = 0
        tracker.cancelsTouchesInView = false
        tracker.delaysTouchesBegan = false
        tracker.delaysTouchesEnded = false
        addGestureRecognizer(tracker)
        fingerTracker = tracker
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SelectableMarkdownTextView is only created in code")
    }

    // MARK: Surroundings, looked up at every use

    /// The message list this view is shown in.
    var enclosingList: NoAnimationCollectionView? {
        var ancestor = superview
        while let current = ancestor {
            if let list = current as? NoAnimationCollectionView { return list }
            ancestor = current.superview
        }
        return nil
    }

    /// The list row this view is shown in.
    var enclosingRow: UICollectionViewCell? {
        var ancestor = superview
        while let current = ancestor {
            if let row = current as? UICollectionViewCell { return row }
            ancestor = current.superview
        }
        return nil
    }

    var wrapperCoordinator: SelectableMarkdownView.Coordinator? {
        delegate as? SelectableMarkdownView.Coordinator
    }

    var wholeText: NSRange { NSRange(location: 0, length: textStorage.length) }

    var viewAddress: String { String(format: "%p", self) }

    /// The container keeps a large finite number of this; the comparison therefore holds on every call.
    func makeContainerHeightUnlimited() {
        if textContainer.size.height < CGFloat.greatestFiniteMagnitude {
            textContainer.size.height = CGFloat.greatestFiniteMagnitude
        }
    }

    // MARK: Recovery (K6, K7)

    func resetAttachmentRecoveryState() {
        hasScheduledRecoveryForCurrentContent = false
    }

    var needsAttachmentRecovery: Bool {
        let expected = attachmentRuns().count
        guard expected > 0 else { return false }
        if attachmentViews.count != expected { return true }
        return attachmentViews.contains { $0.superview !== self }
    }

    // MARK: Render signal (K9)

    func asyncAttachmentRenderSignal() -> Int {
        guard textStorage.length > 0 else { return 0 }
        var total: CGFloat = 0
        for run in attachmentRuns() {
            switch run.attachment {
            case let formula as MathAttachment: total += formula.renderedSize.height
            case let picture as ImageAttachment: total += picture.loadedImage?.size.height ?? 0
            case let video as VideoAttachment: total += video.thumbnail?.size.height ?? 0
            default: break
            }
        }
        return Int(total.rounded(.toNearestOrAwayFromZero))
    }

    // MARK: Light and dark (K8)

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        // A formula's picture has one appearance's text colour baked in.
        var formulas = 0
        for run in attachmentRuns() {
            guard let formula = run.attachment as? MathAttachment else { continue }
            formula.invalidateRenderForInterfaceStyleChange()
            formulas += 1
        }
        guard formulas > 0 else { return }
        SelectableMarkdownTextViewLog.formulas.info("appearance changed, rendering \(formulas) formulas again")
        requestFormulaRefresh()
    }

    // MARK: Window (V12)

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            // Off screen: let go of the drawn bitmaps.
            layer.contents = nil
            for hosted in attachmentViews { hosted.layer.contents = nil }
            return
        }
        if hosting.refreshOwed {
            hosting.refreshOwed = false
            DispatchQueue.main.async { [weak self] in self?.refreshAttachmentViews() }
        }
        if heightReport.correctionOwed {
            DispatchQueue.main.async { [weak self] in self?.consumeDeferredCorrectionIfNeeded() }
        }
    }

    // MARK: The layout pass (L)

    override func layoutSubviews() {
        let started = CACurrentMediaTime()
        defer { noteLayoutDuration(since: started) }

        super.layoutSubviews()

        if !isScrollEnabled, contentOffset != .zero { contentOffset = .zero }
        makeContainerHeightUnlimited()

        let lineWidth = textContainer.size.width
        if lineWidth > 0, abs(lineWidth - handledLineWidth) > 0.5 {
            handledLineWidth = lineWidth
            lineWidthDidChange()
            return
        }
        putHostedViewsOnTheirBoxes()
    }

    /// L4.
    private func lineWidthDidChange() {
        wrapperCoordinator?.cachedSizes = [:]
        heightReport.measured = nil

        let runs = attachmentRuns()
        let tables = runs.filter { $0.attachment is TableAttachment }
        for run in tables { (run.attachment as? TableAttachment)?.invalidateCachedLayoutForWidthChange() }
        for run in tables { layoutManager.invalidateLayout(forCharacterRange: run.range, actualCharacterRange: nil) }

        if !attachmentViews.isEmpty {
            refreshAttachmentViews()
        } else if !runs.isEmpty {
            updateAttachmentViews()
            invalidateIntrinsicContentSize()
            invalidateCellSizeIfNeeded()
        } else {
            invalidateIntrinsicContentSize()
            invalidateCellSizeIfNeeded()
        }
    }

    /// L5: text may have moved under the views since the last pass. Nothing is built, replaced or resized.
    private func putHostedViewsOnTheirBoxes() {
        guard !attachmentViews.isEmpty else { return }
        for run in attachmentRuns() {
            guard let hosted = attachmentViewMap[ObjectIdentifier(run.attachment)] else { continue }
            let spot = placement(of: run)
            // A zero box is not trusted to move a view that already sits somewhere.
            guard spot.box.origin != .zero || hosted.frame.origin == .zero else { continue }
            if hosted.frame.origin != spot.origin { hosted.frame.origin = spot.origin }
        }
        #if DEBUG
        let message = wrapperCoordinator?.renderer.messageId.map { String($0.uuidString.prefix(8)) }
        MarkdownSnapshotCollector.captureIfEnabled(
            textView: self, phase: "afterLayoutSubviews", messageId: message, isMeasureView: false)
        MessageListSnapshotCollector.captureIfEnabled(
            from: self, trigger: "mtv.layoutSubviews", triggerDetail: viewAddress)
        #endif
    }

    private func noteLayoutDuration(since started: CFTimeInterval) {
        let milliseconds = (CACurrentMediaTime() - started) * 1000
        guard milliseconds >= 50 else { return }
        let size = "\(Int(bounds.width))x\(Int(bounds.height))"
        LoggingManager.shared.writeRawLine(
            category: "MarkdownLayout", level: "WARN",
            message: "slow layout pass \(Int(milliseconds)) ms view=\(viewAddress) length=\(textStorage.length) bounds=\(size)")
        LoggingManager.shared.flush()
    }
}

// MARK: - Attachment runs

extension SelectableMarkdownTextView {
    /// One stretch of text carrying an attachment, as the storage reports it.
    struct AttachmentRun {
        let range: NSRange
        let attachment: NSTextAttachment
    }

    /// The attachment runs of the whole text, in text order.
    func attachmentRuns() -> [AttachmentRun] {
        var runs: [AttachmentRun] = []
        textStorage.enumerateAttribute(.attachment, in: wholeText, options: []) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            runs.append(AttachmentRun(range: range, attachment: attachment))
        }
        return runs
    }
}

// MARK: - Log categories

enum SelectableMarkdownTextViewLog {
    static let hosting = AppLogger(category: "AttachHotPath")
    static let hostingReentry = AppLogger(category: "AttachDebug")
    static let formulas = AppLogger(category: "MathSync")
    static let height = AppLogger(category: "CellSize")
    static let taps = AppLogger(category: "MarkdownTap")
}
