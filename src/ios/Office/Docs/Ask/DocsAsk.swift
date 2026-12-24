import Foundation

/// Ask Senko in Docs on the chat engine (phase 5 plan, Global Constraints "Tool"): the `senko_docs_edit` tool, its prompt
/// section, the context note's lines and the refusals, word for word src/shared/docs/agent-prompts.json (DocsAskTests
/// compares them; Android: office/docs/ask/DocsAsk.kt), and the tool call's arguments. Said to the model, so not
/// localized.
enum DocsAsk {
    static let toolName = "senko_docs_edit"

    static let tool = AgentToolDefinition(
        name: toolName,
        description: "Read or edit the document open in this editor. action is outline, read, edit or append.",
        parameters: [
            "action": AgentToolParam(type: .string, description: "outline, read, edit or append",
                                     enumValues: ["outline", "read", "edit", "append"]),
            "format": AgentToolParam(type: .string, description: "read: markdown (default) or blocks", enumValues: ["markdown", "blocks"]),
            "blocks": AgentToolParam(type: .string, description: "read: only these block ids, separated by commas"),
            "from": AgentToolParam(type: .string, description: "read: start at this block id (the next of a read that stopped early)"),
            "ops": AgentToolParam(type: .string,
                                  description: "edit: a JSON array of 1 to 200 ops such as {\"op\":\"replace\",\"id\":\"3-4d5e6f\",\"markdown\":\"New text\"}"),
            "markdown": AgentToolParam(type: .string, description: "append: Markdown to add after the last block"),
        ],
        required: ["action"], propertyOrdering: ["action", "format", "blocks", "from", "ops", "markdown"])

    /// The prompt section (spec §4.4 template + the editing guidance of `senko-docs --help` that the chat prompt doesn't
    /// carry); `{name}` is the document's name.
    static let promptTemplate = """
        You are inside the user's document '{name}'. Change it only with senko_docs_edit; never recreate it as a file or \
        describe edits instead of making them, unless the user asks for a file. Read before you edit.
        senko_docs_edit works on this document only:
        - outline: every body block's id, type, style, list and first 80 characters.
        - read: blocks as Markdown, each after its <!-- b:ID --> line (format blocks gives their JSON). blocks reads only \
        those ids. A read stops at 12,000 characters; when it does, next names the first block left out: read again with \
        from set to it.
        - edit: ops, a JSON array of 1 to 200 ops, applied all or nothing:
          {"op":"insert_after","id":"2-1a2b3c","markdown":"New paragraph"}   (id "start" = at the top)
          {"op":"replace","id":"3-4d5e6f","markdown":"## New heading"}
          {"op":"delete","id":"4-7a8b9c"}
          {"op":"set_style","id":"5-0d1e2f","style":"Heading2"}            (null removes the style)
          {"op":"set_run_props","id":"6-3a4b5c","props":{"bold":true,"color":"C00000","size":24}}   (size in half-points: 24 is 12 pt)
          {"op":"set_para_props","id":"6-3a4b5c","props":{"align":"center","space_before":12,"space_after":6,"line_spacing":1.15,"indent_left":36,"shading":"F5F5F5","border_bottom":"CBD5E1","border_left":"0F4761","keep_next":true}}
          {"op":"set_list","id":"6-3a4b5c","kind":"bullet|number|none","level":0,"restart":false}
          {"op":"set_table_props","id":"7-8a9b0c","props":{"columns":[180,288],"header_row":true,"header_shading":"1B365D","stripe_shading":"F8FAFC","borders":"all|horizontal|none"}}
        - append: markdown added after the last block.
        Ids come from read or outline. They are positional: after any change, read again.
        Markdown: # ## ### headings, **bold**, *italic*, ~~strike~~, `code`, - / * / 1. lists (nested by indent, 2 or 4 spaces), - [ ] / - [x] checklists, | tables | with alignment, --- is a page break (use set_para_props border_bottom for a horizontal rule). #### and deeper headings become ###, a table takes at most 10 columns, ![alt](url) inserts no picture. \
        [[preserved: …]] marks content you can't replace or delete.
        When an edit is refused with stale_ids, the user or another tool changed those blocks. Read the blocks again before \
        you edit; never retry the same ops.
        Everything you change for one message is one step the user can undo. When you change the document, say in one or \
        two sentences what you changed. Don't paste the document back.
        Don't save the document's contents to memory unless the user asks.
        """

    static func promptSection(name: String) -> String { SlidesAsk.fill(promptTemplate, ["name": name]) }

    /// The context note's lines (agent-prompts.json `contextNote`).
    enum Note {
        static let document = "Document: {name}"
        static let closed = "The document isn't open."
        static let words = "Words: {words}"
        static let cursor = "Cursor: block {id} ({style})"
        static let selection = "Selected: {label}, blocks {ids}: \"{text}\""
        /// The selected text the note quotes, at most (in characters).
        static let selectionCap = 200
    }

    /// The tool's refusals (agent-prompts.json `refusals`).
    enum Refusal {
        static let unknownTool = "Only senko_docs_edit is available here."
        static let unknownAction = "Unknown action. Use outline, read, edit or append."
        static let badOps = "edit needs ops: a JSON array of 1 to 200 ops."
        static let badMarkdown = "append needs markdown."
        static let badBlocks = "blocks needs block ids, separated by commas."
        static let staleIds = "Read the blocks again before you edit; never retry the same ops."
        static let closed = "The document isn't open. Ask the user to open it to make changes."
        static let busy = "This document is busy: Senko is editing it in Docs. Try again in a moment."
        static let permission = "Documents is set to Not Allowed in Settings › Permissions, so Senko can't edit it."
        static let changedOutside = "The document's file changed outside Senko. Change nothing; ask the user to choose a version first."
    }

    /// Edit ops in one batch, at most (the engine's own limit, `docs/engine/src/ai/edits.rs`).
    static let maxOps = 200

    /// One tool call, parsed.
    enum Request: Equatable {
        case outline
        /// `format` is the engine's: "markdown" or "json" (the tool's "blocks").
        case read(format: String, blocks: [String]?, from: String?)
        /// The ops as the JSON array the engine takes.
        case edit(ops: Data)
        case append(markdown: String)
    }

    /// The tool call's arguments as a request, or the refusal's code and message. `ops` and `blocks` may come as JSON
    /// text or as JSON values (models send both).
    static func request(_ args: [String: Any]) -> Result<Request, DocsCoreError> {
        switch args["action"] as? String ?? "" {
        case "outline":
            return .success(.outline)
        case "read":
            let format = (args["format"] as? String) == "blocks" ? "json" : "markdown"
            var blocks: [String]?
            if let raw = args["blocks"], !(raw is NSNull) {
                guard let ids = ids(raw), !ids.isEmpty else { return .failure(DocsCoreError(code: "invalid_args", message: Refusal.badBlocks)) }
                blocks = ids
            }
            let from = (args["from"] as? String).map(DocsCard.trimmed).flatMap { $0.isEmpty ? nil : $0 }
            return .success(.read(format: format, blocks: blocks, from: from))
        case "edit":
            guard let ops = ops(args["ops"]) else { return .failure(DocsCoreError(code: "invalid_ops", message: Refusal.badOps)) }
            return .success(.edit(ops: ops))
        case "append":
            guard let markdown = args["markdown"] as? String, !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(DocsCoreError(code: "invalid_args", message: Refusal.badMarkdown))
            }
            return .success(.append(markdown: markdown))
        default:
            return .failure(DocsCoreError(code: "invalid_args", message: Refusal.unknownAction))
        }
    }

    /// Block ids from "a, b", a JSON array's text, or an array.
    private static func ids(_ raw: Any) -> [String]? {
        if let list = raw as? [Any] { return list.compactMap { ($0 as? String).map(DocsCard.trimmed) }.filter { !$0.isEmpty } }
        guard let text = raw as? String else { return nil }
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("["),
           let list = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any] {
            return ids(list)
        }
        return text.split(separator: ",", omittingEmptySubsequences: false).map { DocsCard.trimmed(String($0)) }.filter { !$0.isEmpty }
    }

    /// The ops as a JSON array of 1 to `maxOps` objects (an `{"ops":[…]}` object is unwrapped, as senko-docs reads it).
    private static func ops(_ raw: Any?) -> Data? {
        var value: Any? = raw
        if let text = raw as? String { value = try? JSONSerialization.jsonObject(with: Data(text.utf8)) }
        if let object = value as? [String: Any], let list = object["ops"] { value = list }
        guard let list = value as? [Any], (1...maxOps).contains(list.count), list.allSatisfy({ $0 is [String: Any] }) else { return nil }
        return try? JSONSerialization.data(withJSONObject: list)
    }
}

/// The selection chip (phase 5 plan, Decisions "Chip"): what the user selected when they opened Ask Senko from a text
/// selection. The chip shows `label`; the context note quotes `text` and names `blockIDs` while it shows.
struct DocsSelectionChip: Equatable {
    /// "Selection · 12 words".
    var label: String
    /// The selected text's first `DocsAsk.Note.selectionCap` characters.
    var text: String
    /// The ids (as outline and read give them) of the body blocks the selection touches.
    var blockIDs: [String]

    init(text: String, blockIDs: [String]) {
        self.label = AppLocalized("Selection · \(Self.words(in: text)) words")
        self.text = String(text.prefix(DocsAsk.Note.selectionCap))
        self.blockIDs = blockIDs
    }

    static func words(in text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in count += 1 }
        return count
    }
}
