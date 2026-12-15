import Foundation

/// Ask Senko in Slides (spec 2026-10-15 §3): the prompt, the `senko_slides` and `senko_image` tools, the first message and the
/// texts the model reads, word for word src/shared/decks/agent-prompts.json (SlidesAskTests compares them); and the pure parts
/// of a request: one-pass filling, capped reads, the command check, the image arguments and the selection chip.
/// Android twin: decks/ask/SlidesAsk.kt.
enum SlidesAsk {
    static let toolName = "senko_slides"
    static let imageToolName = "senko_image"
    /// Model turns per request (tool calls and their results included).
    static let maxTurns = 8
    /// The most UTF-16 units a read gives the model (see `size`); longer reads are cut and say so (plan ruling 9).
    static let readCap = 24_000
    static let sizes = ["1536x1024", "1024x1024", "1024x1536"]
    static let qualities = ["auto", "low", "medium", "high"]

    static let systemPrompt = """
        You are Senko, helping inside the Slides editor. The user is looking at a presentation and asks about it or asks for a
        change. Answer briefly in plain text, in the user's language. Use the senko_slides tool on this presentation only:
        - outline: every slide's number, id, layout, title, object count and whether it has notes.
        - read: one slide's objects (id, kind, name, box in points, text, fill) by its number, 1 for the first. Reads are
          capped; the output says when it was cut.
        - tools: the editing commands you may use and their parameters (filter narrows them, such as "shape" or "slide").
        - edit: commands, a JSON array of DeckCraft editing commands {"id","params"}, such as
          [{"id":"insert.textBox","params":{"text":"Q3 in numbers","rect":[60,40,600,80]}}] or
          [{"id":"shape.fill","params":{"id":12,"color":"#1F4E79"}}]. Name objects by id. slide.go {"index"} (0 for the
          first slide) picks the slide the next commands act on. The batch is applied all or nothing.
        Use senko_image to make a picture (prompt, size, quality, slide). It is placed on the slide and you get its id and box,
        so you can move, size or send it back with edit. Pictures only come from senko_image;
        insert.picture and the clipboard, file, window and view commands are not available.
        Each request stands alone: you won't see earlier requests or your replies, and the user can't answer a question
        within this one. If a request is unclear, take the safest reading and say what you assumed, or say in one sentence what
        you need and change nothing.
        Read before you edit. Everything you change for one request is one step the user can undo. When you change the deck,
        say in one or two sentences what you changed. Don't paste the slides back.
        """

    static let tool = AgentToolDefinition(
        name: toolName,
        description: "Read or edit the presentation open in this editor. action is outline, read, tools or edit.", // l10n-ok: said to the model
        parameters: [
            "action": AgentToolParam(type: .string, description: "outline, read, tools or edit", enumValues: ["outline", "read", "tools", "edit"]),
            "slide": AgentToolParam(type: .integer, description: "read: the slide's number, 1 for the first (default: the current slide)"),
            "filter": AgentToolParam(type: .string, description: "tools: only commands whose id or name contains this"),
            "commands": AgentToolParam(type: .string, description: "edit: a JSON array of {\"id\",\"params\"} DeckCraft commands"),
        ],
        required: ["action"], propertyOrdering: ["action", "slide", "filter", "commands"])

    static let imageTool = AgentToolDefinition(
        name: imageToolName,
        description: "Make a picture with Senko Images and place it on a slide. Returns the picture's id and box.",
        parameters: [
            "prompt": AgentToolParam(type: .string, description: "what the picture shows"),
            "size": AgentToolParam(type: .string, description: "1536x1024 (default, wide), 1024x1024 or 1024x1536", enumValues: sizes),
            "quality": AgentToolParam(type: .string, description: "auto (default), low, medium or high", enumValues: qualities),
            "slide": AgentToolParam(type: .integer, description: "the slide's number, 1 for the first (default: the current slide)"),
        ],
        required: ["prompt"], propertyOrdering: ["prompt", "size", "quality", "slide"])

    // The first message's parts (agent-prompts.json `askFirstMessage`), in this order: deck, slides, current (with slides),
    // selection (with the chip; at most selectionCap objects, then selectionMore), then currentRead, readFailed or emptyDeck, then request.
    static let deckLine = "Presentation: {deck}\n"
    static let slidesLine = "Slides: {count}\n"
    static let currentLine = "Current slide: {slide}\n"
    static let selectionLine = "Selected: {selection}\n"
    static let selectionItem = "{name} ({kind}, id {id})"
    static let selectionText = ": \"{text}\""
    static let selectionSeparator = "; "
    static let selectionMore = "+{count} more"
    static let currentRead = "\nThe current slide:\n{read}\n"
    static let readFailed = "\nSenko couldn't read this slide.\n"
    static let emptyDeck = "\nThe presentation has no slides.\n"
    static let requestLine = "\nRequest: {request}"

    /// What a cut read says (agent-prompts.json `notes`).
    enum Note {
        static let outlineCut = "Showing slides 1-{shown} of {count}. Read a slide by its number for its objects."
        static let readCut = "Showing objects 1-{shown} of {count}; the rest didn't fit."
        /// Every object is listed, but `cut` of them only as id, name, kind and box.
        static let readSummarized = "Showing all {count} objects; {cut} of them show only id, name, kind and box (\"cut\": true)."
        static let toolsCut = "Showing {shown} of {count} commands; use filter to narrow them."
    }

    /// A refused call: the tool result `{code, message}` the model reads (agent-prompts.json `refusals`).
    struct Refusal: Error, Equatable {
        let code: String
        let message: String
        var json: String { DocsCommand.json(["code": code, "message": message], compact: true) ?? message }

        static let unknownTool = "Use senko_slides with action outline, read, tools or edit, or senko_image."
        static let badCommands = "commands must be a JSON array of 1-100 {\"id\",\"params\"} editing commands."
        static let notAllowed = "{id} isn't available here. Use the editing commands from tools."
        static let noSlide = "There is no slide {slide} (1 is the first). The presentation has {count}."
        static let staleRetry = "The presentation changed since you last read it. Read it again (outline or read), then retry once."
        static let staleStop = "The presentation keeps changing. Stop editing and tell the user." // l10n-ok: said to the model
        static let badPrompt = "prompt must say what the picture shows (at most 4000 characters)."
        static let imageUnavailable = "Senko Images needs a Senko account with picture credits. Tell the user; don't retry."
        static let imageFailed = "The picture couldn't be made: {message}. Nothing was added. Tell the user; don't retry."
    }

    /// `{key}` → `values[key]` in one pass: a filled-in value is never scanned again, so braces in a deck name, a read or
    /// the user's request stay as they are (Review Focus 4). Unknown keys stay as written.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        var out = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            let afterOpen = rest.index(after: open)
            if let close = rest[afterOpen...].firstIndex(of: "}"), let value = values[String(rest[afterOpen..<close])] {
                out += value
                rest = rest[rest.index(after: close)...]
            } else {
                out.append("{")
                rest = rest[afterOpen...]
            }
        }
        return out + rest
    }

    /// Compact JSON with sorted keys, as the model reads every result.
    static func text(_ value: DeckValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// The current slide's read for the first message.
    enum Read: Equatable {
        case slide(String)
        /// The read failed: the model is told so, never that the deck is empty.
        case failed
        case noSlides
    }

    /// The first message (spec §3.2): the deck, its slide count, the current slide (1 for the first), the chip's objects and
    /// a capped read of the current slide, then the request, filled last.
    static func message(deck: String, slideCount: Int, current: Int?, selection: [DeckValue], read: Read, request: String) -> String {
        var text = fill(deckLine, ["deck": deck]) + fill(slidesLine, ["count": String(slideCount)])
        if let current { text += fill(currentLine, ["slide": String(current)]) }
        if !selection.isEmpty { text += fill(selectionLine, ["selection": selectionList(selection)]) }
        switch read {
        case .slide(let json): text += fill(currentRead, ["read": json])
        case .failed: text += readFailed
        case .noSlides: text += emptyDeck
        }
        return text + fill(requestLine, ["request": request])
    }

    /// `Title 1 (text, id 5): "Q3 results"; Picture 2 (picture, id 9)`: the chip's objects as the first message names them.
    /// At most `selectionCap` objects are named (names cut to 100 units); the rest are counted with `selectionMore`.
    static func selectionList(_ shapes: [DeckValue]) -> String {
        var items = shapes.prefix(selectionCap).map { shape in
            var item = fill(selectionItem, ["name": cut(shape["name"].text, 100), "kind": shape["kind"].text, "id": String(Int(shape["id"].number))])
            let excerpt = excerpt(shape["text"].text)
            if !excerpt.isEmpty { item += fill(selectionText, ["text": excerpt]) }
            return item
        }
        if shapes.count > selectionCap { items.append(fill(selectionMore, ["count": String(shapes.count - selectionCap)])) }
        return items.joined(separator: selectionSeparator)
    }

    /// One line of at most `limit` UTF-16 units (and an ellipsis when cut).
    static func excerpt(_ text: String, limit: Int = 80) -> String {
        cut(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces), limit)
    }

    // MARK: - Capped reads

    /// Every cap counts UTF-16 units (`String.utf16.count`), as Kotlin's `String.length` does, so both apps cut at the
    /// same place; the caps on `outline`, `read` and `tools` are measured on the compact JSON the model gets.
    static func size(_ text: String) -> Int { text.utf16.count }

    /// The longest prefix of whole code points within `limit` UTF-16 units, and "…" when cut (a surrogate pair is never split).
    static func cut(_ text: String, _ limit: Int) -> String {
        guard size(text) > limit else { return text }
        var units = 0
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let width = scalar.utf16.count
            if units + width > limit { break }
            units += width
            kept.append(scalar)
        }
        return String(kept) + "…"
    }

    /// A string value cut to `limit` units; anything else unchanged.
    static func cut(_ value: DeckValue, _ limit: Int) -> DeckValue {
        if case .string(let string) = value { return .string(cut(string, limit)) }
        return value
    }

    /// A string cut to `limit` units; any other value whose JSON is longer than `limit` becomes that JSON, cut, as a string.
    static func fit(_ value: DeckValue, _ limit: Int) -> DeckValue {
        if case .string = value { return cut(value, limit) }
        let json = text(value)
        return size(json) <= limit ? value : .string(cut(json, limit))
    }

    /// Caps inside a read (plan ruling 9) and on the names around it, in UTF-16 units.
    enum Cap {
        static let text = 2000, notes = 4000, title = 500, name = 200, altText = 500, value = 1000
        static let tableRows = 50, tableCols = 20, cell = 200, table = 8000
        static let chartItems = 50, chartSeries = 20, chart = 4000
        static let params = 500
        /// An object's id (a number) and box ([x, y, w, h]) are short; these only bound a malformed reply.
        static let id = 50, box = 200
    }

    /// The most objects the first message names from the chip.
    static let selectionCap = 20

    /// `outline`: every slide's number, id, layout, title, object count and notes flag, from agentRead's "inspect" reply
    /// (its `document.document`), capped at readCap with Note.outlineCut. Titles and layouts are cut to 200 units.
    static func outline(_ inspected: DeckValue) -> String {
        let document = inspected["document"]["document"]
        let slides = document["slides"].array
        var out: [String: DeckValue] = ["count": .number(Double(slides.count))]
        if !slides.isEmpty { out["current"] = .number(document["selection"]["slide"].number + 1) }
        var rows: [DeckValue] = []
        var used = size(text(.object(out))) + 200
        for slide in slides {
            var row: [String: DeckValue] = ["slide": .number(slide["index"].number + 1), "id": slide["id"], "layout": cut(slide["layout"], Cap.name),
                                            "title": cut(slide["title"], Cap.name), "objects": slide["shapes"], "notes": .bool(!slide["notes"].text.isEmpty)]
            if slide["hidden"].flag { row["hidden"] = .bool(true) }
            let entry = DeckValue.object(row)
            used += size(text(entry)) + 1
            if used > readCap { break }
            rows.append(entry)
        }
        return capped(out, list: "slides", rows) { kept in
            kept.count < slides.count ? fill(Note.outlineCut, ["shown": String(kept.count), "count": String(slides.count)]) : nil
        }
    }

    /// `out` with `rows` under `key`, and `note(rows)` when it gives one; rows are dropped from the end until the whole JSON
    /// is within readCap (the last guard: the loops only estimate), and the note is made again for the rows kept.
    static func capped(_ out: [String: DeckValue], list key: String, _ rows: [DeckValue], note: ([DeckValue]) -> String?) -> String {
        var rows = rows
        while true {
            var next = out
            next[key] = .array(rows)
            if let note = note(rows) { next["note"] = .string(note) }
            let json = text(.object(next))
            if size(json) <= readCap || rows.isEmpty { return json }
            rows.removeLast()
        }
    }

    /// What `read` keeps of each object summary.
    static let objectKeys = ["id", "name", "kind", "box", "rotation", "placeholder", "preset", "text", "fill", "hidden", "altText", "table", "chart", "media"]

    /// `read`: one slide (a `slide.inspect` reply) with its objects' ids, kinds, names, boxes, text and fills, capped at
    /// readCap. Every field is cut (Cap), so one object always fits; an object that doesn't fit what is left becomes its
    /// summary (`id`, `name`, `kind`, `box`, `"cut": true`) and the objects after it are still listed. Note.readCut when
    /// objects were left out, else Note.readSummarized when some are summaries.
    static func slideRead(_ slide: DeckValue) -> String {
        let shapes = slide["shapes"].array
        var out: [String: DeckValue] = ["slide": .number(slide["index"].number + 1), "id": slide["id"], "layout": cut(slide["layout"], Cap.name),
                                        "title": cut(slide["title"], Cap.title), "background": fit(cut(slide["background"], Cap.value), Cap.value)]
        if !slide["notes"].text.isEmpty { out["notes"] = .string(cut(slide["notes"].text, Cap.notes)) }
        if slide["hidden"].flag { out["hidden"] = .bool(true) }
        var objects: [DeckValue] = []
        var used = size(text(.object(out))) + 200
        for shape in shapes {
            let full = object(shape)
            let fullSize = size(text(full)) + 1
            if used + fullSize <= readCap {
                used += fullSize
                objects.append(full)
                continue
            }
            let short = summary(shape)
            let shortSize = size(text(short)) + 1
            if used + shortSize > readCap { break }
            used += shortSize
            objects.append(short)
        }
        return capped(out, list: "objects", objects) { kept in
            if kept.count < shapes.count { return fill(Note.readCut, ["shown": String(kept.count), "count": String(shapes.count)]) }
            let summarized = kept.filter { $0["cut"] == .bool(true) }.count
            return summarized > 0 ? fill(Note.readSummarized, ["count": String(shapes.count), "cut": String(summarized)]) : nil
        }
    }

    /// One object of a read, every field cut (Cap).
    static func object(_ shape: DeckValue) -> DeckValue {
        var object: [String: DeckValue] = [:]
        for key in objectKeys where shape[key] != .null { object[key] = shape[key] }
        if object["rotation"] == .number(0) { object["rotation"] = nil }
        for (key, limit) in [("name", Cap.name), ("text", Cap.text), ("altText", Cap.altText), ("placeholder", Cap.name),
                             ("preset", Cap.name), ("kind", Cap.name)] {
            if let value = object[key] { object[key] = cut(value, limit) }
        }
        for (key, limit) in [("id", Cap.id), ("box", Cap.box)] {
            if let value = object[key] { object[key] = fit(value, limit) }
        }
        for key in ["fill", "media"] {
            if let value = object[key] { object[key] = fit(cut(value, Cap.value), Cap.value) }
        }
        if case .object(var table)? = object["table"] {
            var rows: [DeckValue] = (table["cells"] ?? .null).array.prefix(Cap.tableRows).map { row in
                DeckValue.array(row.array.prefix(Cap.tableCols).map { DeckValue.string(cut($0.text, Cap.cell)) })
            }
            table["cells"] = .array(rows)
            while rows.count > 1, size(text(.object(table))) > Cap.table {
                rows.removeLast()
                table["cells"] = .array(rows)
            }
            object["table"] = fit(.object(table), Cap.table)
        }
        if case .object(var chart)? = object["chart"] {
            if let title = chart["title"] { chart["title"] = cut(title, Cap.name) }
            if let categories = chart["categories"] {
                chart["categories"] = .array(categories.array.prefix(Cap.chartItems).map { cut($0, Cap.cell) })
            }
            if let series = chart["series"] {
                chart["series"] = .array(series.array.prefix(Cap.chartSeries).map { one in
                    DeckValue.object(["name": cut(one["name"], Cap.cell), "values": .array(Array(one["values"].array.prefix(Cap.chartItems)))])
                })
            }
            object["chart"] = fit(.object(chart), Cap.chart)
        }
        if !shape["children"].array.isEmpty { object["children"] = .number(Double(shape["children"].array.count)) }
        return .object(object)
    }

    /// An object that didn't fit: enough to name it in an edit, and `"cut": true`.
    static func summary(_ shape: DeckValue) -> DeckValue {
        var object: [String: DeckValue] = ["id": fit(shape["id"], Cap.id), "kind": cut(shape["kind"], Cap.name), "box": fit(shape["box"], Cap.box),
                                           "cut": .bool(true)]
        if shape["name"] != .null { object["name"] = cut(shape["name"], Cap.name) }
        return .object(object)
    }

    /// Command ids Ask Senko may not run (plan ruling 6): undo and redo (the request is one step), the user's clipboard, and
    /// media by path or bytes (pictures come through senko_image); and the host-only families.
    static let refusedIDs: Set<String> = ["edit.undo", "edit.redo", "edit.cut", "edit.copy", "edit.paste", "edit.pasteText",
                                          "insert.picture", "insert.audio", "insert.video", "picture.change", "media.relink"]
    static let refusedPrefixes = ["file.", "window.", "ui.", "view."]
    /// Parameter keys no command may take from Ask, at any depth: `shape.fill` and `design.background` embed `picture` bytes, and the pinned
    /// engine reads a host file from `path` when `picture` isn't base64 text (DeckCraft `insert::media_bytes`; the engine's
    /// own `path` guard skips `design.`). Pictures come through senko_image; colors, gradients and patterns still work.
    static let refusedParams: Set<String> = ["picture", "path"]

    /// The first `refusedParams` key (any case) anywhere in `params`, through nested objects and arrays, in sorted-key
    /// depth-first order, so a later engine reading nested media is refused too.
    static func refusedKey(_ value: Any) -> String? {
        if let object = value as? [String: Any] {
            for key in object.keys.sorted() {
                if refusedParams.contains(key.lowercased()) { return key }
                if let nested = refusedKey(object[key]!) { return nested }
            }
        } else if let array = value as? [Any] {
            for item in array { if let nested = refusedKey(item) { return nested } }
        }
        return nil
    }

    /// Ids are compared trimmed and in lower case, so a spelling variant of a refused id is refused too.
    static func allowed(_ id: String) -> Bool {
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !refusedIDs.contains { $0.lowercased() == key } && !refusedPrefixes.contains { key.hasPrefix($0) }
    }

    /// `tools`: the catalog commands Ask may run (SD_COMMANDS less read-only, host-only and refused ids), whose id or label
    /// contains `filter` (any case), capped at readCap with Note.toolsCut. Ids and labels are cut to 200 units, params to 500.
    static func tools(_ commands: DeckValue, filter: String?) -> String {
        let needle = (filter ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let usable = commands.array.filter { command in
            let id = command["id"].text
            guard allowed(id), !command["readOnly"].flag, !command["hostRequired"].flag else { return false }
            return needle.isEmpty || id.lowercased().contains(needle) || command["label"].text.lowercased().contains(needle)
        }
        var rows: [DeckValue] = []
        var used = 200
        for command in usable {
            let entry = DeckValue.object(["id": cut(command["id"], Cap.name), "label": cut(command["label"], Cap.name),
                                          "params": fit(command["params"], Cap.params), "enabled": command["enabled"]])
            used += size(text(entry)) + 1
            if used > readCap { break }
            rows.append(entry)
        }
        return capped([:], list: "commands", rows) { kept in
            kept.count < usable.count ? fill(Note.toolsCut, ["shown": String(kept.count), "count": String(usable.count)]) : nil
        }
    }

    /// The `edit` call's commands (a JSON string or an array): 1–100 `{id, params}` engine commands Ask may run, each sent as
    /// `{id, params}` (params missing or null become `{}`), or the refusal the model gets.
    static func commands(_ value: Any?) -> Result<[DeckValue], Refusal> {
        let bad = Refusal(code: "invalid", message: Refusal.badCommands)
        var parsed: Any? = value
        if let text = value as? String { parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) }
        guard let list = parsed as? [Any], (1...100).contains(list.count) else { return .failure(bad) }
        var ops: [DeckValue] = []
        for item in list {
            guard let object = item as? [String: Any], let id = object["id"] as? String, !id.isEmpty,
                  (object["kind"] as? String ?? "command") == "command" else { return .failure(bad) }
            guard allowed(id) else { return .failure(Refusal(code: "not_allowed", message: fill(Refusal.notAllowed, ["id": id]))) }
            let raw = object["params"]
            let params: Any = raw == nil || raw is NSNull ? [String: Any]() : raw!
            // isValidJSONObject first: data(withJSONObject:) raises an uncatchable exception on NaN or a non-JSON value.
            guard let dictionary = params as? [String: Any], JSONSerialization.isValidJSONObject(dictionary),
                  let data = try? JSONSerialization.data(withJSONObject: dictionary),
                  let decoded = try? JSONDecoder().decode(DeckValue.self, from: data) else { return .failure(bad) }
            if let key = refusedKey(dictionary) {
                return .failure(Refusal(code: "not_allowed", message: fill(Refusal.notAllowed, ["id": "\(id) \(key)"])))
            }
            ops.append(.object(["id": .string(id), "params": decoded]))
        }
        return .success(ops)
    }

    /// The slide an edit works on, for the status line: the first `slide.go`'s index + 1, else `current` (1 for the first).
    static func editingSlide(_ ops: [DeckValue], current: Int) -> Int {
        ops.first { $0["id"].text == "slide.go" }.map { Int($0["params"]["index"].number) + 1 } ?? current
    }

    /// senko_image's arguments (plan ruling 7).
    struct ImageRequest: Equatable {
        var prompt: String
        var size: String
        var quality: String
        /// The slide's number, 1 for the first; nil: the current slide. Not range-checked here: the handler refuses a
        /// number outside 1...count with Refusal.noSlide, and a slide that isn't a whole number arrives as 0.
        var slide: Int?
    }

    /// The prompt is trimmed and 1–4000 UTF-16 units; a size or quality outside the lists falls back to its default
    /// (ruling 7: "checked, with defaults").
    static func image(_ args: [String: Any]) -> Result<ImageRequest, Refusal> {
        let prompt = (args["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, size(prompt) <= 4000 else { return .failure(Refusal(code: "invalid", message: Refusal.badPrompt)) }
        let size = (args["size"] as? String).flatMap { sizes.contains($0) ? $0 : nil } ?? sizes[0]
        let quality = (args["quality"] as? String).flatMap { qualities.contains($0) ? $0 : nil } ?? qualities[0]
        let raw = args["slide"]
        let slide: Int? = raw == nil || raw is NSNull ? nil : (number(raw) ?? 0)
        return .success(ImageRequest(prompt: prompt, size: size, quality: quality, slide: slide))
    }

    /// A tool's integer argument as models send it: a whole number or its text (`3`, `3.0`, `"3"`, `"3.0"`); never a
    /// boolean or a fraction.
    static func number(_ value: Any?) -> Int? {
        var double: Double?
        if let text = value as? String {
            double = Double(text.trimmingCharacters(in: .whitespaces))
        } else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            double = number.doubleValue
        }
        guard let double, double.isFinite, double == double.rounded(), abs(double) < 1e9 else { return nil }
        return Int(double)
    }

    /// The canvas menu's selection chip (spec §3.2; plan ruling 8): the selected objects' ids and "Title 1 · Slide 3".
    struct Selection: Equatable {
        var ids: [Double]
        var label: String
    }

    /// The chip for the editor's selection now; nil when nothing is selected. Every part is a format string the strings
    /// task translates: "#%lld" (an unnamed object), "%@ +%lld" (more objects) and "%@ · Slide %lld".
    @MainActor
    static func selection(state: DeckValue) -> Selection? {
        let ids = state["document"]["selection"]["shapes"].array.map(\.number)
        guard let first = ids.first else { return nil }
        let named = shapes([first], in: state).first?["name"].text ?? ""
        let firstName = named.isEmpty ? AppLocalized("#\(Int(first))") : named
        let name = ids.count > 1 ? AppLocalized("\(firstName) +\(ids.count - 1)") : firstName
        let slide = Int(state["document"]["selection"]["slide"].number) + 1
        return Selection(ids: ids, label: AppLocalized("\(name) · Slide \(slide)"))
    }

    /// The current slide's summaries for `ids`, in that order; ids that no longer exist are dropped.
    static func shapes(_ ids: [Double], in state: DeckValue) -> [DeckValue] {
        let shapes = state["slide"]["shapes"].array
        return ids.compactMap { id in shapes.first { $0["id"].number == id } }
    }
}
