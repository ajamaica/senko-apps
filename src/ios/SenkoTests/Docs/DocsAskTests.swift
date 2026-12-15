import XCTest
@testable import Senko

/// Ask Senko in Docs, the pure parts (phase 5 plan Task 2): the tool, prompt section, note lines and refusals word for
/// word src/shared/docs/agent-prompts.json, and the tool call's arguments. Android twin: office/docs/ask/DocsAskTest.kt.
final class DocsAskTests: XCTestCase {
    private func prompts() throws -> DeckValue { try SlidesSharedCases.json("shared/docs/agent-prompts.json") }
    private func keys(_ value: DeckValue) -> Set<String> {
        if case .object(let object) = value { return Set(object.keys.filter { !$0.hasPrefix("_") }) }
        return []
    }

    func testPromptsMatchSharedJSON() throws {
        let f = try prompts()
        XCTAssertEqual(keys(f), ["askTool", "promptSection", "contextNote", "refusals"])
        let spec = f["askTool"], tool = DocsAsk.tool
        XCTAssertEqual(spec["name"].text, DocsAsk.toolName)
        XCTAssertEqual(spec["name"].text, tool.name)
        XCTAssertEqual(spec["description"].text, tool.description)
        let parameters = spec["parameters"].array
        XCTAssertEqual(parameters.map { $0["name"].text }, tool.propertyOrdering, "the parameters, in order")
        XCTAssertEqual(Set(parameters.map { $0["name"].text }), Set(tool.parameters.keys))
        for parameter in parameters {
            let mine = try XCTUnwrap(tool.parameters[parameter["name"].text])
            XCTAssertEqual(parameter["type"].text, mine.type.rawValue, parameter["name"].text)
            XCTAssertEqual(parameter["description"].text, mine.description, parameter["name"].text)
            XCTAssertEqual(parameter["enum"] == .null ? nil : parameter["enum"].array.map(\.text), mine.enumValues, parameter["name"].text)
        }
        XCTAssertEqual(spec["required"].array.map(\.text), tool.required)
        XCTAssertEqual(f["promptSection"].text, DocsAsk.promptTemplate)
        let note: [String: String] = [
            "document": DocsAsk.Note.document, "closed": DocsAsk.Note.closed, "words": DocsAsk.Note.words,
            "cursor": DocsAsk.Note.cursor, "selection": DocsAsk.Note.selection,
        ]
        XCTAssertEqual(keys(f["contextNote"]), Set(note.keys))
        for (key, mine) in note { XCTAssertEqual(f["contextNote"][key].text, mine, key) }
        let refusals: [String: String] = [
            "unknownTool": DocsAsk.Refusal.unknownTool, "unknownAction": DocsAsk.Refusal.unknownAction,
            "badOps": DocsAsk.Refusal.badOps, "badMarkdown": DocsAsk.Refusal.badMarkdown, "badBlocks": DocsAsk.Refusal.badBlocks,
            "staleIds": DocsAsk.Refusal.staleIds, "closed": DocsAsk.Refusal.closed, "busy": DocsAsk.Refusal.busy,
            "permission": DocsAsk.Refusal.permission, "changedOutside": DocsAsk.Refusal.changedOutside,
        ]
        XCTAssertEqual(keys(f["refusals"]), Set(refusals.keys))
        for (key, mine) in refusals { XCTAssertEqual(f["refusals"][key].text, mine, key) }
    }

    /// The §4.4 lines with the document's name, the editing guidance, stale_ids' re-read rule and the memory rule.
    func testPromptSectionHasTheTemplateAndTheName() {
        let prompt = DocsAsk.promptSection(name: "Q3 Report")
        XCTAssertTrue(prompt.hasPrefix("You are inside the user's document 'Q3 Report'. Change it only with senko_docs_edit; never "
                                       + "recreate it as a file or describe edits instead of making them, unless the user asks for a "
                                       + "file. Read before you edit."), prompt)
        XCTAssertTrue(prompt.contains(#"{"op":"insert_after","id":"2-1a2b3c","markdown":"New paragraph"}"#), prompt)
        XCTAssertTrue(prompt.contains("Read the blocks again before you edit; never retry the same ops."), prompt)
        XCTAssertTrue(prompt.contains("Don't save the document's contents to memory unless the user asks."), prompt)
        XCTAssertFalse(prompt.contains("{name}"))
    }

    func testRequests() throws {
        XCTAssertEqual(try DocsAsk.request(["action": "outline"]).get(), .outline)
        XCTAssertEqual(try DocsAsk.request(["action": "read"]).get(), .read(format: "markdown", blocks: nil, from: nil))
        XCTAssertEqual(try DocsAsk.request(["action": "read", "format": "blocks", "blocks": "a-1, b-2", "from": " c-3 "]).get(),
                       .read(format: "json", blocks: ["a-1", "b-2"], from: "c-3"))
        XCTAssertEqual(try DocsAsk.request(["action": "read", "blocks": #"["a-1","b-2"]"#]).get(),
                       .read(format: "markdown", blocks: ["a-1", "b-2"], from: nil))
        XCTAssertEqual(try DocsAsk.request(["action": "read", "blocks": ["a-1"]]).get(), .read(format: "markdown", blocks: ["a-1"], from: nil))
        XCTAssertEqual(try DocsAsk.request(["action": "append", "markdown": "More"]).get(), .append(markdown: "More"))

        let text = #"[{"op":"delete","id":"1-a"}]"#
        guard case .edit(let fromText) = try DocsAsk.request(["action": "edit", "ops": text]).get(),
              case .edit(let fromArray) = try DocsAsk.request(["action": "edit", "ops": [["op": "delete", "id": "1-a"]]]).get(),
              case .edit(let fromObject) = try DocsAsk.request(["action": "edit", "ops": #"{"ops":[{"op":"delete","id":"1-a"}]}"#]).get()
        else { return XCTFail("edit") }
        for ops in [fromText, fromArray, fromObject] {
            let list = try XCTUnwrap(JSONSerialization.jsonObject(with: ops) as? [[String: String]])
            XCTAssertEqual(list, [["op": "delete", "id": "1-a"]])
        }
    }

    func testRefusedRequests() {
        func code(_ args: [String: Any]) -> (String, String)? {
            if case .failure(let error) = DocsAsk.request(args) { return (error.code, error.message) }
            return nil
        }
        XCTAssertEqual(code(["action": "undo"])?.1, DocsAsk.Refusal.unknownAction)
        XCTAssertEqual(code([:])?.1, DocsAsk.Refusal.unknownAction)
        XCTAssertEqual(code(["action": "edit"])?.0, "invalid_ops")
        XCTAssertEqual(code(["action": "edit", "ops": "[]"])?.1, DocsAsk.Refusal.badOps)
        XCTAssertEqual(code(["action": "edit", "ops": "not json"])?.1, DocsAsk.Refusal.badOps)
        XCTAssertEqual(code(["action": "edit", "ops": "[1,2]"])?.1, DocsAsk.Refusal.badOps)
        let many = Array(repeating: ["op": "delete", "id": "1-a"], count: DocsAsk.maxOps + 1)
        XCTAssertEqual(code(["action": "edit", "ops": many])?.1, DocsAsk.Refusal.badOps)
        XCTAssertEqual(code(["action": "append"])?.1, DocsAsk.Refusal.badMarkdown)
        XCTAssertEqual(code(["action": "append", "markdown": "  \n"])?.1, DocsAsk.Refusal.badMarkdown)
        XCTAssertEqual(code(["action": "read", "blocks": " , "])?.1, DocsAsk.Refusal.badBlocks)
    }

    @MainActor
    func testSelectionChip() throws {
        try requireEnglishStrings()
        let long = String(repeating: "word ", count: 60)
        let chip = DocsSelectionChip(text: long, blockIDs: ["1-a", "2-b"])
        XCTAssertEqual(chip.label, "Selection · 60 words")
        XCTAssertEqual(chip.text.count, DocsAsk.Note.selectionCap)
        XCTAssertEqual(chip.blockIDs, ["1-a", "2-b"])
        XCTAssertEqual(DocsSelectionChip(text: "One two", blockIDs: []).label, "Selection · 2 words")
    }
}
