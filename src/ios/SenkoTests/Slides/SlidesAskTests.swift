import XCTest
@testable import Senko

/// Ask Senko's pure parts (spec §3): the shared prompt texts word for word, the first message, the capped reads, the
/// command check, the image arguments and the selection chip. Android twin: decks/ask/SlidesAskTest.kt.
final class SlidesAskTests: XCTestCase {
    private func fixture() throws -> DeckValue { try SlidesSharedCases.json("shared/decks/agent-prompts.json") }
    private func keys(_ value: DeckValue) -> Set<String> {
        if case .object(let object) = value { return Set(object.keys.filter { !$0.hasPrefix("_") }) }
        return []
    }
    private func parse(_ text: String) throws -> DeckValue { try JSONDecoder().decode(DeckValue.self, from: Data(text.utf8)) }

    func testThePromptTextsAreTheSharedFixtures() throws {
        let f = try fixture()
        XCTAssertEqual(f["askSystemPrompt"].text, SlidesAsk.systemPrompt)
        for (key, tool) in [("askTool", SlidesAsk.tool), ("imageTool", SlidesAsk.imageTool)] {
            let spec = f[key]
            XCTAssertEqual(spec["name"].text, tool.name, key)
            XCTAssertEqual(spec["description"].text, tool.description, key)
            let parameters = spec["parameters"].array
            XCTAssertEqual(parameters.map { $0["name"].text }, tool.propertyOrdering, "\(key): the parameters, in order")
            XCTAssertEqual(Set(parameters.map { $0["name"].text }), Set(tool.parameters.keys), key)
            for parameter in parameters {
                let mine = try XCTUnwrap(tool.parameters[parameter["name"].text])
                XCTAssertEqual(parameter["type"].text, mine.type.rawValue, parameter["name"].text)
                XCTAssertEqual(parameter["description"].text, mine.description, parameter["name"].text)
                XCTAssertEqual(parameter["enum"] == .null ? nil : parameter["enum"].array.map(\.text), mine.enumValues, parameter["name"].text)
            }
            XCTAssertEqual(spec["required"].array.map(\.text), tool.required, key)
        }
        let message: [String: String] = [
            "deck": SlidesAsk.deckLine, "slides": SlidesAsk.slidesLine, "current": SlidesAsk.currentLine,
            "selection": SlidesAsk.selectionLine, "selectionItem": SlidesAsk.selectionItem, "selectionText": SlidesAsk.selectionText,
            "selectionSeparator": SlidesAsk.selectionSeparator, "selectionMore": SlidesAsk.selectionMore, "currentRead": SlidesAsk.currentRead, "readFailed": SlidesAsk.readFailed,
            "empty": SlidesAsk.emptyDeck, "request": SlidesAsk.requestLine,
        ]
        XCTAssertEqual(keys(f["askFirstMessage"]), Set(message.keys))
        for (key, mine) in message { XCTAssertEqual(f["askFirstMessage"][key].text, mine, key) }
        let notes: [String: String] = ["outlineCut": SlidesAsk.Note.outlineCut, "readCut": SlidesAsk.Note.readCut, "readSummarized": SlidesAsk.Note.readSummarized, "toolsCut": SlidesAsk.Note.toolsCut]
        XCTAssertEqual(keys(f["notes"]), Set(notes.keys))
        for (key, mine) in notes { XCTAssertEqual(f["notes"][key].text, mine, key) }
        let refusals: [String: String] = [
            "unknownTool": SlidesAsk.Refusal.unknownTool, "badCommands": SlidesAsk.Refusal.badCommands, "notAllowed": SlidesAsk.Refusal.notAllowed,
            "noSlide": SlidesAsk.Refusal.noSlide, "staleRetry": SlidesAsk.Refusal.staleRetry, "staleStop": SlidesAsk.Refusal.staleStop,
            "badPrompt": SlidesAsk.Refusal.badPrompt, "imageUnavailable": SlidesAsk.Refusal.imageUnavailable, "imageFailed": SlidesAsk.Refusal.imageFailed,
        ]
        XCTAssertEqual(keys(f["refusals"]), Set(refusals.keys))
        for (key, mine) in refusals { XCTAssertEqual(f["refusals"][key].text, mine, key) }
        XCTAssertEqual(SlidesAsk.maxTurns, 8)
    }

    func testTheFirstMessageCarriesTheDeckSlideAndSelection() {
        let shapes: [DeckValue] = [
            .object(["id": .number(5), "name": .string("Title 1"), "kind": .string("text"), "text": .string("Q3 results\nby region")]),
            .object(["id": .number(9), "name": .string("Picture 2"), "kind": .string("picture")]),
        ]
        let text = SlidesAsk.message(deck: "Budget", slideCount: 12, current: 3, selection: shapes, read: .slide("{\"slide\":3}"),
                                     request: "Make this blue")
        XCTAssertEqual(text, "Presentation: Budget\nSlides: 12\nCurrent slide: 3\n"
            + "Selected: Title 1 (text, id 5): \"Q3 results by region\"; Picture 2 (picture, id 9)\n"
            + "\nThe current slide:\n{\"slide\":3}\n\nRequest: Make this blue")
    }

    func testTheFirstMessageWithoutSlidesOrARead() {
        XCTAssertEqual(SlidesAsk.message(deck: "Empty", slideCount: 0, current: nil, selection: [], read: .noSlides, request: "Add a title slide"),
                       "Presentation: Empty\nSlides: 0\n\nThe presentation has no slides.\n\nRequest: Add a title slide")
        let failed = SlidesAsk.message(deck: "D", slideCount: 2, current: 1, selection: [], read: .failed, request: "x")
        XCTAssertTrue(failed.contains("\nSenko couldn't read this slide.\n"))
        XCTAssertFalse(failed.contains("no slides"), "a failed read never says the deck is empty")
    }

    /// Review Focus 4: the request goes out as typed, and no placeholder is filled from user text, a name or a read.
    func testANonEnglishRequestIsSentAsTyped() {
        for request in ["このスライドを青くして", "اجعل هذه الشريحة زرقاء", "Pon {deck} y {count} en el título", "Ünvanı büyüt 👍"] {
            let text = SlidesAsk.message(deck: "Q3 {count}", slideCount: 4, current: 2, selection: [],
                                         read: .slide("{\"title\":\"{request}\"}"), request: request)
            XCTAssertTrue(text.hasSuffix("\nRequest: " + request), request)
            XCTAssertTrue(text.hasPrefix("Presentation: Q3 {count}\nSlides: 4\n"), "a name with braces stays as named")
            XCTAssertTrue(text.contains("{\"title\":\"{request}\"}"), "a read's braces are not filled")
        }
        XCTAssertEqual(SlidesAsk.excerpt("دليل\nالمبيعات"), "دليل المبيعات")
        XCTAssertEqual(SlidesAsk.fill("{a} {b}", ["a": "{b}", "b": "x"]), "{b} x", "one pass: a filled value is never filled again")
    }

    /// Review Focus 3: a 600-slide deck and a 400-object slide with a 100 000-character text stay under the cap and say so.
    func testAHugeDeckStaysUnderTheReadCap() throws {
        let slides: [DeckValue] = (0..<600).map { (i: Int) -> DeckValue in
            let title = "Slide \(i) " + String(repeating: "word ", count: 20)
            let row: [String: DeckValue] = ["index": .number(Double(i)), "id": .number(Double(1000 + i)), "layout": .string("Title and Content"),
                                            "title": .string(title), "shapes": .number(4), "notes": .string(i % 2 == 0 ? "n" : "")]
            return .object(row)
        }
        let inspected = DeckValue.object(["document": .object(["document": .object(["slides": .array(slides), "selection": .object(["slide": .number(7)])])])])
        let outline = SlidesAsk.outline(inspected)
        XCTAssertLessThanOrEqual(outline.utf16.count, SlidesAsk.readCap)
        let parsed = try parse(outline)
        let shown = parsed["slides"].array.count
        XCTAssertGreaterThan(shown, 10)
        XCTAssertLessThan(shown, 600)
        XCTAssertEqual(parsed["note"].text, "Showing slides 1-\(shown) of 600. Read a slide by its number for its objects.")
        XCTAssertEqual(parsed["count"].number, 600)
        XCTAssertEqual(parsed["current"].number, 8)
        XCTAssertEqual(parsed["slides"].array[0]["slide"].number, 1)
        XCTAssertEqual(parsed["slides"].array[0]["notes"], DeckValue.bool(true))
        XCTAssertEqual(parsed["slides"].array[1]["notes"], DeckValue.bool(false))
        let shapes = (0..<400).map { i in
            DeckValue.object(["id": .number(Double(i)), "name": .string("Box \(i)"), "kind": .string("text"),
                              "box": .array([0.0, 0.0, 10.0, 10.0].map { DeckValue.number($0) }), "rotation": .number(0),
                              "text": .string(i == 0 ? String(repeating: "a", count: 100_000) : "Item \(i)")])
        }
        let read = SlidesAsk.slideRead(.object(["index": .number(2), "id": .number(77), "title": .string("Big"), "shapes": .array(shapes)]))
        XCTAssertLessThanOrEqual(read.utf16.count, SlidesAsk.readCap)
        let slide = try parse(read)
        XCTAssertEqual(slide["slide"].number, 3)
        XCTAssertEqual(slide["objects"].array[0]["text"].text.count, 2001, "a long text is cut to 2000 characters and an ellipsis")
        XCTAssertEqual(slide["objects"].array[0]["rotation"], .null, "rotation 0 is left out")
        XCTAssertTrue(slide["note"].text.hasPrefix("Showing objects 1-"), slide["note"].text)
        XCTAssertTrue(slide["note"].text.hasSuffix(" of 400; the rest didn't fit."))
    }

    func testEditCommandsAreCheckedBeforeTheyRun() throws {
        let fill = "[{\"id\":\"shape.fill\",\"params\":{\"id\":12,\"color\":\"#1F4E79\"}},{\"id\":\"slide.go\",\"params\":{\"index\":3}}]"
        let ops = try SlidesAsk.commands(fill).get()
        XCTAssertEqual(ops[0], .object(["id": .string("shape.fill"), "params": .object(["id": .number(12), "color": .string("#1F4E79")])]))
        XCTAssertEqual(SlidesAsk.editingSlide(ops, current: 2), 4)
        XCTAssertEqual(SlidesAsk.editingSlide([ops[0]], current: 2), 2)
        let array = try SlidesAsk.commands([["id": "slide.new"]]).get()
        XCTAssertEqual(array, [.object(["id": .string("slide.new"), "params": .object([:])])], "an array works too, params default to {}")
        let bad: [(String, String)] = [
            ("[]", "invalid"), ("not json", "invalid"), ("{\"id\":\"slide.new\"}", "invalid"),
            ("[{\"kind\":\"pointer\",\"id\":\"x\"}]", "invalid"), ("[{\"id\":\"slide.new\",\"params\":[1]}]", "invalid"),
            ("[{\"id\":\"edit.undo\"}]", "not_allowed"), ("[{\"id\":\"edit.paste\"}]", "not_allowed"),
            ("[{\"id\":\"insert.picture\",\"params\":{\"data\":\"AAAA\"}}]", "not_allowed"),
            ("[{\"id\":\"file.open\"}]", "not_allowed"), ("[{\"id\":\"view.slideMaster\"}]", "not_allowed"),
        ]
        for (text, code) in bad {
            guard case .failure(let refusal) = SlidesAsk.commands(text) else { XCTFail(text); continue }
            XCTAssertEqual(refusal.code, code, text)
        }
        let many = "[" + Array(repeating: "{\"id\":\"slide.new\"}", count: 101).joined(separator: ",") + "]"
        guard case .failure = SlidesAsk.commands(many) else { return XCTFail("at most 100") }
        guard case .failure(let redo) = SlidesAsk.commands("[{\"id\":\"edit.redo\"}]") else { return XCTFail() }
        XCTAssertEqual(redo.message, "edit.redo isn't available here. Use the editing commands from tools.")
        XCTAssertEqual(try parse(redo.json)["code"].text, "not_allowed")
    }

    func testToolsHidesWhatAskCannotRun() throws {
        let commands = DeckValue.array([
            .object(["id": .string("shape.fill"), "label": .string("Shape Fill"), "params": .string("{id?, color}"), "enabled": .bool(true)]),
            .object(["id": .string("edit.undo"), "label": .string("Undo"), "params": .string("{}"), "enabled": .bool(true)]),
            .object(["id": .string("document.inspect"), "label": .string("Inspect Presentation"), "params": .string("{}"), "enabled": .bool(true), "readOnly": .bool(true)]),
            .object(["id": .string("file.save"), "label": .string("Save"), "params": .string("{}"), "enabled": .bool(false), "hostRequired": .bool(true)]),
            .object(["id": .string("slide.new"), "label": .string("New Slide"), "params": .string("{layout?}"), "enabled": .bool(true)]),
        ])
        let all = try parse(SlidesAsk.tools(commands, filter: nil))
        XCTAssertEqual(all["commands"].array.map { $0["id"].text }, ["shape.fill", "slide.new"])
        XCTAssertEqual(all["note"], .null)
        let slides = try parse(SlidesAsk.tools(commands, filter: "SLIDE"))
        XCTAssertEqual(slides["commands"].array.map { $0["id"].text }, ["slide.new"])
    }

    func testImageArguments() throws {
        XCTAssertEqual(try SlidesAsk.image(["prompt": " A mountain at dawn "]).get(),
                       SlidesAsk.ImageRequest(prompt: "A mountain at dawn", size: "1536x1024", quality: "auto", slide: nil))
        XCTAssertEqual(try SlidesAsk.image(["prompt": "x", "size": "1024x1536", "quality": "high", "slide": 3]).get(),
                       SlidesAsk.ImageRequest(prompt: "x", size: "1024x1536", quality: "high", slide: 3))
        XCTAssertEqual(try SlidesAsk.image(["prompt": "x", "size": "4096x4096", "quality": "ultra", "slide": "2"]).get(),
                       SlidesAsk.ImageRequest(prompt: "x", size: "1536x1024", quality: "auto", slide: 2))
        XCTAssertNil(SlidesAsk.number(true), "a boolean isn't a slide number")
        XCTAssertEqual(SlidesAsk.number(4.0), 4)
        for args in [[:], ["prompt": "  "], ["prompt": String(repeating: "x", count: 4001)]] as [[String: Any]] {
            guard case .failure(let refusal) = SlidesAsk.image(args) else { XCTFail("\(args)"); continue }
            XCTAssertEqual(refusal.message, SlidesAsk.Refusal.badPrompt)
        }
    }

    @MainActor
    func testTheSelectionChip() throws {
        try requireEnglishStrings()
        let state = DeckValue.object([
            "document": .object(["selection": .object(["slide": .number(2), "shapes": .array([.number(5), .number(9)])])]),
            "slide": .object(["shapes": .array([.object(["id": .number(5), "name": .string("Title 1")]),
                                                .object(["id": .number(9), "name": .string("Picture 2")])])]),
        ])
        XCTAssertEqual(SlidesAsk.selection(state: state), SlidesAsk.Selection(ids: [5, 9], label: "Title 1 +1 · Slide 3"))
        XCTAssertNil(SlidesAsk.selection(state: .object([:])))
        XCTAssertEqual(SlidesAsk.shapes([9, 42], in: state).map { $0["name"].text }, ["Picture 2"], "an object that went away is dropped")
    }

    /// The real engine's replies parse: `inspect` through agentRead for the outline, `slide.inspect` for a read.
    @MainActor
    func testOutlineAndReadOfARealDeck() async throws {
        let hosting = SlidesHosting()
        let model = try await hosting.model(textBox: true)
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let inspected = try await model.worker.agentRead(id, action: "inspect")
        let outline = try parse(SlidesAsk.outline(inspected))
        XCTAssertGreaterThanOrEqual(outline["count"].number, 1)
        XCTAssertEqual(outline["current"].number, 1)
        let slide = try await model.worker.agentRead(id, action: "query", query: "slide.inspect", params: .object(["index": .number(0)]))
        let read = try parse(SlidesAsk.slideRead(slide))
        XCTAssertTrue(read["objects"].array.contains { $0["text"].text == "Text" && $0["box"].array.count == 4 }, "\(read)")
        await hosting.tearDown()
    }

    // MARK: - Fix round 1

    private func shape(_ id: Int, _ extra: [String: DeckValue] = [:]) -> DeckValue {
        var object: [String: DeckValue] = ["id": .number(Double(id)), "name": .string("Box \(id)"), "kind": .string("text"),
                                           "box": .array([0.0, 0.0, 10.0, 10.0].map { DeckValue.number($0) })]
        for (key, value) in extra { object[key] = value }
        return .object(object)
    }

    /// Review I1: one big table no longer empties the read; the small shapes after it are still listed in full.
    func testOneBigTableLeavesRoomForTheRest() throws {
        let row = DeckValue.array((0..<20).map { _ in DeckValue.string(String(repeating: "c", count: 30)) })
        let table = DeckValue.object(["rows": .number(50), "cols": .number(20), "cells": .array(Array(repeating: row, count: 50))])
        let shapes = [shape(0, ["kind": .string("table"), "table": table])] + (1...10).map { shape($0, ["text": .string("Item \($0)")]) }
        let read = SlidesAsk.slideRead(.object(["index": .number(0), "id": .number(1), "shapes": .array(shapes)]))
        XCTAssertLessThanOrEqual(read.utf16.count, SlidesAsk.readCap)
        let parsed = try parse(read)
        let objects = parsed["objects"].array
        XCTAssertEqual(objects.map { Int($0["id"].number) }, Array(0...10))
        let cells = objects[0]["table"]["cells"].array
        XCTAssertGreaterThanOrEqual(cells.count, 1)
        XCTAssertLessThan(cells.count, 50, "the table's rows are cut to its own cap")
        XCTAssertEqual(objects[0]["table"]["rows"].number, 50, "the table still says how many rows it has")
        XCTAssertEqual(objects[10]["text"].text, "Item 10")
        XCTAssertEqual(parsed["note"], .null)
    }

    /// Review I2: a huge title, background, names, alt text and charts are cut, so the whole read stays under the cap,
    /// an object that no longer fits becomes its summary, and the read says it was cut.
    func testEveryFieldIsCutSoTheWholeReadFits() throws {
        let huge = String(repeating: "t", count: 50_000)
        let chart = DeckValue.object(["type": .string("Bar"), "title": .string(huge),
                                      "categories": .array((0..<10_000).map { DeckValue.string("Category \($0)") }),
                                      "series": .array((0..<100).map { s in
                                          DeckValue.object(["name": .string("S\(s)"), "values": .array((0..<10_000).map { DeckValue.number(Double($0)) })])
                                      })])
        let shapes = (0..<30).map { shape($0, ["name": .string(huge), "altText": .string(huge), "chart": chart, "kind": .string("chart")]) }
        let read = SlidesAsk.slideRead(.object(["index": .number(0), "id": .number(1), "title": .string(huge), "layout": .string(huge),
                                                "background": .string(huge), "notes": .string(huge), "shapes": .array(shapes)]))
        XCTAssertLessThanOrEqual(read.utf16.count, SlidesAsk.readCap)
        let parsed = try parse(read)
        XCTAssertEqual(parsed["title"].text.count, 501)
        XCTAssertEqual(parsed["layout"].text.count, 201)
        XCTAssertEqual(parsed["notes"].text.count, 4001)
        XCTAssertLessThanOrEqual(parsed["background"].text.count, 1001)
        let objects = parsed["objects"].array
        XCTAssertFalse(objects.isEmpty)
        XCTAssertEqual(objects[0]["cut"], .null, "the first object always fits in full")
        XCTAssertEqual(objects[0]["name"].text.count, 201)
        XCTAssertEqual(objects[0]["altText"].text.count, 501)
        XCTAssertNotEqual(objects[0]["chart"], .null)
        XCTAssertTrue(objects.contains { $0["cut"] == .bool(true) }, "objects that don't fit become summaries")
        XCTAssertTrue(parsed["note"].text.hasPrefix("Showing objects 1-\(objects.count) of 30"), parsed["note"].text)
        let chartRead = SlidesAsk.object(shape(0, ["chart": .object(["title": .string("T"), "categories": .array((0..<60).map { DeckValue.string("c\($0)") }),
                                                                    "series": .array([.object(["name": .string("A"), "values": .array((0..<60).map { DeckValue.number(Double($0)) })])])])]))
        XCTAssertEqual(chartRead["chart"]["categories"].array.count, 50)
        XCTAssertEqual(chartRead["chart"]["series"].array[0]["values"].array.count, 50)
    }

    /// Review M3: caps count UTF-16 units (as Kotlin's String.length) and never split a surrogate pair.
    func testMultiByteTextStaysUnderTheCap() throws {
        let slides = (0..<600).map { i in
            DeckValue.object(["index": .number(Double(i)), "id": .number(Double(i)), "layout": .string("タイトルとコンテンツ"),
                              "title": .string("スライド \(i) 👨‍👩‍👧‍👦 " + String(repeating: "売上😀", count: 80)), "shapes": .number(3), "notes": .string("")])
        }
        let inspected = DeckValue.object(["document": .object(["document": .object(["slides": .array(slides), "selection": .object(["slide": .number(0)])])])])
        let outline = SlidesAsk.outline(inspected)
        XCTAssertLessThanOrEqual(outline.utf16.count, SlidesAsk.readCap)
        let parsed = try parse(outline)
        let shown = parsed["slides"].array.count
        XCTAssertGreaterThan(shown, 10)
        XCTAssertEqual(parsed["note"].text, "Showing slides 1-\(shown) of 600. Read a slide by its number for its objects.")
        let title = parsed["slides"].array[0]["title"].text
        XCTAssertLessThanOrEqual(title.utf16.count, 201)
        XCTAssertTrue(title.hasSuffix("…"))
        let shapes = (0..<400).map { shape($0, ["text": .string(String(repeating: $0 == 0 ? "😀" : "دليل المبيعات ", count: $0 == 0 ? 100_000 : 40))]) }
        let read = SlidesAsk.slideRead(.object(["index": .number(0), "id": .number(1), "shapes": .array(shapes)]))
        XCTAssertLessThanOrEqual(read.utf16.count, SlidesAsk.readCap)
        let first = try parse(read)["objects"].array[0]["text"].text
        XCTAssertEqual(first.utf16.count, 2001, "1000 emoji (2000 units) and an ellipsis")
        XCTAssertEqual(SlidesAsk.cut("a😀", 2), "a…", "a surrogate pair is never split")
        XCTAssertEqual(SlidesAsk.cut("a😀", 3), "a😀")
        XCTAssertEqual(SlidesAsk.excerpt(String(repeating: "😀", count: 50)).utf16.count, 81)
    }

    func testOutlineFlagsNotesCapTablesChildrenAndToolsCut() throws {
        let inspected = DeckValue.object(["document": .object(["document": .object([
            "slides": .array([.object(["index": .number(0), "id": .number(3), "title": .string("A"), "shapes": .number(1), "hidden": .bool(true)])]),
            "selection": .object(["slide": .number(0)])])])])
        let outline = try parse(SlidesAsk.outline(inspected))
        XCTAssertEqual(outline["slides"].array[0]["hidden"], .bool(true))
        XCTAssertEqual(outline["note"], .null)
        let row = DeckValue.array((0..<30).map { _ in DeckValue.string(String(repeating: "x", count: 300)) })
        let group = shape(2, ["children": .array([shape(3), shape(4)])])
        let read = try parse(SlidesAsk.slideRead(.object(["index": .number(0), "notes": .string(String(repeating: "n", count: 5000)),
            "shapes": .array([shape(1, ["table": .object(["cells": .array(Array(repeating: row, count: 80))])]), group])])))
        XCTAssertEqual(read["notes"].text.count, 4001)
        let cells = read["objects"].array[0]["table"]["cells"].array
        XCTAssertLessThanOrEqual(cells.count, 50)
        XCTAssertEqual(cells[0].array.count, 20)
        XCTAssertEqual(cells[0].array[0].text.count, 201)
        XCTAssertEqual(read["objects"].array[1]["children"].number, 2)
        let commands = DeckValue.array((0..<300).map { i in
            DeckValue.object(["id": .string("shape.op\(i)"), "label": .string("Op \(i)"), "params": .string(String(repeating: "p", count: 600)), "enabled": .bool(true)])
        })
        let tools = SlidesAsk.tools(commands, filter: nil)
        XCTAssertLessThanOrEqual(tools.utf16.count, SlidesAsk.readCap)
        let parsed = try parse(tools)
        let shown = parsed["commands"].array.count
        XCTAssertLessThan(shown, 300)
        XCTAssertEqual(parsed["commands"].array[0]["params"].text.count, 501)
        XCTAssertEqual(parsed["note"].text, "Showing \(shown) of 300 commands; use filter to narrow them.")
    }

    /// Review M5/M6/M7 and the design.background ruling.
    func testEveryRefusedIdVariantAndParameter() throws {
        let ids = Array(SlidesAsk.refusedIDs) + ["file.save", "window.close", "ui.formValues", "view.slideMaster",
                                                 " edit.undo", "EDIT.UNDO", "Edit.Paste\n", "File.Open"]
        for id in ids {
            guard case .failure(let refusal) = SlidesAsk.commands([["id": id]]) else { XCTFail(id); continue }
            XCTAssertEqual(refusal.code, "not_allowed", id)
        }
        let hundred = "[" + Array(repeating: "{\"id\":\"slide.new\"}", count: 100).joined(separator: ",") + "]"
        XCTAssertEqual(try SlidesAsk.commands(hundred).get().count, 100)
        for kind in ["tool", "finish"] {
            guard case .failure(let refusal) = SlidesAsk.commands("[{\"kind\":\"\(kind)\",\"id\":\"slide.new\"}]") else { XCTFail(kind); continue }
            XCTAssertEqual(refusal.code, "invalid", kind)
        }
        XCTAssertEqual(try SlidesAsk.commands("[{\"id\":\"slide.new\",\"params\":null}]").get(),
                       [.object(["id": .string("slide.new"), "params": .object([:])])], "params: null is {}")
        guard case .failure(let nan) = SlidesAsk.commands([["id": "shape.move", "params": ["x": Double.nan]]] as [[String: Any]]) else { return XCTFail("NaN") }
        XCTAssertEqual(nan.code, "invalid")
        let embeds: [(String, String)] = [
            ("[{\"id\":\"design.background\",\"params\":{\"picture\":\"iVBORw0KGgo=\"}}]", "design.background picture"),
            ("[{\"id\":\"design.background\",\"params\":{\"picture\":true,\"path\":\"/etc/hosts\"}}]", "design.background path"),
            ("[{\"id\":\"shape.fill\",\"params\":{\"id\":3,\"picture\":\"AAAA\"}}]", "shape.fill picture"),
            ("[{\"id\":\"shape.fill\",\"params\":{\"PATH\":\"/x\"}}]", "shape.fill PATH"),
        ]
        for (text, named) in embeds {
            guard case .failure(let refusal) = SlidesAsk.commands(text) else { XCTFail(text); continue }
            XCTAssertEqual(refusal.code, "not_allowed", text)
            XCTAssertEqual(refusal.message, "\(named) isn't available here. Use the editing commands from tools.")
        }
        XCTAssertNoThrow(try SlidesAsk.commands("[{\"id\":\"design.background\",\"params\":{\"color\":\"#1F4E79\",\"all\":true}}]").get(),
                         "colors and gradients still work")
    }

    func testTheSelectionListIsCapped() {
        let shapes = (0..<25).map { shape($0, ["name": .string(String(repeating: "N", count: 300))]) }
        let list = SlidesAsk.selectionList(shapes)
        let items = list.components(separatedBy: SlidesAsk.selectionSeparator)
        XCTAssertEqual(items.count, 21)
        XCTAssertEqual(items.last, "+5 more")
        XCTAssertTrue(items[0].hasPrefix(String(repeating: "N", count: 100) + "… (text, id 0)"), items[0])
        XCTAssertLessThan(list.utf16.count, 21 * 140)
    }

    func testImageSlideNumbersAndPromptUnits() throws {
        func slide(_ value: Any) throws -> Int? { try SlidesAsk.image(["prompt": "x", "slide": value]).get().slide }
        XCTAssertEqual(try slide(2.7), 0, "a fraction arrives as 0 and the handler refuses it")
        XCTAssertEqual(try slide("2.0"), 2)
        XCTAssertEqual(try slide(2.0), 2)
        XCTAssertEqual(try slide(0), 0)
        XCTAssertEqual(try slide(-1), -1)
        XCTAssertEqual(try slide(true), 0)
        XCTAssertNil(try slide(NSNull()))
        XCTAssertNil(SlidesAsk.number("3.5"))
        XCTAssertEqual(SlidesAsk.number(" 3 "), 3)
        XCTAssertNoThrow(try SlidesAsk.image(["prompt": String(repeating: "😀", count: 2000)]).get(), "4000 units")
        guard case .failure = SlidesAsk.image(["prompt": String(repeating: "😀", count: 2001)]) else { return XCTFail("4002 units") }
    }

    @MainActor
    func testTheChipNamesAnUnnamedObject() throws {
        try requireEnglishStrings()
        let state = DeckValue.object([
            "document": .object(["selection": .object(["slide": .number(0), "shapes": .array([.number(5), .number(9), .number(11)])])]),
            "slide": .object(["shapes": .array([.object(["id": .number(5), "name": .string("")])])]),
        ])
        XCTAssertEqual(SlidesAsk.selection(state: state)?.label, "#5 +2 · Slide 1")
    }

    // MARK: - Fix round 2

    /// Re-review 1: picture and path keys are refused at any depth, through objects and arrays.
    func testNestedPictureAndPathKeysAreRefused() throws {
        let nested: [(String, String)] = [
            ("[{\"id\":\"shape.fill\",\"params\":{\"style\":{\"fill\":[{\"Picture\":\"AAAA\"}]}}}]", "shape.fill Picture"),
            ("[{\"id\":\"design.background\",\"params\":{\"gradient\":{\"stops\":[[0,{\"path\":\"/etc/hosts\"}]]}}}]", "design.background path"),
        ]
        for (text, named) in nested {
            guard case .failure(let refusal) = SlidesAsk.commands(text) else { XCTFail(text); continue }
            XCTAssertEqual(refusal.code, "not_allowed", text)
            XCTAssertEqual(refusal.message, "\(named) isn't available here. Use the editing commands from tools.")
        }
        func object(_ json: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(json.utf8)) }
        XCTAssertEqual(SlidesAsk.refusedKey(try object("{\"a\":[{\"b\":1}],\"z\":{\"PATH\":1}}")), "PATH")
        XCTAssertNil(SlidesAsk.refusedKey(try object("{\"gradient\":{\"stops\":[[0,\"bg1\"],[1,{\"scheme\":\"accent2\"}]]}}")))
        XCTAssertNoThrow(try SlidesAsk.commands("[{\"id\":\"design.background\",\"params\":{\"gradient\":{\"stops\":[[0,\"bg1\"],[1,\"accent1\"]]}}}]").get())
    }

    /// Re-review 2: tools caps params of any shape with fit, an object included.
    func testToolsCapsObjectParams() throws {
        let commands = DeckValue.array([.object(["id": .string("shape.big"), "label": .string("Big"), "enabled": .bool(true),
                                                 "params": .object(["help": .string(String(repeating: "p", count: 600))])])])
        let params = try parse(SlidesAsk.tools(commands, filter: nil))["commands"].array[0]["params"]
        XCTAssertLessThanOrEqual(params.text.utf16.count, 501, "\(params)")
        XCTAssertFalse(params.text.isEmpty, "the object's JSON, cut, as a string")
    }

    /// Re-review 3: a malformed id or box is bounded in a full object and in a summary.
    func testIdAndBoxAreCut() {
        let odd = shape(0, ["id": .string(String(repeating: "9", count: 500)), "box": .array((0..<1000).map { DeckValue.number(Double($0)) })])
        for value in [SlidesAsk.object(odd), SlidesAsk.summary(odd)] {
            XCTAssertLessThanOrEqual(SlidesAsk.text(value["id"]).utf16.count, 53, "\(value["id"])")
            XCTAssertLessThanOrEqual(SlidesAsk.text(value["box"]).utf16.count, 203)
        }
        XCTAssertEqual(SlidesAsk.object(shape(4))["box"], .array([0.0, 0.0, 10.0, 10.0].map { DeckValue.number($0) }), "a real box is kept")
        XCTAssertEqual(SlidesAsk.summary(shape(4))["id"], .number(4))
    }

    /// Re-review 4: every object listed but some summarized says so, not "the rest didn't fit".
    func testAllListedButSummarizedSaysSo() throws {
        let row = DeckValue.array((0..<20).map { _ in DeckValue.string(String(repeating: "c", count: 300)) })
        let big: [String: DeckValue] = [
            "text": .string(String(repeating: "t", count: 3000)), "altText": .string(String(repeating: "a", count: 1000)),
            "fill": .string(String(repeating: "f", count: 2000)), "media": .string(String(repeating: "m", count: 2000)),
            "table": .object(["cells": .array(Array(repeating: row, count: 50))]),
            "chart": .object(["categories": .array((0..<50).map { DeckValue.string(String(repeating: "k", count: 150) + "\($0)") })]),
        ]
        let read = SlidesAsk.slideRead(.object(["index": .number(0), "shapes": .array([shape(1, big), shape(2, big), shape(3, big)])]))
        XCTAssertLessThanOrEqual(read.utf16.count, SlidesAsk.readCap)
        let parsed = try parse(read)
        XCTAssertEqual(parsed["objects"].array.map { $0["cut"] }, [.null, .bool(true), .bool(true)])
        XCTAssertEqual(parsed["note"].text, "Showing all 3 objects; 2 of them show only id, name, kind and box (\"cut\": true).")
    }
}
