import CoreText
import SwiftUI
import UIKit

/// The size `SelectableMarkdownView` gives SwiftUI: from a small cache shared with the text view, or by
/// measuring, without changing what is on screen.
///
/// Written from `docs/cleanroom/ios/chat-markdown-wrapper.md`; the Z numbers in comments are its rules.
extension SelectableMarkdownView {
    private static let sizingLog = AppLogger(category: "SelectableMarkdownSTF")

    /// The cache is for the few widths SwiftUI probes for one text.
    private static let cachedWidthsKept = 4
    /// Longer finalised text is measured by CoreText, which stays linear in the length.
    private static let longestTextForHiddenView = 8000

    // MARK: Z1

    /// The height CoreText suggests for `attrStr` in a column of `width`, rounded up. Attachments count as
    /// whatever their character measures.
    nonisolated static func ctFramesetterHeight(for attrStr: NSAttributedString, width: CGFloat) -> CGFloat {
        guard attrStr.length > 0, width > 0 else { return 0 }
        let setter = CTFramesetterCreateWithAttributedString(attrStr)
        let column = CGSize(width: width, height: .greatestFiniteMagnitude)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil, column, nil)
        return suggested.height.rounded(.up)
    }

    // MARK: Z2–Z9

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SelectableMarkdownTextView, context: Context) -> CGSize? {
        let coordinator = context.coordinator
        let width = proposal.width ?? WindowMetrics.bounds(of: uiView.window).width

        // Z3: sizing can come before the update, and a measuring render has to be at the size of now.
        let fontSize = messageFontSize
        if coordinator.sizingFontSizeChanged(to: fontSize) {
            coordinator.cachedSizes = [:]
        }
        coordinator.renderer.updateFontSize(fontSize)

        let markdownLength = markdown.utf16.count
        let shownLength = uiView.textStorage.length
        let key = Self.cacheKey(for: width)

        // Z4–Z6
        if coordinator.cachedSizeMarkdownCount == markdownLength {
            if let key, let known = coordinator.cachedSizes[key] {
                return CGSize(width: width, height: known)
            }
            if markdownLength == shownLength, let key,
               let near = Self.heightCachedNear(key, in: coordinator.cachedSizes) {
                Self.remember(near, under: key, in: coordinator)
                return CGSize(width: width, height: near)
            }
        } else {
            coordinator.cachedSizes = [:]
            coordinator.cachedSizeMarkdownCount = markdownLength
        }

        // Z7
        #if DEBUG
        let began = CACurrentMediaTime()
        #endif
        let measuresFreshRender = markdownLength != shownLength || fontSize != coordinator.lastFontSize
        let text: NSAttributedString
        if measuresFreshRender {
            text = usablePrebuiltString(at: fontSize) ?? renderMarkdown(with: coordinator.renderer, fontSize: fontSize)
        } else {
            text = uiView.textStorage
        }
        let holdsAttachments = Self.holdsAttachment(in: text)

        // Z8
        if !holdsAttachments, measuresFreshRender || text.length > 0 {
            let height: CGFloat
            if isFinalised, text.length <= Self.longestTextForHiddenView {
                let hidden = coordinator.measuringTextView()
                hidden.attributedText = text
                height = hidden.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
            } else {
                let insets = uiView.textContainerInset
                height = Self.ctFramesetterHeight(for: text, width: width) + insets.top + insets.bottom
            }
            if let key { Self.remember(height, under: key, in: coordinator) }
            coordinator.cachedSizeMarkdownCount = markdownLength
            if Self.width(width, isTheOwnWidthOf: uiView) { uiView.lastComputedHeight = height }
            #if DEBUG
            if !measuresFreshRender {
                Self.recordSTF(elapsedMs: (CACurrentMediaTime() - began) * 1000, msgId: messageId, attrLen: markdownLength)
            }
            #endif
            return CGSize(width: width, height: height)
        }

        // Z9
        let startedMeasuring = CACurrentMediaTime()
        let measuringView: SelectableMarkdownTextView
        if measuresFreshRender {
            let hidden = coordinator.measuringTextView()
            hidden.attributedText = text
            #if DEBUG
            MarkdownSnapshotCollector.captureIfEnabled(
                textView: hidden, phase: "afterMtv.setAttributedText",
                messageId: coordinator.renderer.messageId?.uuidString, isMeasureView: true)
            #endif
            measuringView = hidden
        } else {
            measuringView = uiView
        }

        // A probe at a width that is not the shown view's own must not change that view's line width.
        let container = measuringView.textContainer
        let isOwnWidth = Self.width(width, isTheOwnWidthOf: measuringView)
        if abs(width - container.size.width) > 0.5, measuresFreshRender || isOwnWidth {
            container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        }
        let height = measuringView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        if container.size.height < CGFloat.greatestFiniteMagnitude {
            container.size.height = CGFloat.greatestFiniteMagnitude
        }

        if isOwnWidth { uiView.lastComputedHeight = height }
        if let key { Self.remember(height, under: key, in: coordinator) }

        let milliseconds = (CACurrentMediaTime() - startedMeasuring) * 1000
        let measurements = coordinator.countTextSystemMeasurement()
        if milliseconds >= 50 || measurements % 100 == 0 {
            Self.sizingLog.info(
                "measured width=\(key ?? -1) markdownLength=\(markdownLength) ms=\(Int(milliseconds)) attachments=\(holdsAttachments) calls=\(measurements)")
        }
        if milliseconds >= 100, markdownLength >= 10_000 {
            Self.sizingLog.warning("slow measure of a long text markdownLength=\(markdownLength) ms=\(Int(milliseconds))")
        }
        #if DEBUG
        Self.recordSTF(elapsedMs: (CACurrentMediaTime() - began) * 1000, msgId: messageId, attrLen: markdownLength)
        MarkdownSnapshotCollector.captureIfEnabled(
            textView: measuringView, phase: measuresFreshRender ? "afterSizeThatFits.mtv" : "afterSizeThatFits.live",
            messageId: coordinator.renderer.messageId?.uuidString, isMeasureView: measuresFreshRender,
            sizeThatFitsResult: CGSize(width: width, height: height))
        #endif
        return CGSize(width: width, height: height)
    }

    // MARK: The cache

    /// The whole-number width a height is cached under. A width that is no number of points has no key.
    private static func cacheKey(for width: CGFloat) -> Int? {
        let rounded = width.rounded()
        guard rounded.isFinite, abs(rounded) < 1_000_000_000 else { return nil }
        return Int(rounded)
    }

    /// Z5: the height cached for the width nearest to `key`, two points away at most.
    private static func heightCachedNear(_ key: Int, in cache: [Int: CGFloat]) -> CGFloat? {
        for distance in 1...2 {
            if let below = cache[key - distance] { return below }
            if let above = cache[key + distance] { return above }
        }
        return nil
    }

    /// Stores a height; above the few widths kept, the width farthest from this one goes.
    private static func remember(_ height: CGFloat, under key: Int, in coordinator: Coordinator) {
        coordinator.cachedSizes[key] = height
        while coordinator.cachedSizes.count > cachedWidthsKept,
              let farthest = coordinator.cachedSizes.keys.max(by: { abs($0 - key) < abs($1 - key) }),
              farthest != key {
            coordinator.cachedSizes[farthest] = nil
        }
    }

    /// Whether a height measured at `width` is the height of `view` as it stands: the view has no width of
    /// its own yet, or `width` is that width.
    private static func width(_ width: CGFloat, isTheOwnWidthOf view: UIView) -> Bool {
        view.bounds.width <= 0 || abs(width - view.bounds.width) < 0.5
    }
}
