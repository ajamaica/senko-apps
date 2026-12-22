import XCTest
@testable import Senko

/// Ask Senko in Videos, the pure parts (plan 2026-10-21 V5 Task 2): the shared prompt texts word for word, the scope, the
/// first message and the outline against src/shared/videos/ask-cases.json, the refused ids and the edit batch's parsing.
/// Android twin: videos/ask/VideosAskTest.kt.
final class VideosAskTests: XCTestCase {
    private func prompts() throws -> DeckValue { try SlidesSharedCases.json("shared/videos/agent-prompts.json") }
    private func cases() throws -> DeckValue { try SlidesSharedCases.json("shared/videos/ask-cases.json") }
    private func keys(_ value: DeckValue) -> Set<String> {
        if case .object(let object) = value { return Set(object.keys.filter { !$0.hasPrefix("_") }) }
        return []
    }
    /// A shared-file value as the engine's JSON (fixture snapshots are plain JSON).
    private func video(_ value: DeckValue) throws -> VideoJSON {
        try JSONDecoder().decode(VideoJSON.self, from: JSONEncoder().encode(value))
    }

    // MARK: Prompts

    func testPromptsMatchSharedJSON() throws {
        let f = try prompts()
        XCTAssertEqual(keys(f), ["askSystemPrompt", "askTool", "askFirstMessage", "askOutline", "intrinsicEffects", "notes", "refusals"])
        XCTAssertEqual(f["askSystemPrompt"].text, VideosAsk.systemPrompt)
        let spec = f["askTool"], tool = VideosAsk.tool
        XCTAssertEqual(spec["name"].text, VideosAsk.toolName)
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

        let message: [String: String] = [
            "project": VideosAsk.projectLine, "format": VideosAsk.formatLine, "playhead": VideosAsk.playheadLine,
            "scopeTitle": VideosAsk.scopeTitleLine, "scopeClip": VideosAsk.scopeClipLine, "scopeRange": VideosAsk.scopeRangeLine,
            "scopeClips": VideosAsk.scopeClipsLine, "scopeClipsItem": VideosAsk.scopeClipsItem, "scopeClipsMore": VideosAsk.scopeClipsMore,
            "scopeSequence": VideosAsk.scopeSequenceLine, "clips": VideosAsk.clipsLine, "noClips": VideosAsk.noClipsLine,
            "clipItem": VideosAsk.clipItem, "clipEffects": VideosAsk.clipEffects, "clipTransitions": VideosAsk.clipTransitions,
            "titleEffect": VideosAsk.titleEffect, "transitionIn": VideosAsk.transitionIn, "transitionOut": VideosAsk.transitionOut,
            "listSeparator": VideosAsk.listSeparator, "clipMore": VideosAsk.clipMore, "request": VideosAsk.requestLine,
        ]
        XCTAssertEqual(keys(f["askFirstMessage"]), Set(message.keys))
        for (key, mine) in message { XCTAssertEqual(f["askFirstMessage"][key].text, mine, key) }
        let outline: [String: String] = [
            "inOut": VideosAsk.inOutLine, "track": VideosAsk.trackLine, "trackLocked": VideosAsk.trackLocked,
            "trackOff": VideosAsk.trackOff, "trackMuted": VideosAsk.trackMuted,
            "media": VideosAsk.mediaLine, "mediaItem": VideosAsk.mediaItem, "mediaLength": VideosAsk.mediaLength,
            "mediaBin": VideosAsk.mediaBin, "mediaUnused": VideosAsk.mediaUnused, "mediaMore": VideosAsk.mediaMore,
            "markers": VideosAsk.markersLine, "markerItem": VideosAsk.markerItem, "markerEnd": VideosAsk.markerEnd,
            "markerText": VideosAsk.markerText, "markerMore": VideosAsk.markerMore,
        ]
        XCTAssertEqual(keys(f["askOutline"]), Set(outline.keys))
        for (key, mine) in outline { XCTAssertEqual(f["askOutline"][key].text, mine, key) }
        XCTAssertEqual(Set(f["intrinsicEffects"].array.map(\.text)), VideosAsk.intrinsicEffects)
        let notes: [String: String] = ["outlineCut": VideosAsk.Note.outlineCut, "commandsCut": VideosAsk.Note.commandsCut,
                                       "commandNames": VideosAsk.Note.commandNames, "outputsCut": VideosAsk.Note.outputsCut,
                                       "inspectCut": VideosAsk.Note.inspectCut]
        XCTAssertEqual(keys(f["notes"]), Set(notes.keys))
        for (key, mine) in notes { XCTAssertEqual(f["notes"][key].text, mine, key) }
        let refusals: [String: String] = [
            "unknownTool": VideosAsk.Refusal.unknownTool, "badCommands": VideosAsk.Refusal.badCommands,
            "notAllowed": VideosAsk.Refusal.notAllowed, "editFailed": VideosAsk.Refusal.editFailed,
            "inspectFailed": VideosAsk.Refusal.inspectFailed, "staleRetry": VideosAsk.Refusal.staleRetry, "staleStop": VideosAsk.Refusal.staleStop,
        ]
        XCTAssertEqual(keys(f["refusals"]), Set(refusals.keys))
        for (key, mine) in refusals { XCTAssertEqual(f["refusals"][key].text, mine, key) }
        // The prompt's required content (the JSON comparison alone would not notice a phrase dropped from both).
        for phrase in ["only through the senko_videos", "can't make new media", "Scope line", "don't delete clips, titles or tracks", "{\"seconds\":2}", "timeline.select", "one step the user can undo"] {
            XCTAssertTrue(VideosAsk.systemPrompt.contains(phrase), phrase)
        }
        XCTAssertEqual(VideosAsk.maxTurns, 8)
        XCTAssertEqual(VideosAsk.readCap, 24_000)
        XCTAssertEqual(VideosAsk.clipCap, 40)
    }

    // MARK: Scope and first message (shared cases)

    private func target(_ value: DeckValue) -> VideoPreviewTarget? {
        let clip = Int64(value["clip"].number)
        switch value["kind"].text {
        case "layer": return .layer(clip: clip, layer: Int(value["layer"].number))
        case "clip": return .clip(clip)
        case "mask": return .mask(clip: clip, effect: Int(value["effect"].number), mask: Int(value["mask"].number))
        case "point": return .point(clip: clip, effect: Int(value["effect"].number), param: value["param"].text)
        default: return nil
        }
    }

    private func scope(_ value: DeckValue) -> VideosAskScope {
        switch value["kind"].text {
        case "title": return .title(VideoTitleTarget(clip: Int64(value["clip"].number), layer: Int(value["layer"].number)), text: value["text"].text)
        case "clip": return .clip(id: Int64(value["id"].number), name: value["name"].text)
        case "clips": return .clips(value["clips"].array.map { .init(id: Int64($0["id"].number), name: $0["name"].text) })
        case "range": return .range(in: Int64(value["in"].number), out: Int64(value["out"].number))
        default: return .sequence
        }
    }

    /// The case's snapshot with its selection.
    private func snapshot(_ file: DeckValue, _ item: DeckValue) throws -> VideoJSON {
        var snapshot = try video(file["snapshots"][item["snapshot"].text]).object
        var sequence = snapshot["sequence"]?.object ?? [:]
        sequence["selection"] = try video(item["selection"])
        snapshot["sequence"] = .object(sequence)
        return .object(snapshot)
    }

    func testScopeMatchesSharedCases() throws {
        let file = try cases()
        XCTAssertFalse(file["cases"].array.isEmpty)
        for item in file["cases"].array {
            let snapshot = try snapshot(file, item)
            let got = VideosAsk.scope(snapshot: snapshot, previewTarget: target(item["previewTarget"]), chipOn: item["chipOn"] == .bool(true))
            XCTAssertEqual(got, scope(item["scope"]), item["name"].text)
        }
    }

    func testBatchSelectionMatchesSharedCases() throws {
        let file = try cases()
        let pinned = file["cases"].array.filter { $0["batchSelection"] != .null }
        XCTAssertFalse(pinned.isEmpty)
        for item in pinned {
            let got = VideosAsk.batchSelection(snapshot: try snapshot(file, item), scope: scope(item["scope"]))
            XCTAssertEqual(got, item["batchSelection"].array.map { Int64($0.number) }, item["name"].text)
        }
    }

    func testFirstMessageMatchesSharedCases() throws {
        let file = try cases()
        for item in file["cases"].array {
            let snapshot = try snapshot(file, item)
            let message = VideosAsk.firstMessage(snapshot: snapshot, scope: scope(item["scope"]), request: item["request"].text)
            XCTAssertEqual(message, item["firstMessage"].text, item["name"].text)
        }
    }

    func testOutlineMatchesSharedCases() throws {
        let file = try cases()
        guard case .object(let outlines) = file["outlines"] else { return XCTFail("outlines") }
        XCTAssertFalse(outlines.isEmpty)
        for (name, expected) in outlines {
            XCTAssertEqual(VideosAsk.outline(snapshot: try video(file["snapshots"][name])), expected.text, name)
        }
    }

    /// Title > clip > range > sequence; the chip off is always the whole sequence (plan ruling 2).
    func testScopePriority() throws {
        let file = try cases()
        let main = try video(file["snapshots"]["main"])
        func with(selection: [Int64]) -> VideoJSON {
            var snapshot = main.object, sequence = snapshot["sequence"]?.object ?? [:]
            sequence["selection"] = .array(selection.map(VideoJSON.integer))
            snapshot["sequence"] = .object(sequence)
            return .object(snapshot)
        }
        let title = VideosAsk.scope(snapshot: with(selection: [12]), previewTarget: .layer(clip: 20, layer: 1), chipOn: true)
        XCTAssertEqual(title, .title(VideoTitleTarget(clip: 20, layer: 1), text: "Day one\nat the beach"))
        XCTAssertEqual(VideosAsk.scope(snapshot: with(selection: [12]), previewTarget: nil, chipOn: true), .clip(id: 12, name: "Sunset.mov"))
        XCTAssertEqual(VideosAsk.scope(snapshot: with(selection: []), previewTarget: nil, chipOn: true), .range(in: 30, out: 120))
        var unmarked = with(selection: []).object
        unmarked["inPoint"] = .null; unmarked["outPoint"] = .null
        XCTAssertEqual(VideosAsk.scope(snapshot: .object(unmarked), previewTarget: nil, chipOn: true), .sequence)
        XCTAssertEqual(VideosAsk.scope(snapshot: with(selection: [12]), previewTarget: .layer(clip: 20, layer: 1), chipOn: false), .sequence)
        XCTAssertEqual(VideosAsk.scope(snapshot: with(selection: [12]), previewTarget: nil, chipOn: false), .sequence)
    }

    // MARK: Outline

    /// 200 clips with long names and effects: the outline stays within readCap and ends with the cut note.
    func testOutlineCapsWithNote() {
        let long = String(repeating: "Ä", count: 140)
        let effects: [VideoJSON] = ["motion", "gaussian_blur", "black_white", "lumetri"].map { (name: String) -> VideoJSON in
            VideoJSON.object(["effect": .string(name)])
        }
        let items: [VideoJSON] = (0..<200).map { (n: Int) -> VideoJSON in
            var item: [String: VideoJSON] = ["clip": .integer(Int64(1_000 + n)), "name": .string("\(long) \(n).mov")]
            item["startFrame"] = .integer(Int64(n * 30))
            item["endFrame"] = .integer(Int64(n * 30 + 30))
            item["effects"] = .array(effects)
            return .object(item)
        }
        let snapshot = VideoJSON.object([
            "project": .object(["name": .string("Big")]), "inPoint": .null, "outPoint": .null,
            "sequence": .object([
                "settings": .object(["width": .integer(1920), "height": .integer(1080), "frame_rate": .object(["num": .integer(25), "den": .integer(1)])]),
                "durationFrames": .integer(6_000), "playhead": .integer(0), "selection": .array([]),
                "video": .array([.object(["name": .string("Video 1"), "items": .array(items), "transitions": .array([])])]), "audio": .array([])]),
        ])
        let outline = VideosAsk.outline(snapshot: snapshot)
        XCTAssertLessThanOrEqual(outline.utf16.count, VideosAsk.readCap)
        XCTAssertGreaterThan(outline.utf16.count, VideosAsk.readCap - 400, "fills the cap before cutting")
        let shown = outline.components(separatedBy: "\n- clip ").count - 1
        XCTAssertGreaterThan(shown, 0)
        XCTAssertLessThan(shown, 200)
        XCTAssertTrue(outline.hasSuffix("Showing clips 1-\(shown) of 200; the rest didn't fit."), String(outline.suffix(120)))
    }

    // MARK: Commands

    private func command(_ id: String, label: String = "", enabled: Bool = true, supported: Bool = true, fields: [VideoField] = []) -> VideoCommand {
        VideoCommand(id: id, label: label.isEmpty ? id : label, supported: supported, enabled: enabled, reason: enabled ? nil : "No clip selected", fields: fields)
    }

    /// ask-cases.json `commands`: the registry in, the exact JSON out (names only past readCap, escaping, cuts).
    func testCommandsMatchSharedCases() throws {
        let file = try cases()
        XCTAssertFalse(file["commands"].array.isEmpty)
        for item in file["commands"].array {
            let registry = try JSONDecoder().decode([VideoCommand].self, from: JSONEncoder().encode(item["registry"]))
            let filter: String? = item["filter"] == .null ? nil : item["filter"].text
            XCTAssertEqual(VideosAsk.commands(registry, filter: filter), item["output"].text, item["name"].text)
        }
    }

    /// The text rules on their own (agent-prompts.json `_textRule`).
    func testTextRules() {
        XCTAssertEqual(VideosAsk.oneLine("a\r\n\r\nb  "), "a b")
        XCTAssertEqual(VideosAsk.oneLine("\n\u{2028}x\u{85}\u{0B}y\r"), "x y")
        XCTAssertEqual(VideosAsk.oneLine(" \ttab "), "\ttab")
        // U+0020 is trimmed by scalar: a combining mark after a leading space stays, the space goes.
        XCTAssertEqual(Array(VideosAsk.oneLine(" \u{301}x ").unicodeScalars), Array("\u{301}x".unicodeScalars))
        XCTAssertEqual(Array(VideosAsk.oneLine("x\u{301} ").unicodeScalars), Array("x\u{301}".unicodeScalars))
        XCTAssertEqual(Array(VideosAsk.oneLine("y \u{301}").unicodeScalars), Array("y \u{301}".unicodeScalars))
        XCTAssertEqual(VideosAsk.oneLine(" \n "), "")
        XCTAssertEqual(VideosAsk.mediaName("6f9619ff-8b86-d011-b42d-00c04fc964ff__A__B"), "A__B")
        XCTAssertEqual(VideosAsk.mediaName("6F9619FF-8B86-D011-B42D-00C04FC964FF__"), "")
        XCTAssertEqual(VideosAsk.mediaName("6F9619FF08B86-D011-B42D-00C04FC964FF__A"), "6F9619FF08B86-D011-B42D-00C04FC964FF__A")
        XCTAssertEqual(VideosAsk.mediaName("6G9619FF-8B86-D011-B42D-00C04FC964FF__A"), "6G9619FF-8B86-D011-B42D-00C04FC964FF__A")
        XCTAssertEqual(VideosAsk.mediaName("6F9619FF-8B86-D011-B42D-00C04FC964FF_A"), "6F9619FF-8B86-D011-B42D-00C04FC964FF_A")
        XCTAssertEqual(VideosAsk.name(String(repeating: "A", count: 99) + "😀"), String(repeating: "A", count: 99) + "…")
        XCTAssertEqual(VideosAsk.title(String(repeating: "T", count: 80)), String(repeating: "T", count: 80))
    }

    func testCommandsFilterAllowedAndCap() throws {
        let field = VideoField(name: "clips", kind: "clipList", optional: false, choices: [], children: [], defaultValue: .null)
        let effect = VideoField(name: "effect", kind: "choice", optional: true, choices: ["blur", "tint"], children: [], defaultValue: .null)
        var list = [command("edit.undo"), command("file.newBin"), command("history.list"), command("multicam.switchAngle"),
                    command("effects.apply", label: "Add effect", fields: [field, effect]), command("timeline.razor", enabled: false),
                    command("clip.hidden", supported: false)]
        let small = try JSONDecoder().decode(VideoJSON.self, from: Data(VideosAsk.commands(list, filter: nil).utf8))
        XCTAssertEqual(small["commands"].array.map { $0["id"].text }, ["effects.apply", "timeline.razor"])
        XCTAssertEqual(small["commands"].array[0]["fields"].text, "clips: clipList, effect: choice? (blur|tint)")
        XCTAssertEqual(small["commands"].array[1]["reason"].text, "No clip selected")
        XCTAssertEqual(small["note"], .null)
        let filtered = try JSONDecoder().decode(VideoJSON.self, from: Data(VideosAsk.commands(list, filter: " ADD ").utf8))
        XCTAssertEqual(filtered["commands"].array.map { $0["id"].text }, ["effects.apply"], "the filter matches labels in any case")
        let decomposed = [command("effects.look", label: "Cafe\u{301} look")]
        let byScalar = try JSONDecoder().decode(VideoJSON.self, from: Data(VideosAsk.commands(decomposed, filter: "cafe").utf8))
        XCTAssertEqual(byScalar["commands"].array.map { $0["id"].text }, ["effects.look"], "the filter matches by scalar, not Character")

        // More than fit with their fields: every name is still there, by group.
        list = (0..<400).map { command("timeline.op\($0)", fields: [field, effect]) } + [command("markers.add"), command("markers.clear")]
        let big = try JSONDecoder().decode(VideoJSON.self, from: Data(VideosAsk.commands(list, filter: nil).utf8))
        XCTAssertEqual(big["commands"].array.map(\.text), ["markers: add clear", "timeline: " + (0..<400).map { "op\($0)" }.joined(separator: " ")])
        XCTAssertEqual(big["note"].text, "Names only, grouped by how their ids start (group.name): 402 commands. Use filter to get their fields.")
    }

    // MARK: Allowed ids and the edit batch

    func testAllowedRefusesHistoryUndoAndFile() {
        for id in ["edit.undo", "edit.redo", "edit.purge", " Edit.Undo ", "\u{2003}edit.redo\n", "file.\u{301}x", "history.\u{301}x", "senko.\u{301}x", "history.jump", "history.list", "file.newBin", "senko.anything",
                   "project.rename", "record.start", "multicam.switchAngle"] {
            XCTAssertFalse(VideosAsk.allowed(id), id)
        }
        for id in ["timeline.razor", "effects.apply", "graphics.setText", "edit.clear", "sequence.addEdit", "mixer.setStrip", "edit.purgeless"] {
            XCTAssertTrue(VideosAsk.allowed(id), id)
        }
    }

    func testParseEditRejectsEmptyAndOver100() throws {
        func refusal(_ args: [String: Any]) -> VideosAsk.Refusal? {
            do { _ = try VideosAsk.parseEdit(args); return nil } catch { return error as? VideosAsk.Refusal }
        }
        let bad = VideosAsk.Refusal(code: "invalid", message: VideosAsk.Refusal.badCommands)
        XCTAssertEqual(refusal([:]), bad)
        XCTAssertEqual(refusal(["commands": "[]"]), bad)
        XCTAssertEqual(refusal(["commands": [Any]()]), bad)
        XCTAssertEqual(refusal(["commands": "not json"]), bad)
        XCTAssertEqual(refusal(["commands": [["params": [:]]]]), bad, "an id is required")
        XCTAssertEqual(refusal(["commands": [["id": "timeline.razor", "params": [1, 2]]]]), bad, "params is an object")
        let over = Array(repeating: ["id": "timeline.razor"], count: 101)
        XCTAssertEqual(refusal(["commands": over]), bad)
        XCTAssertEqual(refusal(["commands": [["id": "timeline.razor"], ["id": "edit.undo"]]]),
                       VideosAsk.Refusal(code: "not_allowed", message: "edit.undo isn't available here. Use the editing commands that commands lists."))

        let hundred = try VideosAsk.parseEdit(["commands": Array(repeating: ["id": "timeline.razor"], count: 100)])
        XCTAssertEqual(hundred.count, 100)
        let steps = try VideosAsk.parseEdit(["commands": #"[{"id":"effects.apply","params":{"clips":[12],"effect":"gaussian_blur"}},{"id":"sequence.addEdit","params":null}]"#])
        XCTAssertEqual(steps, [
            VideoCommandStep(id: "effects.apply", params: ["clips": .array([.integer(12)]), "effect": .string("gaussian_blur")]),
            VideoCommandStep(id: "sequence.addEdit", params: [:]),
        ])
        let batch = VideosAsk.batch(steps)
        XCTAssertEqual(batch["op"], .string("batch"))
        XCTAssertEqual(batch["label"], .string("Senko Edit"))
        XCTAssertEqual(batch["commands"]?.array.map { $0["id"].text }, ["effects.apply", "sequence.addEdit"])
        XCTAssertEqual(batch["commands"]?.array.last?["params"], .object([:]))
        XCTAssertNil(batch["ask"], "the editor's own batches are not Ask's")
        let asked = VideosAsk.batch(steps, selection: [12, 11])
        XCTAssertEqual(asked["ask"], .bool(true))
        XCTAssertEqual(asked["selection"], .array([.integer(12), .integer(11)]))
        XCTAssertEqual(VideosAsk.batch(steps, selection: [])["selection"], .array([]), "nothing selected is said too")
    }

    // MARK: Inspect and outputs

    func testInspectTakesAClipOrAnEffect() {
        XCTAssertEqual(VideosAsk.inspect(["clip": 12]), ["op": .string("askInspect"), "clip": .integer(12)])
        XCTAssertEqual(VideosAsk.inspect(["clip": "12"]), ["op": .string("askInspect"), "clip": .integer(12)])
        XCTAssertEqual(VideosAsk.inspect(["clip": 12, "effect": "tint"]), ["op": .string("askInspect"), "effect": .string("tint")])
        XCTAssertEqual(VideosAsk.inspect([:]), ["op": .string("askInspect")])
        let long = VideosAsk.inspected(.object(["a": .string(String(repeating: "x", count: 30_000))]))
        XCTAssertLessThanOrEqual(long.utf16.count, VideosAsk.readCap)
        XCTAssertTrue(long.hasSuffix("…\n" + VideosAsk.Note.inspectCut))
    }

    /// A long output is cut and said to be; it never takes the others with it.
    func testLongOutputsAreCutWithANote() throws {
        func outputs(_ list: [VideoJSON]) throws -> VideoJSON {
            let text = VideosAsk.edited(list, changed: true)
            XCTAssertLessThanOrEqual(text.utf16.count, VideosAsk.readCap)
            return try JSONDecoder().decode(VideoJSON.self, from: Data(text.utf8))
        }
        let small = VideoJSON.object(["clip": .integer(3)]), big = VideoJSON.string(String(repeating: "x", count: 9_000))
        let short = try outputs([small, .object([:])])
        XCTAssertEqual(short["outputs"], .array([small, .object([:])]))
        XCTAssertEqual(short["note"], .null)
        let cut = try outputs([small, big, small])
        XCTAssertEqual(cut["outputs"].array.count, 3)
        XCTAssertEqual(cut["outputs"].array.last, small)
        XCTAssertEqual(cut["outputs"].array[1].text.utf16.count, VideosAsk.outputCap + 1)
        XCTAssertEqual(cut["note"].text, VideosAsk.Note.outputsCut)
        let many = try outputs(Array(repeating: big, count: 10))
        XCTAssertEqual(many["outputs"].array.count, 3)
        XCTAssertEqual(many["note"].text, VideosAsk.Note.outputsCut)
    }
}
