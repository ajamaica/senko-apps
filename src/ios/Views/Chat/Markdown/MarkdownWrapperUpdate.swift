import SwiftUI
import UIKit

/// One update of `SelectableMarkdownView`: deciding whether the text changed, rendering it, putting it into the
/// text view and asking the text view for attachment views and a height report.
///
/// Written from `docs/cleanroom/ios/chat-markdown-wrapper.md`; the U numbers in comments are its rules.
/// Everything here runs on the main thread, in the order the rules give.
extension SelectableMarkdownView {
    private static let hostingLog = AppLogger(category: "AttachHotPath")
    private static let streamLog = AppLogger(category: "StreamDiag")
    #if DEBUG
    private static let renderLog = AppLogger(category: "MarkdownRenderer")
    #endif

    func updateUIView(_ textView: SelectableMarkdownTextView, context: Context) {
        update(textView, coordinator: context.coordinator)
    }

    /// U1, also used when the text view is made.
    func handOverCallbacks(to textView: SelectableMarkdownTextView, coordinator: Coordinator) {
        coordinator.openURL = openURL
        coordinator.linksGate = chatLinksGated
        textView.onTapBlank = onTapBlank
        textView.onCopyScreenshot = onCopyScreenshot
        textView.onReadAloud = onReadAloud
        textView.onSpeakText = onSpeakText
    }

    /// The message font size, read from the wrapper's settings at every use.
    var messageFontSize: CGFloat { fontSettings.scaledMessage(16.5) }

    /// Finalised: the chat has handed over what it prepared when the reply stopped streaming.
    var isFinalised: Bool { cachedContent != nil || cachedAttributedString != nil }

    private func update(_ textView: SelectableMarkdownTextView, coordinator: Coordinator) {
        #if DEBUG
        let began = CACurrentMediaTime()
        #endif

        handOverCallbacks(to: textView, coordinator: coordinator)

        let fontSize = messageFontSize
        let fontSizeChanged = fontSize != coordinator.lastFontSize
        let textUnchanged = coordinator.markdownOfLastRender == markdown

        let renderer = coordinator.renderer
        if !renderer.imageAttachmentCache.isEmpty {
            Self.hostingLog.info(
                "update begins pictures=\(renderer.imageAttachmentCache.count) markdownLength=\(markdown.utf16.count) shownLength=\(textView.textStorage.length) fontChanged=\(fontSizeChanged)")
        }

        // U2
        let lineWidth = textView.textContainer.size.width
        let widthBefore = coordinator.lineWidthOfLastUpdate
        if lineWidth > 1, widthBefore > 1, abs(lineWidth - widthBefore) > 0.5, textUnchanged, !fontSizeChanged {
            adoptNewLineWidth(in: textView, coordinator: coordinator)
        }
        if lineWidth > 1 { coordinator.lineWidthOfLastUpdate = lineWidth }

        // U3
        if textUnchanged, !fontSizeChanged {
            scheduleRecoveryIfViewsAreMissing(in: textView)
            noteEmptyTextView(textView, stoppedAt: "unchanged")
            return
        }

        // U4
        let appState = UIApplication.shared.applicationState
        if appState == .background || (appState == .inactive && coordinator.secondsInactive >= 30) {
            let wrapper = self
            coordinator.postponedUpdate = { [weak textView] coordinator in
                guard let textView else { return }
                coordinator.contentOfLastRender = nil
                wrapper.update(textView, coordinator: coordinator)
            }
            return
        }

        // U5
        let markdownBefore = coordinator.markdownOfLastRender ?? ""
        coordinator.markdownOfLastRender = markdown

        if fontSizeChanged {
            renderer.updateFontSize(fontSize)
            coordinator.lastFontSize = fontSize
            coordinator.contentOfLastRender = nil
            coordinator.cachedSizes = [:]
            coordinator.cancelFade()
            textView.clearAllAttachmentViews()
        }

        let contentID = blockId ?? messageId
        let contentIDBefore = coordinator.contentIDOfLastRender
        coordinator.contentIDOfLastRender = contentID
        var isDifferentContent = false
        if let contentID, let contentIDBefore { isDifferentContent = contentID != contentIDBefore }

        if isDifferentContent {
            coordinator.cancelFade()
            textView.clearAllAttachmentViews()
            coordinator.contentOfLastRender = nil
        }

        // `hasPrefix` compares whole characters, not UTF-16 units, and the spec wants exactly that (U5, known
        // bug 11): a chunk that ended inside a character makes the next one a rewrite. Do not "fix" it.
        if !markdownBefore.isEmpty, !markdown.hasPrefix(markdownBefore), !isDifferentContent {
            coordinator.cancelFade()
            let id = contentID.map { String($0.uuidString.prefix(8)) } ?? "none"
            Self.hostingLog.info(
                "rewrite id=\(id) dropped pictures=\(renderer.imageAttachmentCache.count) videos=\(renderer.videoAttachmentCache.count) sounds=\(renderer.audioAttachmentCache.count) code=\(renderer.codeBlockAttachmentCache.count) formulas=\(renderer.mathAttachmentCache.count) oldLength=\(markdownBefore.utf16.count) newLength=\(markdown.utf16.count)")
            renderer.imageAttachmentCache.removeAll()
            renderer.videoAttachmentCache.removeAll()
            renderer.audioAttachmentCache.removeAll()
            renderer.codeBlockAttachmentCache.removeAll()
            renderer.codeBlockContentHashes.removeAll()
            renderer.mathAttachmentCache.removeAll()
            textView.clearAllAttachmentViews()
        }

        // U6
        let content: Coordinator.RenderedContent
        if let cachedContent {
            content = .blocks(cachedContent.blocks, fontSize: fontSize)
        } else {
            content = .markdown(markdown, fontSize: fontSize)
        }
        if content == coordinator.contentOfLastRender {
            if textView.textContainer.size.width > 1 { textView.updateAttachmentViews() }
            noteEmptyTextView(textView, stoppedAt: "same content")
            return
        }
        coordinator.contentOfLastRender = content
        #if DEBUG
        if isFinalised {
            Self.renderLog.info(
                "finalised render compared=\(cachedContent != nil ? "blocks" : "markdown") markdownLength=\(markdown.utf16.count) prebuilt=\(cachedAttributedString != nil) fontChanged=\(fontSizeChanged) differentContent=\(isDifferentContent)")
        }
        #endif

        // U8, U9
        let shown = textToShow(with: renderer, fontSize: fontSize, fontSizeChanged: fontSizeChanged)
        let pictures = lookAfterPictures(in: shown)
        if markdown.contains("![") {
            imgLogger.info("render pictures=\(pictures) markdownLength=\(markdown.utf16.count) textLength=\(shown.length)")
        }

        // U10
        let storage = textView.textStorage
        let lengthBefore = storage.length
        var appendedRange: NSRange?
        if lengthBefore > 0, shown.length > lengthBefore,
           (shown.string as NSString).compare(storage.string, options: .literal,
                                              range: NSRange(location: 0, length: lengthBefore)) == .orderedSame {
            appendedRange = NSRange(location: lengthBefore, length: shown.length - lengthBefore)
        }

        var appendedInPlace = false
        var attachmentAdded = false
        if let appendedRange, Self.attributesAtRunStartsMatch(of: shown, upTo: lengthBefore, in: storage) {
            let addition = shown.attributedSubstring(from: appendedRange)
            storage.beginEditing()
            storage.replaceCharacters(in: NSRange(location: lengthBefore, length: 0), with: addition)
            storage.endEditing()
            appendedInPlace = true
            attachmentAdded = Self.holdsAttachment(in: addition)
        } else {
            // UIKit leaves the caret at the end; a selection is not put back.
            textView.attributedText = shown
        }
        #if DEBUG
        StreamingHangLogger.shared.recordAssignedText(
            messageId: messageId, markdown: markdown, attrLen: shown.length,
            path: appendedInPlace ? "fast-append" : "full-assign")
        #endif

        // U11
        if let appendedRange {
            coordinator.fade(on: textView).scheduleAnimation(for: appendedRange, in: storage)
        }
        textView.rawMarkdown = markdown
        textView.resetAttachmentRecoveryState()
        let layoutManager = textView.layoutManager
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
            guard let table = value as? TableAttachment, table.needsLayoutInvalidation else { return }
            layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            table.needsLayoutInvalidation = false
        }

        // U12
        if appendedInPlace || !layOutTheTopAtOnce(of: textView) {
            textView.setNeedsLayout()
        }
        textView.invalidateIntrinsicContentSize()
        textView.setNeedsDisplay()
        textView.invalidateCellSizeIfNeeded()

        // U13
        if appendedInPlace, !attachmentAdded {
            // The views are where they were.
        } else if textView.textContainer.size.width > 1 {
            textView.updateAttachmentViews()
        } else {
            Self.refreshOnNextTurn(textView, thenCheckHeight: true)
        }

        // U14
        if textView.textContainer.size.height < CGFloat.greatestFiniteMagnitude {
            textView.textContainer.size.height = CGFloat.greatestFiniteMagnitude
        }
        #if DEBUG
        let milliseconds = (CACurrentMediaTime() - began) * 1000
        Self.recordUpdateUIView(elapsedMs: milliseconds, attrLen: textView.textStorage.length, msgId: messageId)
        if milliseconds >= 300 {
            let id = messageId.map { String($0.uuidString.prefix(8)) } ?? "none"
            Self.watchdogProbe.warning(
                "slow update \(Int(milliseconds)) ms textLength=\(textView.textStorage.length) markdownLength=\(markdown.utf16.count) message=\(id)")
        }
        MarkdownSnapshotCollector.captureIfEnabled(
            textView: textView, phase: "afterUpdateUIView", messageId: renderer.messageId?.uuidString, isMeasureView: false)
        #endif
    }

    // MARK: U2

    private func adoptNewLineWidth(in textView: SelectableMarkdownTextView, coordinator: Coordinator) {
        coordinator.cancelFade()
        let tableRuns = Self.attachmentRuns(in: textView.textStorage).filter { $0.attachment is TableAttachment }
        for run in tableRuns {
            (run.attachment as? TableAttachment)?.invalidateCachedLayoutForWidthChange()
        }
        for run in tableRuns {
            textView.layoutManager.invalidateLayout(forCharacterRange: run.range, actualCharacterRange: nil)
        }
        coordinator.cachedSizes = [:]
        textView.updateAttachmentViews()
        textView.invalidateIntrinsicContentSize()
        textView.setNeedsLayout()
        textView.invalidateCellSizeIfNeeded()
    }

    // MARK: U3

    /// Once per rendered content: the mark is only taken back by a render.
    private func scheduleRecoveryIfViewsAreMissing(in textView: SelectableMarkdownTextView) {
        guard textView.window != nil, textView.needsAttachmentRecovery,
              !textView.hasScheduledRecoveryForCurrentContent else { return }
        textView.hasScheduledRecoveryForCurrentContent = true
        Self.refreshOnNextTurn(textView, thenCheckHeight: false)
    }

    /// The next-turn refresh of U3 (no height check) and U13 (with one). Nothing happens when the text view
    /// is gone or out of its window by then.
    private static func refreshOnNextTurn(_ textView: SelectableMarkdownTextView, thenCheckHeight: Bool) {
        DispatchQueue.main.async { [weak textView] in
            guard let textView, textView.window != nil else { return }
            textView.updateAttachmentViews()
            textView.invalidateIntrinsicContentSize()
            textView.setNeedsDisplay()
            textView.setNeedsLayout()
            if thenCheckHeight { textView.invalidateCellSizeIfNeeded() }
        }
    }

    private func noteEmptyTextView(_ textView: SelectableMarkdownTextView, stoppedAt reason: String) {
        guard !markdown.isEmpty, textView.textStorage.length == 0 else { return }
        Self.streamLog.info(
            "update stopped (\(reason)) with nothing shown markdownLength=\(markdown.utf16.count) inWindow=\(textView.window != nil)")
    }

    // MARK: U8

    /// The string an update shows.
    private func textToShow(with renderer: MarkdownNSRenderer, fontSize: CGFloat, fontSizeChanged: Bool) -> NSAttributedString {
        if !fontSizeChanged, let prebuilt = usablePrebuiltString(at: fontSize) {
            return prebuilt
        }
        if let cachedContent {
            return render(cachedContent.blocks, with: renderer)
        }
        return renderMarkdown(with: renderer, fontSize: fontSize)
    }

    /// The prebuilt string when it was rendered at `fontSize` and holds no table, told which message and chat
    /// it is shown in. That changes the caller's object; its attachments are shown as they are.
    func usablePrebuiltString(at fontSize: CGFloat) -> NSAttributedString? {
        guard let prebuilt = cachedAttributedString,
              prebuilt.renderedMessageFontSize == fontSize,
              !Self.holdsAttachment(in: prebuilt, where: { $0 is TableAttachment })
        else { return nil }
        prebuilt.stampCardContext(messageId: messageId, sessionId: chatSessionId)
        return prebuilt
    }

    /// A render of the markdown itself: parsed whole when finalised; while streaming, an unfinished last
    /// table row is kept out of the parse and shown as plain text.
    func renderMarkdown(with renderer: MarkdownNSRenderer, fontSize: CGFloat) -> NSAttributedString {
        if isFinalised {
            return render(MarkdownContent(prepareMarkdownForRender(markdown)).blocks, with: renderer)
        }
        let parts = splitStreamingTableTail(markdown)
        let rendered = render(MarkdownContent(prepareMarkdownForRender(parts.prefix)).blocks, with: renderer)
        guard !parts.plainSuffix.isEmpty else { return rendered }
        let withTail = NSMutableAttributedString(attributedString: rendered)
        withTail.append(NSAttributedString(string: parts.plainSuffix, attributes: [
            // style: exception (Markdown and code: Markdown text)
            .font: UIFont.systemFont(ofSize: fontSize),
            // style: exception (Markdown and code: Markdown text)
            .foregroundColor: UIColor.label,
        ]))
        return withTail
    }

    private func render(_ blocks: [BlockNode], with renderer: MarkdownNSRenderer) -> NSAttributedString {
        renderer.messageId = messageId
        renderer.sessionId = chatSessionId
        renderer.blockId = blockId
        return autoreleasepool { renderer.render(blocks: blocks) }
    }

    // MARK: U9

    /// Tells every picture its message and drops a held picture whose file is no longer the one it was loaded
    /// from. Answers the number of picture runs.
    private func lookAfterPictures(in text: NSAttributedString) -> Int {
        var pictures = 0
        let messageId = messageId
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { value, _, _ in
            guard let picture = value as? ImageAttachment else { return }
            pictures += 1
            if let messageId { picture.messageId = messageId }
            guard let loadedUnder = picture.loadedFingerprint else { return }
            let key = senkoMediaCacheKey(for: picture.source, sessionID: picture.sessionId)
            guard loadedUnder != key else { return }
            imgLogger.info("held picture is out of date, dropping it source=\(ImageAttachment.shortSrc(picture.source))")
            picture.invalidateLoadedImage()
        }
        return pictures
    }

    // MARK: U10

    /// Whether the first `length` units of `text` carry what `storage` already shows. Each attribute run of
    /// `text` is compared with the storage at the run's first character only.
    private static func attributesAtRunStartsMatch(of text: NSAttributedString, upTo length: Int,
                                                   in storage: NSTextStorage) -> Bool {
        // TextKit records the font it replaced under this name where it substituted one.
        let fontBeforeSubstitution = NSAttributedString.Key("NSOriginalFont")
        var matches = true
        text.enumerateAttributes(in: NSRange(location: 0, length: length), options: []) { fresh, range, stop in
            let shown = storage.attributes(at: range.location, effectiveRange: nil)

            let freshFont = fresh[.font] as? UIFont
            let shownFont = shown[.font] as? UIFont
            let fontsAgree = freshFont == shownFont
                || (freshFont != nil && freshFont == shown[fontBeforeSubstitution] as? UIFont)

            var freshRest = fresh
            var shownRest = shown
            for key in [NSAttributedString.Key.font, fontBeforeSubstitution] {
                freshRest[key] = nil
                shownRest[key] = nil
            }
            if !fontsAgree || !(freshRest as NSDictionary).isEqual(to: shownRest) {
                matches = false
                stop.pointee = true
            }
        }
        return matches
    }

    // MARK: U12

    /// For finalised text in a view that has a width: lays out the part near the top now. False when that
    /// was not done and the caller has to ask for layout.
    private func layOutTheTopAtOnce(of textView: SelectableMarkdownTextView) -> Bool {
        let lineWidth = textView.textContainer.size.width
        guard isFinalised, lineWidth > 1 else { return false }
        let bounds = textView.bounds
        let depth = bounds.width > 1 && bounds.height > 1 ? bounds.height + 800 : 1200
        let top = CGRect(x: 0, y: 0, width: lineWidth, height: depth)
        let glyphs = textView.layoutManager.glyphRange(forBoundingRect: top, in: textView.textContainer)
        textView.layoutManager.ensureLayout(forGlyphRange: glyphs)
        return glyphs.length > 0
    }

    // MARK: Attachment runs

    /// Whether some attachment run of `text` holds an attachment `matches` accepts. Stops at the first.
    static func holdsAttachment(in text: NSAttributedString,
                                where matches: (NSTextAttachment) -> Bool = { _ in true }) -> Bool {
        var found = false
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { value, _, stop in
            guard let attachment = value as? NSTextAttachment, matches(attachment) else { return }
            found = true
            stop.pointee = true
        }
        return found
    }

    /// The attachment runs of a whole text, in text order. One object can be in several runs.
    static func attachmentRuns(in text: NSAttributedString) -> [(range: NSRange, attachment: NSTextAttachment)] {
        var runs: [(range: NSRange, attachment: NSTextAttachment)] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
            if let attachment = value as? NSTextAttachment { runs.append((range, attachment)) }
        }
        return runs
    }
}
