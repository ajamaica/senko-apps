import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// A parsed Markdown document: the node tree the Senko renderer (`Views/Chat/Markdown`) draws.
///
/// `init(_:)` repairs rich-block fences, lifts math out so cmark cannot mangle it, parses with
/// cmark-gfm and puts the math back as `mathBlock` / `inlineMath` nodes. The parse is
/// synchronous on the calling thread and shares no mutable state, so callers run it off the
/// main actor while streaming.
struct MarkdownContent: Hashable {
    let blocks: [BlockNode]

    init(blocks: [BlockNode]) {
        self.blocks = blocks
    }

    init(_ markdown: String) {
        let repaired = RichBlockFences.repair(markdown)
        let (cleaned, spans) = MarkdownMathExtractor.extract(from: repaired)
        let parsed = CMarkDocument.blocks(from: cleaned)
        blocks = spans.isEmpty ? parsed : MarkdownMathExtractor.restore(blocks: parsed, spans: spans)
    }
}

extension Array where Element == BlockNode {
    /// The blocks of `markdown`, parsed exactly as `MarkdownContent(markdown).blocks`.
    init(markdown: String) {
        self = MarkdownContent(markdown).blocks
    }
}

/// Bridges one cmark-gfm parse into `BlockNode` / `InlineNode`.
private enum CMarkDocument {
    /// Default options plus double-tilde strikethrough, so a single `~` never strikes through
    /// (prep's strict strikethrough stage relies on this).
    private static let options = CMARK_OPT_DEFAULT | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE

    private static let extensionNames: [String] = {
        cmark_gfm_core_extensions_ensure_registered()
        var names = ["autolink", "strikethrough", "tagfilter", "tasklist"]
        if #available(iOS 16, *) { names.append("table") }
        return names
    }()

    static func blocks(from markdown: String) -> [BlockNode] {
        guard let parser = cmark_parser_new(options) else { return [] }
        defer { cmark_parser_free(parser) }
        for name in extensionNames {
            if let ext = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, ext)
            }
        }
        markdown.utf8CString.withUnsafeBufferPointer { buffer in
            cmark_parser_feed(parser, buffer.baseAddress, buffer.count - 1)
        }
        guard let document = cmark_parser_finish(parser) else { return [] }
        defer { cmark_node_free(document) }
        return children(of: document).compactMap { block($0, depth: 0) }
    }

    /// Container nesting (blocks and inlines together) kept as a tree. Deeper content is
    /// flattened to plain text, so hostile input such as thousands of `>` or nested emphasis
    /// cannot overflow the stack of the off-main parse thread (512 KB) or of the renderer
    /// and math restore, which walk the same tree recursively.
    static let maxDepth = 48

    // MARK: Tree walking

    private static func children(of node: UnsafeMutablePointer<cmark_node>) -> [UnsafeMutablePointer<cmark_node>] {
        var result: [UnsafeMutablePointer<cmark_node>] = []
        var child = cmark_node_first_child(node)
        while let current = child {
            result.append(current)
            child = cmark_node_next(current)
        }
        return result
    }

    private static func typeName(_ node: UnsafeMutablePointer<cmark_node>) -> String {
        cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""
    }

    private static func literal(_ node: UnsafeMutablePointer<cmark_node>) -> String {
        cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
    }

    private static func url(_ node: UnsafeMutablePointer<cmark_node>) -> String {
        cmark_node_get_url(node).map { String(cString: $0) } ?? ""
    }

    // MARK: Blocks

    private static func block(_ node: UnsafeMutablePointer<cmark_node>, depth: Int) -> BlockNode? {
        if depth >= maxDepth {
            let text = plainText(of: node)
            return text.isEmpty ? nil : .paragraph(content: [.text(text)])
        }
        func blocks(in parent: UnsafeMutablePointer<cmark_node>) -> [BlockNode] {
            children(of: parent).compactMap { block($0, depth: depth + 1) }
        }
        switch cmark_node_get_type(node) {
        case CMARK_NODE_BLOCK_QUOTE:
            return .blockquote(children: blocks(in: node))
        case CMARK_NODE_LIST:
            return list(node, depth: depth)
        case CMARK_NODE_CODE_BLOCK:
            let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
            return .codeBlock(fenceInfo: info, content: literal(node))
        case CMARK_NODE_HTML_BLOCK:
            return .htmlBlock(content: literal(node))
        case CMARK_NODE_PARAGRAPH:
            return .paragraph(content: inlines(of: node, depth: depth + 1))
        case CMARK_NODE_HEADING:
            let level = min(6, max(1, Int(cmark_node_get_heading_level(node))))
            return .heading(level: level, content: inlines(of: node, depth: depth + 1))
        case CMARK_NODE_THEMATIC_BREAK:
            return .thematicBreak
        default:
            if typeName(node) == "table" { return table(node, depth: depth) }
            assertionFailure("Unhandled cmark block: \(typeName(node))")
            return nil
        }
    }

    private static func list(_ node: UnsafeMutablePointer<cmark_node>, depth: Int) -> BlockNode {
        // An item and its children are two levels below the list.
        func blocks(in item: UnsafeMutablePointer<cmark_node>) -> [BlockNode] {
            children(of: item).compactMap { block($0, depth: depth + 2) }
        }
        let items = children(of: node)
        let isTight = cmark_node_get_list_tight(node) != 0
        let isTaskList = items.contains { typeName($0) == "tasklist" }
        if isTaskList {
            return .taskList(isTight: isTight, items: items.map { item in
                let checked = typeName(item) == "tasklist" && cmark_gfm_extensions_get_tasklist_item_checked(item)
                return RawTaskListItem(isCompleted: checked, children: blocks(in: item))
            })
        }
        let listItems = items.map { RawListItem(children: blocks(in: $0)) }
        if cmark_node_get_list_type(node) == CMARK_ORDERED_LIST {
            return .numberedList(isTight: isTight, start: Int(cmark_node_get_list_start(node)), items: listItems)
        }
        return .bulletedList(isTight: isTight, items: listItems)
    }

    private static func table(_ node: UnsafeMutablePointer<cmark_node>, depth: Int) -> BlockNode {
        let columns = Int(cmark_gfm_extensions_get_table_columns(node))
        var alignments: [RawTableColumnAlignment] = []
        if let raw = cmark_gfm_extensions_get_table_alignments(node) {
            alignments = (0..<columns).map { column in
                switch raw[column] {
                case UInt8(ascii: "l"): .left
                case UInt8(ascii: "c"): .center
                case UInt8(ascii: "r"): .right
                default: .none
                }
            }
        }
        let rows = children(of: node).map { row in
            RawTableRow(cells: children(of: row).map { RawTableCell(content: inlines(of: $0, depth: depth + 3)) })
        }
        return .table(columnAlignments: alignments, rows: rows)
    }

    // MARK: Inlines

    private static func inlines(of node: UnsafeMutablePointer<cmark_node>, depth: Int) -> [InlineNode] {
        children(of: node).compactMap { inline($0, depth: depth) }
    }

    private static func inline(_ node: UnsafeMutablePointer<cmark_node>, depth: Int) -> InlineNode? {
        if depth >= maxDepth {
            let text = plainText(of: node)
            return text.isEmpty ? nil : .text(text)
        }
        func inlines(of parent: UnsafeMutablePointer<cmark_node>) -> [InlineNode] {
            Self.inlines(of: parent, depth: depth + 1)
        }
        switch cmark_node_get_type(node) {
        case CMARK_NODE_TEXT: return .text(literal(node))
        case CMARK_NODE_SOFTBREAK: return .softBreak
        case CMARK_NODE_LINEBREAK: return .lineBreak
        case CMARK_NODE_CODE: return .code(literal(node))
        case CMARK_NODE_HTML_INLINE: return .html(literal(node))
        case CMARK_NODE_EMPH: return .emphasis(children: inlines(of: node))
        case CMARK_NODE_STRONG: return .strong(children: inlines(of: node))
        case CMARK_NODE_LINK: return .link(destination: url(node), children: inlines(of: node))
        case CMARK_NODE_IMAGE: return .image(source: url(node), children: inlines(of: node))
        default:
            if typeName(node) == "strikethrough" { return .strikethrough(children: inlines(of: node)) }
            return nil
        }
    }

    // MARK: Depth limit

    /// The text of a subtree, gathered with cmark's iterator (no recursion): literals of text,
    /// code and HTML nodes, a space for each soft or hard break, a newline after each block.
    private static func plainText(of node: UnsafeMutablePointer<cmark_node>) -> String {
        guard let iterator = cmark_iter_new(node) else { return "" }
        defer { cmark_iter_free(iterator) }
        var out = ""
        while true {
            let event = cmark_iter_next(iterator)
            if event == CMARK_EVENT_DONE || event == CMARK_EVENT_NONE { break }
            guard let current = cmark_iter_get_node(iterator) else { continue }
            let type = cmark_node_get_type(current)
            if event == CMARK_EVENT_ENTER {
                switch type {
                case CMARK_NODE_TEXT, CMARK_NODE_CODE, CMARK_NODE_HTML_INLINE, CMARK_NODE_CODE_BLOCK, CMARK_NODE_HTML_BLOCK:
                    out += literal(current)
                case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK:
                    out += " "
                default:
                    break
                }
            } else if event == CMARK_EVENT_EXIT, type == CMARK_NODE_PARAGRAPH || type == CMARK_NODE_HEADING, current != node {
                out += "\n"
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
