import UIKit

/// Height guesses for rows that have not been measured yet. None of these
/// touch an on-screen view; the real height always comes from the cell's own
/// self-sizing. Constants mirror the views they estimate (see each case).
@MainActor
enum MessageListHeightEstimator {

    // MARK: Row constants

    /// The assistant identity row ("Senko" + mark), measured at 28pt.
    static let headerHeight: CGFloat = 28
    /// Tool capsules (and read-image, which renders as one) have no wrapper padding.
    static let toolCapsuleHeight: CGFloat = 36
    /// A collapsed thinking pill: header + 2×10 padding + border, plus the
    /// block wrapper's 2×2 vertical padding.
    static let thinkingHeaderHeight: CGFloat = 40
    /// Footer seeds: a banner (error / resume / typing) versus the quiet row.
    static let prominentFooterHeight: CGFloat = 48
    static let quietFooterHeight: CGFloat = 4
    /// Fallback when a row's message or block cannot be resolved.
    static let unresolvedHeight: CGFloat = 44
    /// The withdraw control's height. Beside a bubble it adds nothing; with
    /// no text it is the row's only line under the tiles.
    static let withdrawColumnHeight: CGFloat = 40

    // MARK: Per-row estimate

    /// The coarse estimate for any row. Messages are found by a linear search
    /// of `messages`, as prefetch and cell configuration pass arrays, not a
    /// lookup table.
    static func estimate(_ item: MessageListItem, in messages: [ChatMessage], width: CGFloat) -> CGFloat {
        let fontSize = FontSettings.shared.scaledMessage(16)
        let lineHeight = fontSize * 1.4
        switch item {
        case .assistantHeader:
            return headerHeight
        case .assistantFooter:
            return quietFooterHeight
        case .wholeMessage(let id):
            guard let message = messages.first(where: { $0.id == id }) else { return unresolvedHeight }
            return wholeMessageEstimate(message, width: width)
        case .assistantBlock(let mid, let bid):
            guard let message = messages.first(where: { $0.id == mid }),
                  let block = message.blocks.first(where: { $0.id == bid }) else { return unresolvedHeight }
            return blockEstimate(block, width: width, fontSize: fontSize, lineHeight: lineHeight)
        }
    }

    private static func wholeMessageEstimate(_ message: ChatMessage, width: CGFloat) -> CGFloat {
        switch message.role {
        case .compactDivider: return 44
        case .systemInfo: return 36
        case .assistant: return 200
        case .user:
            // The same measurement as the precalc path, so an offscreen bubble
            // never lays out a line short (SwiftUI would truncate it).
            var scratch: [String: CGFloat] = [:]
            if let h = userBubbleHeight(message, width: width, cache: &scratch) { return h }
            // Attachment-only: tiles plus the empty-bubble allowance.
            let tiles = UserAttachmentTileMetrics.blockHeight(count: attachmentCount(message),
                                                             availableWidth: width - 32 - 60)
            return tiles + 44
        }
    }

    private static func blockEstimate(_ block: AssistantBlock, width: CGFloat,
                                      fontSize: CGFloat, lineHeight: CGFloat) -> CGFloat {
        switch block.kind {
        case .text:
            if block.isBlankText { return 0 }
            if let rendered = block.cachedAttributedString {
                // CoreText is linear in length (TextKit 1 boundingRect is not);
                // +12 = text view insets (8) + wrapper vertical padding (4).
                let textWidth = max(width - 32, 100)
                return SelectableMarkdownView.ctFramesetterHeight(for: rendered, width: textWidth) + 12
            }
            return markdownHeight(block.content, width: width, scale: fontSize, lineHeight: lineHeight)
        case .thinking:
            return thinkingHeight(block, width: width)
        case .info:
            return infoHeight(block.content)
        default:
            return toolCapsuleHeight
        }
    }

    /// Collapsed: the pill. Expanded: the pill plus its scrolling content
    /// (13pt text, 3pt line spacing, ~7pt per glyph, capped at 300pt).
    static func thinkingHeight(_ block: AssistantBlock, width: CGFloat) -> CGFloat {
        guard block.isThinkingExpanded, !block.content.isEmpty else { return thinkingHeaderHeight }
        let innerWidth = max(width - 24, 100)
        let lineHeight: CGFloat = 13 * 1.4 + 3
        let glyphsPerLine = max(1, innerWidth / 7)
        var textHeight: CGFloat = 0
        for line in block.content.split(separator: "\n", omittingEmptySubsequences: false) {
            textHeight += max(1, ceil(CGFloat(line.count) / glyphsPerLine)) * lineHeight
        }
        return thinkingHeaderHeight + min(textHeight + 10, 300)
    }

    /// Info rows: 20pt chrome plus 16pt per line.
    static func infoHeight(_ content: String) -> CGFloat {
        CGFloat(20 + max(1, content.components(separatedBy: "\n").count) * 16)
    }

    // MARK: Markdown heuristic

    /// A character-count guess at rendered markdown height for text that has
    /// no rendered attributed string yet (mid-stream). Recognises fenced code,
    /// tables, rules, images and display math. Empty text renders nothing.
    static func markdownHeight(_ content: String, width: CGFloat, scale: CGFloat, lineHeight: CGFloat) -> CGFloat {
        guard !content.isEmpty else { return 0 }
        let textWidth = max(width - 80, 100)
        let charsPerLine = textWidth / (scale * 0.5)
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        func trimmed(_ i: Int) -> String { lines[i].trimmingCharacters(in: .whitespaces) }
        func isTableRow(_ s: String) -> Bool { s.hasPrefix("|") && s.contains("|") }

        var height: CGFloat = 4
        var i = 0
        while i < lines.count {
            let line = trimmed(i)
            if line.hasPrefix("```") {
                // Fence through the closing fence (or the end); at least one line.
                var body = 0
                i += 1
                while i < lines.count {
                    if trimmed(i).hasPrefix("```") { i += 1; break }
                    body += 1
                    i += 1
                }
                height += 32 + CGFloat(max(body, 1)) * 18 + 24
            } else if isTableRow(line) {
                var rows = 0
                while i < lines.count, isTableRow(trimmed(i)) {
                    if !trimmed(i).contains("---") { rows += 1 }
                    i += 1
                }
                height += CGFloat(max(rows, 1)) * 36 + 16
            } else if line == "---" || line == "***" || line == "___" {
                height += 16
                i += 1
            } else if line.hasPrefix("![") && line.contains("](") {
                height += imageLineHeight(line, containerWidth: textWidth)
                i += 1
            } else if line == "$$" {
                i += 1
                while i < lines.count, trimmed(i) != "$$" { i += 1 }
                i += 1
                height += 80
            } else {
                height += line.isEmpty
                    ? lineHeight * 0.5
                    : max(1, ceil(CGFloat(line.count) / charsPerLine)) * lineHeight
                i += 1
            }
        }
        // At least one line, plus the bubble's 2×2 vertical padding.
        return max(height, lineHeight + 4) + 4
    }

    /// An image line's height from the decoded-image cache (capped at 400pt
    /// wide and half the window high, +6), or a 200pt placeholder.
    static func imageLineHeight(_ line: String, containerWidth: CGFloat) -> CGFloat {
        guard let open = line.range(of: "]("),
              let close = line.range(of: ")", range: open.upperBound..<line.endIndex) else { return 200 }
        let source = String(line[open.upperBound..<close.lowerBound])
        // A local file's picture is kept under the chat's own key, as the attachment stores it.
        let key = URL(string: source)?.isFileURL == true ? senkoMediaCacheKey(for: source, sessionID: nil) : source
        guard let image = NativeMediaImageCache.shared.image(for: key) else { return 200 }
        let shownWidth = min(min(containerWidth, image.size.width), 400)
        let aspect = image.size.height / max(image.size.width, 1)
        return min(shownWidth * aspect, WindowMetrics.bounds().height / 2) + 6
    }

    // MARK: User bubbles

    /// The text a user bubble shows: the attached-files block is stripped.
    static func bubbleText(_ content: String) -> String {
        guard let start = content.range(of: "<user-attached-files>") else { return content }
        let end = content.range(of: "</user-attached-files>")?.upperBound ?? content.endIndex
        return String(content[content.startIndex..<start.lowerBound] + content[end...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func attachmentCount(_ message: ChatMessage) -> Int {
        message.attachments.isEmpty ? message.inputAttachments.count : message.attachments.count
    }

    /// A user bubble's height with the renderer's own geometry (ChatMessageRow
    /// userRow): 16.5pt text in a bubble padded 14×10, a 60pt leading spacer,
    /// 16pt row padding, a 28pt withdraw button while queued, the attachment
    /// tiles above, and a constant 7pt of row chrome. A queued message with
    /// no text keeps its withdraw line under the tiles. Nil for an empty
    /// bubble without attachments. `cache` is keyed by everything that changes the
    /// result, including the usable width (so queued and sent never share).
    static func userBubbleHeight(_ message: ChatMessage, width: CGFloat, cache: inout [String: CGFloat]) -> CGFloat? {
        let text = bubbleText(message.content)
        let attachments = attachmentCount(message)
        let fontSize = FontSettings.shared.scaledMessage(16.5)
        let withdrawWidth: CGFloat = message.isQueued ? 22 + 6 : 0
        let textWidth = max(width - 32 - 60 - 28 - withdrawWidth, 80)
        let tiles = UserAttachmentTileMetrics.blockHeight(count: attachments, availableWidth: width - 32 - 60)
        guard !text.isEmpty else {
            if message.isQueued { return tiles + withdrawColumnHeight + 8 }
            return attachments > 0 ? tiles : nil
        }

        let key = "\(text.count)|\(Int(textWidth))|\(Int(fontSize))|\(attachments)|\(text.hashValue)"
        if let hit = cache[key] { return hit }
        // style: exception (Chat content: message text measured as drawn)
        let attributed = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: fontSize)])
        let bounds = attributed.boundingRect(with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let textHeight = ceil(bounds.height)
        let rowChrome: CGFloat = 7
        let total = textHeight + 20 + rowChrome + tiles + 1
        cache[key] = total
        #if DEBUG
        AppLogger(category: "BottomGapDiag").info(
            "[BottomGapDiag][user-bubble-estimate] chars=\(text.count) "
            + "textH=\(String(format: "%.1f", textHeight)) attachH=\(String(format: "%.1f", tiles)) "
            + "total=\(String(format: "%.1f", total)) "
            + "w=\(String(format: "%.0f", textWidth))")
        #endif
        return total
    }

    // MARK: Rendered text

    /// Height of a rendered markdown block measured with the same text view
    /// the cell hosts (so it matches by construction), including the view's
    /// 4+4 insets. Past 8,000 characters the text view's near-quadratic
    /// sizing is avoided with a plain layout-manager pass (+8 for the insets).
    /// Main thread only.
    static func renderedTextHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        guard text.length <= 8000 else {
            let storage = NSTextStorage(attributedString: text)
            let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            let manager = NSLayoutManager()
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            manager.ensureLayout(for: container)
            return ceil(manager.usedRect(for: container).height) + 8
        }
        measuringView.attributedText = text
        return ceil(measuringView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    private static let measuringView = SelectableMarkdownTextView()
}

/// Seeds the layout with a height for each not-yet-measured row when a
/// snapshot is applied. Owns the per-session measurement caches.
@MainActor
final class MessageListHeightSeeder {
    /// Rendered-text heights by attributed-string identity.
    private var renderedHeights: [ObjectIdentifier: CGFloat] = [:]
    /// User-bubble heights by content/width/font key.
    private var bubbleHeights: [String: CGFloat] = [:]

    enum Seed: Equatable {
        /// An exact-ish measurement (rendered text, user bubble, or a height
        /// memoized from an earlier real measure).
        case precalc(CGFloat)
        /// A coarse guess.
        case estimate(CGFloat)
        /// Nothing to seed (the row could not be resolved).
        case none
    }

    func reset() {
        renderedHeights.removeAll()
        bubbleHeights.removeAll()
    }

    /// The seed for one row. `width` is the collection view's width;
    /// `contentWidth` the column cap (0 = none).
    func seed(for item: MessageListItem, in transcript: MessageListTranscript, width: CGFloat,
              contentWidth: CGFloat, footerIsProminent: Bool) -> Seed {
        let E = MessageListHeightEstimator.self
        switch item {
        case .assistantHeader:
            return .estimate(E.headerHeight)
        case .assistantFooter:
            return .estimate(footerIsProminent ? E.prominentFooterHeight : E.quietFooterHeight)
        case .assistantBlock(let mid, let bid):
            guard let block = transcript.block(bid, of: mid) else { return .none }
            switch block.kind {
            case .text:
                if block.isBlankText { return .estimate(0) }
                if let rendered = block.cachedAttributedString {
                    let key = ObjectIdentifier(rendered)
                    let height = renderedHeights[key] ?? E.renderedTextHeight(rendered, width: max(width - 32, 100))
                    renderedHeights[key] = height
                    // + the SwiftUI wrapper's 2×2 vertical padding.
                    return .precalc(height + 4)
                }
                return .estimate(E.estimate(item, in: transcript.messages, width: width))
            case .thinking:
                return .estimate(E.estimate(item, in: transcript.messages, width: width))
            case .info:
                return .estimate(E.infoHeight(block.content))
            default:
                return .estimate(E.toolCapsuleHeight)
            }
        case .wholeMessage(let id):
            guard let message = transcript.messages.first(where: { $0.id == id }), message.role == .user else {
                return .estimate(E.estimate(item, in: transcript.messages, width: width))
            }
            // The bubble wraps inside the column cap, not the full width.
            let wrapWidth = contentWidth > 0 ? min(width, contentWidth) : width
            if let h = E.userBubbleHeight(message, width: wrapWidth, cache: &bubbleHeights) { return .precalc(h) }
            return .estimate(E.estimate(item, in: transcript.messages, width: width))
        }
    }
}
