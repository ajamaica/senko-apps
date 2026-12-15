import UIKit

extension NSAttributedString {
    var renderedMessageFontSize: CGFloat? {
        guard length > 0 else { return nil }
        return attribute(NSAttributedString.Key("Senko.messageFontSize"), at: 0, effectiveRange: nil) as? CGFloat
    }
}

@MainActor
func renderMarkdownBlocks(_ blocks: [BlockNode], sessionId: String? = nil) -> NSAttributedString {
    let renderer = MarkdownNSRenderer()
    renderer.sessionId = sessionId
    renderer.updateFontSize(FontSettings.shared.scaledMessage(16.5))
    return renderer.render(blocks: blocks)
}

@MainActor
final class MarkdownRenderSession {
    let renderer = MarkdownNSRenderer()

    func render(blocks: [BlockNode], messageId: UUID?, sessionId: String? = nil) -> NSAttributedString {
        renderer.messageId = messageId
        renderer.sessionId = sessionId
        renderer.updateFontSize(FontSettings.shared.scaledMessage(16.5))
        return renderer.render(blocks: blocks)
    }
}

/// Authored from the frozen native observations in markdown-renderer-independent.md.
/// Layout is assembled as paragraphs; mutable table objects belong to a single slot.
final class MarkdownNSRenderer {
    var messageId: UUID?
    var sessionId: String?
    var blockId: UUID?

    var imageAttachmentCache: [String: ImageAttachment] = [:]
    var videoAttachmentCache: [String: VideoAttachment] = [:]
    var audioAttachmentCache: [String: AudioAttachment] = [:]
    var richAttachmentCache: [String: HostedCardAttachment] = [:]
    var codeBlockAttachmentCache: [Int: CodeBlockAttachment] = [:]
    var codeBlockContentHashes: [Int: Int] = [:]
    var tableAttachmentCache: [Int: TableAttachment] = [:]
    var tableAttachmentLRU: [Int] = []
    var tableSlotCache: [String: TableAttachment] = [:]
    var tableAttachmentReverseKey: [ObjectIdentifier: Int] = [:]
    var mathAttachmentCache: [String: MathAttachment] = [:]

    var theme: SelectableMarkdownTheme { palette }
    private var palette: SelectableMarkdownTheme
    private var codeCursor = 0
    private var tableCursor = 0
    private var nextTableKey = 0
    private var tableInputs: [String: BlockNode] = [:]
    private let fontSizeKey = NSAttributedString.Key("Senko.messageFontSize")
    private let quoteDepthKey = NSAttributedString.Key("senkoBlockquoteDepth")

    init(baseFontSize: CGFloat? = nil) {
        palette = SelectableMarkdownTheme(baseFontSize: baseFontSize)
    }

    func updateFontSize(_ size: CGFloat) {
        guard size != palette.baseFontSize else { return }
        palette = SelectableMarkdownTheme(baseFontSize: size)
        imageAttachmentCache.removeAll()
        videoAttachmentCache.removeAll()
        audioAttachmentCache.removeAll()
        richAttachmentCache.removeAll()
        codeBlockAttachmentCache.removeAll()
        mathAttachmentCache.removeAll()
        tableAttachmentCache.removeAll()
        tableAttachmentLRU.removeAll()
        tableSlotCache.removeAll()
        tableAttachmentReverseKey.removeAll()
        tableInputs.removeAll()
    }

    private struct Paragraph {
        var text: NSMutableAttributedString
        var style: NSMutableParagraphStyle
        var top: CGFloat
        var bottom: CGFloat
        var cancelsPreviousMargin = false
    }

    private struct Position {
        var quote = 0
        var list = 0
        var inset: CGFloat { CGFloat(quote) * 13 + CGFloat(list) * 24 }
    }

    func render(blocks: [BlockNode]) -> NSAttributedString {
        codeCursor = 0
        tableCursor = 0
        let paragraphs = compose(blocks, at: Position())
        let output = NSMutableAttributedString(string: "")
        for (index, paragraph) in paragraphs.enumerated() {
            let style = paragraph.style.mutableCopy() as! NSMutableParagraphStyle
            let hasNext = index + 1 < paragraphs.count
            let gap = hasNext && !paragraphs[index + 1].cancelsPreviousMargin
                ? max(paragraph.bottom, paragraphs[index + 1].top) : 0
            style.paragraphSpacing = 0
            if paragraph.text.length == 0 {
                style.lineSpacing = 0
                style.maximumLineHeight = 0.01
                style.paragraphSpacing = 0
            }
            paragraph.text.addAttributes([.paragraphStyle: style.copy() as! NSParagraphStyle, fontSizeKey: palette.baseFontSize],
                                         range: NSRange(location: 0, length: paragraph.text.length))
            if paragraph.text.length > 0 {
                let last = (paragraph.text.string as NSString).paragraphRange(for: NSRange(location: paragraph.text.length - 1, length: 0))
                style.paragraphSpacing = gap
                paragraph.text.addAttribute(.paragraphStyle, value: style.copy() as! NSParagraphStyle, range: last)
            }
            output.append(paragraph.text)
            if hasNext {
                if let scalar = paragraph.text.string.unicodeScalars.last,
                   [10, 13, 0x2029].contains(scalar.value) {
                    style.lineSpacing = 0
                    style.maximumLineHeight = 0.01
                    style.paragraphSpacing = 0
                }
                output.append(NSAttributedString(string: "\n", attributes: [
                    // style: exception (Markdown and code: Markdown text fonts)
                    .font: UIFont.systemFont(ofSize: 0.01), .paragraphStyle: style,
                    fontSizeKey: palette.baseFontSize,
                ]))
            }
        }
        // A paragraph with no strong character (numbers, emoji) continues the one before it, so it stays on an Arabic
        // reply's side; strong paragraphs keep the direction set above.
        output.alignParagraphsToContent(otherwise: AppDirection.current)
        return output
    }

    private func compose(_ blocks: [BlockNode], at position: Position) -> [Paragraph] {
        blocks.flatMap { compose($0, at: position) }
    }

    private func paragraph(_ text: NSMutableAttributedString, at position: Position,
                           top: CGFloat = 0, bottom: CGFloat = 12,
                           heading: Bool = false) -> Paragraph {
        let style = NSMutableParagraphStyle()
        let rightToLeft = TableAttachment.startsOnRight(text.string)
        style.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
        style.alignment = rightToLeft ? .right : .left
        style.firstLineHeadIndent = position.inset
        style.headIndent = position.inset
        let attachmentOnly = text.string.contains("\u{FFFC}") && text.string.unicodeScalars.allSatisfy {
            $0.value == 0xFFFC || $0.value == 0x2028
        }
        // style: exception (Markdown and code: rendered Markdown spacing and heading sizes follow the message's own base font size)
        style.lineSpacing = heading || attachmentOnly ? 0 : palette.baseFontSize * 0.25
        if attachmentOnly { style.firstLineHeadIndent = 0; style.headIndent = 0 }
        if position.quote > 0 {
            text.addAttributes([quoteDepthKey: position.quote, .foregroundColor: palette.secondaryLabelColor],
                               range: NSRange(location: 0, length: text.length))
        }
        return Paragraph(text: text, style: style, top: top, bottom: bottom)
    }

    private func compose(_ node: BlockNode, at position: Position) -> [Paragraph] {
        switch node {
        case .paragraph(let content):
            return [paragraph(inlines(content, attributes: textAttributes()), at: position)]
        case .heading(let level, let content):
            return [paragraph(inlines(content, attributes: textAttributes(font: palette.headingFont(level: level))),
                              at: position, top: palette.baseFontSize, bottom: palette.baseFontSize, heading: true)]
        case .htmlBlock(let content):
            return [paragraph(NSMutableAttributedString(string: content, attributes: textAttributes()),
                              at: position, top: 16, bottom: 16)]
        case .blockquote(let children):
            var nested = position
            nested.quote += 1
            let result = compose(children, at: nested)
            if result.isEmpty {
                var empty = paragraph(NSMutableAttributedString(string: ""), at: position, bottom: 0)
                empty.cancelsPreviousMargin = true
                return [empty]
            }
            return result
        case .bulletedList(let tight, let items):
            return list(items.map(\.children), tight: tight, position: position) { _ in
                let glyph = ["•", "◦", "▪"][position.list % 3]
                let marker = NSMutableAttributedString(string: glyph, attributes: [
                    // style: exception (Markdown and code: Markdown text fonts)
                    .font: UIFont.systemFont(ofSize: palette.baseFontSize * 1.25, weight: .bold),
                    // style: exception (Markdown and code: rendered Markdown spacing and heading sizes follow the message's own base font size)
                    .foregroundColor: palette.labelColor, .baselineOffset: -palette.baseFontSize * 0.05,
                ])
                marker.append(NSAttributedString(string: "  ", attributes: textAttributes()))
                return marker
            }
        case .numberedList(let tight, let start, let items):
            return list(items.map(\.children), tight: tight, position: position) { index in
                NSMutableAttributedString(string: "\(start + index). ", attributes: textAttributes())
            }
        case .taskList(let tight, let items):
            return list(items.map(\.children), tight: tight, position: position) { index in
                NSMutableAttributedString(string: items[index].isCompleted ? "☑ " : "☐ ", attributes: textAttributes())
            }
        case .codeBlock(let fenceInfo, let content):
            let object = fenced(content, info: fenceInfo, at: position)
            return [paragraph(attached(object), at: position, top: 6, bottom: 4)]
        case .mathBlock(let content):
            return [paragraph(attached(math(content, display: true)), at: position,
                              // style: exception (Markdown and code: rendered Markdown spacing and heading sizes follow the message's own base font size)
                              top: palette.baseFontSize * 0.25, bottom: palette.baseFontSize * 0.25)]
        case .thematicBreak:
            var rulePosition = position
            rulePosition.quote = 0
            var result = paragraph(attached(ThematicBreakAttachment(theme: palette)), at: rulePosition, top: 16, bottom: 16)
            if position.quote > 0 {
                result.text.addAttributes([quoteDepthKey: position.quote, .foregroundColor: palette.secondaryLabelColor],
                                          range: NSRange(location: 0, length: result.text.length))
            }
            return [result]
        case .table(let alignments, let rows):
            let object = table(node, alignments: alignments, rows: rows)
            // style: exception (Markdown and code: Markdown text fonts)
            let text = NSMutableAttributedString(string: "\u{2028}", attributes: [.font: UIFont.systemFont(ofSize: 0.01)])
            text.append(attached(object))
            // style: exception (Markdown and code: Markdown text fonts)
            text.append(NSAttributedString(string: "\u{2028}", attributes: [.font: UIFont.systemFont(ofSize: 0.01)]))
            // style: exception (Markdown and code: rendered Markdown spacing and heading sizes follow the message's own base font size)
            return [paragraph(text, at: position, top: palette.baseFontSize * 0.6, bottom: palette.baseFontSize * 0.6)]
        }
    }

    private func list(_ items: [[BlockNode]], tight: Bool, position: Position,
                      marker: (Int) -> NSMutableAttributedString) -> [Paragraph] {
        var result: [Paragraph] = []
        var nested = position
        nested.list += 1
        for (index, children) in items.enumerated() {
            var lines: [Paragraph] = []
            for child in children {
                var group = compose(child, at: nested)
                if !lines.isEmpty { lines[lines.count - 1].bottom = 0 }
                if !group.isEmpty { group[0].top = 0 }
                lines.append(contentsOf: group)
            }
            if lines.isEmpty { lines = [paragraph(NSMutableAttributedString(string: ""), at: nested)] }
            let prefix = marker(index)
            if position.quote > 0 {
                prefix.addAttributes([quoteDepthKey: position.quote, .foregroundColor: palette.secondaryLabelColor],
                                     range: NSRange(location: 0, length: prefix.length))
            }
            prefix.append(lines[0].text)
            lines[0].text = prefix
            lines[0].style.firstLineHeadIndent = position.inset
            lines[0].style.headIndent = nested.inset
            // style: exception (Markdown and code: rendered Markdown spacing and heading sizes follow the message's own base font size)
            lines[0].style.lineSpacing = palette.baseFontSize * 0.25
            lines[0].top = 0
            if let last = lines.indices.last {
                // style: exception (Markdown and code: rendered Markdown spacing and heading sizes follow the message's own base font size)
                lines[last].bottom = tight ? palette.baseFontSize * 0.25 : max(lines[last].bottom, 12)
            }
            result.append(contentsOf: lines)
        }
        if result.isEmpty { return [paragraph(NSMutableAttributedString(string: ""), at: position, top: 16, bottom: 16)] }
        result[0].top = 16
        result[result.count - 1].bottom = 16
        return result
    }

    private func textAttributes(font: UIFont? = nil) -> [NSAttributedString.Key: Any] {
        [.font: font ?? palette.baseFont, .foregroundColor: palette.labelColor]
    }

    private func attached(_ object: NSTextAttachment) -> NSMutableAttributedString {
        NSMutableAttributedString(string: "\u{FFFC}", attributes: [.attachment: object, .font: palette.baseFont])
    }

    private func inlines(_ nodes: [InlineNode], attributes: [NSAttributedString.Key: Any]) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: "")
        for node in nodes {
            switch node {
            case .text(let value), .html(let value):
                result.append(NSAttributedString(string: value, attributes: attributes))
            case .softBreak:
                result.append(NSAttributedString(string: " ", attributes: attributes))
            case .lineBreak:
                result.append(NSAttributedString(string: "\n", attributes: attributes))
            case .code(let value):
                var codeStyle = attributes
                codeStyle[.font] = palette.inlineCodeFont
                codeStyle[.foregroundColor] = palette.inlineCodeColor
                codeStyle[.backgroundColor] = palette.inlineCodeBackground
                codeStyle[NSAttributedString.Key("senkoInlineCodeBackground")] = true
                codeStyle[NSAttributedString.Key("senkoInlineCodeText")] = value
                result.append(NSAttributedString(string: "\u{200A}" + Self.breakableInlineCode(value) + "\u{200A}", attributes: codeStyle))
            case .strong(let children), .emphasis(let children):
                var next = attributes
                var font = attributes[.font] as? UIFont ?? palette.baseFont
                if case .strong = node {
                    let italic = font.fontDescriptor.symbolicTraits.contains(.traitItalic)
                    // style: exception (Markdown and code: Markdown text fonts)
                    font = UIFont.systemFont(ofSize: font.pointSize, weight: .bold)
                    if italic, let descriptor = font.fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]) {
                        font = UIFont(descriptor: descriptor, size: font.pointSize)
                    }
                }
                var traits = font.fontDescriptor.symbolicTraits
                if case .strong = node { traits.insert(.traitBold) } else { traits.insert(.traitItalic) }
                if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
                    next[.font] = UIFont(descriptor: descriptor, size: font.pointSize)
                }
                result.append(inlines(children, attributes: next))
            case .strikethrough(let children):
                var next = attributes
                next[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                result.append(inlines(children, attributes: next))
            case .link(let destination, let children):
                var next = attributes
                next[.underlineStyle] = NSUnderlineStyle.single.rawValue
                next[.foregroundColor] = palette.linkColor
                if !destination.isEmpty, let url = URL(string: destination) { next[.link] = url }
                result.append(inlines(children, attributes: next))
            case .inlineMath(let latex):
                result.append(attached(math(latex, display: false)))
            case .image(let source, _):
                result.append(attached(media(source)))
            }
        }
        return result
    }

    static func breakableInlineCode(_ code: String) -> String {
        guard code.count > 24 else { return code }
        return code.reduce(into: "") { result, character in
            result.append(character)
            if "/._-".contains(character) { result.append("\u{200B}") }
        }
    }

    private func math(_ latex: String, display: Bool) -> MathAttachment {
        let key = "\(display ? "D" : "I"):\(Int(palette.baseFontSize)):\(latex)"
        if let object = mathAttachmentCache[key] { return object }
        let object = MathAttachment(latex: latex, isBlock: display, theme: palette)
        mathAttachmentCache[key] = object
        return object
    }

    private func media(_ source: String) -> NSTextAttachment {
        let key = (sessionId ?? "-") + "\0" + source
        let suffix = URL(string: source)?.pathExtension.lowercased() ?? ""
        if ["mp4", "mov", "m4v", "webm", "avi", "mkv"].contains(suffix) {
            if let object = videoAttachmentCache[key] { return object }
            let object = VideoAttachment(source: source, theme: palette, sessionId: sessionId)
            videoAttachmentCache[key] = object
            return object
        }
        if ["mp3", "wav", "m4a", "aac", "ogg", "flac"].contains(suffix) {
            if let object = audioAttachmentCache[key] { return object }
            let object = AudioAttachment(source: source, theme: palette, sessionId: sessionId)
            audioAttachmentCache[key] = object
            return object
        }
        if let object = imageAttachmentCache[key] {
            object.messageId = messageId
            object.sessionId = sessionId
            return object
        }
        let object = ImageAttachment(source: source, theme: palette, messageId: messageId, sessionId: sessionId)
        imageAttachmentCache[key] = object
        return object
    }

    private func fenced(_ rawContent: String, info: String?, at position: Position) -> NSTextAttachment {
        let index = codeCursor
        codeCursor += 1
        let language = info?.split(separator: " ").first.map(String.init) ?? "text"
        let content = rawContent.trimmingCharacters(in: .newlines)
        let richKey = language.lowercased() + "\0" + (messageId?.uuidString ?? "-") + "\0" + content
        let context = RichBlockContext(messageId: messageId, sessionId: sessionId)
        if let object = richAttachmentCache[richKey] {
            object.context = context
            return object
        }
        if let object = RichBlockRegistry.attachment(language: language, body: content, context: context) {
            object.context = context
            richAttachmentCache[richKey] = object
            return object
        }
        var fingerprint = Hasher()
        fingerprint.combine(content)
        fingerprint.combine(language)
        let value = fingerprint.finalize()
        if let object = codeBlockAttachmentCache[index], codeBlockContentHashes[index] == value {
            return object
        }
        let object = CodeBlockAttachment(code: content, language: language, theme: palette,
                                         quoteDepth: position.quote, contentFingerprint: value)
        object.blockIndex = index
        codeBlockAttachmentCache[index] = object
        codeBlockContentHashes[index] = value
        return object
    }

    private func table(_ input: BlockNode, alignments: [RawTableColumnAlignment], rows: [RawTableRow]) -> TableAttachment {
        let slot = (messageId?.uuidString ?? "nil") + ":" + (blockId?.uuidString ?? "nil") + ":\(tableCursor)"
        tableCursor += 1
        let object: TableAttachment
        let key: Int
        if let existing = tableSlotCache[slot], let existingKey = tableAttachmentReverseKey[ObjectIdentifier(existing)] {
            object = existing
            key = existingKey
            if tableInputs[slot] != input { object.update(alignments: alignments, rows: rows) }
        } else {
            object = TableAttachment(alignments: alignments, rows: rows, theme: palette)
            key = nextTableKey
            nextTableKey += 1
            tableSlotCache[slot] = object
            tableAttachmentCache[key] = object
            tableAttachmentReverseKey[ObjectIdentifier(object)] = key
        }
        tableInputs[slot] = input
        tableAttachmentLRU.removeAll { $0 == key }
        tableAttachmentLRU.append(key)
        while tableAttachmentLRU.count > 64 {
            let oldest = tableAttachmentLRU.removeFirst()
            if let removed = tableAttachmentCache.removeValue(forKey: oldest) {
                tableAttachmentReverseKey.removeValue(forKey: ObjectIdentifier(removed))
                for obsolete in tableSlotCache.keys.filter({ tableSlotCache[$0] === removed }) {
                    tableSlotCache.removeValue(forKey: obsolete)
                    tableInputs.removeValue(forKey: obsolete)
                }
            }
        }
        return object
    }
}
