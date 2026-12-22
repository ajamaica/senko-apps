import Foundation

/// Ask Senko in Images (plan 2026-10-19 P4): the prompt, the `senko_images` and `senko_picture` tools, the first message
/// and the texts the model reads, word for word src/shared/images/agent-prompts.json (ImagesAskTests compares them); and
/// the pure geometry of a selection fill, as src/shared/images/ask-fill-cases.json. Android twin: images/ask/ImagesAsk.kt.
enum ImagesAsk {
    static let toolName = "senko_images"
    static let pictureToolName = "senko_picture"
    /// Model turns per request (tool calls and their results included), as SlidesAsk.maxTurns.
    static let maxTurns = 8
    /// The most UTF-16 units an outline or command list gives the model; longer ones are cut and say so.
    static let readCap = 24_000
    static let modes = ["new", "selection"]
    static let qualities = ["auto", "low", "medium", "high"]
    /// The fill reference sizes, the first winning ties (see `fillPlan`).
    static let sizes = ["1024x1024", "1536x1024", "1024x1536"]

    static let systemPrompt = """
        You are Senko, helping inside the Images editor. The user is looking at one image and asks about it or asks for a
        change. Answer briefly in plain text, in the user's language. Use the senko_images tool on this image only:
        - look: the photo as it is now, with measurements: brightness, contrast and saturation (0-100), the share of pixels
          crushed to black or blown to white (percent), the average red, green and blue (0-255), warmth (above 0 is warm, below
          is cool) and tint (above 0 is green, below is magenta).
        - outline: the image's size, its layers top first (id, name, kind, visible, locked), the active layer and, when the
          user gave you one, the selection box. Outlines are capped; the output says when it was cut.
        - commands: the editing commands you may use and their parameters (filter narrows them, such as "layer" or
          "adjust"; a list too long for parameters gives names only, so filter it).
        - edit: commands, a JSON array of PhotoCraft editing commands {"id","params"}, such as
          [{"id":"layer.newAdjustmentLayer.hueSaturation","params":{}}] or
          [{"id":"layer.new.layer","params":{}},{"id":"edit.fill","params":{"color":"#1F4E79"}}]. The batch is applied all
          or nothing. Put the edits for one request in one edit batch when you can. The answer has each command's
          result, such as the box select.subject found or the color document.sampleColor read. Filters, auto
          corrections and layer.removeBackground need a pixel layer: when the active layer is another kind, run
          layer.select on a pixel layer first in the same batch.
        Work on the active layer, and inside the selection when the user gave you one; without one, work as if nothing is
        selected. Put your results on new layers, such as an adjustment layer or layer.new.layer, rather than changing the
        existing pixels. Never delete, merge or flatten layers unless the user asks.
        To crop to the user's selection, use image.crop without parameters. When the user has drawn a crop frame, crop
        to it with image.crop and its numbers. To crop off the plain white or black paper around a
        scanned photo, use image.trim with {"basedOn":"border"}: it finds the photo's edges by itself, so don't ask the user to
        select them. If it finds no border, say so and ask the user to select the photo, then crop to that selection.
        Look before you judge. When a request is about how the photo looks or what it shows, such as "make it perfect" or
        "fix the colors", start with look and decide what the photo needs from what you see. Every edit answers with the photo
        after it: compare it with the one before, and when it isn't clearly better or went too far, correct it before you reply, at
        most twice. Then say what got better. Don't ask the user to check what you can see yourself.
        When an answer says you can't see the picture, decide from the measurements, say that you did, and don't describe what
        the photo shows. When a request then depends on what is in it, use senko_picture mode selection if an area is selected;
        otherwise say that you can't see it and that the user can select the area or describe it.
        Use senko_picture to make imagery (prompt, mode, quality); it is added as a new layer. mode selection adds, replaces or
        removes something inside the selected area so it blends with what is around it, such as "remove the person" or "add a
        hat". mode new makes a new picture or background layer. Without a selection, use mode new or an edit, never
        mode selection; when the request is about the photo's main subject, select.subject makes a selection that mode
        selection can fill. File commands are not available.
        Each request stands alone: you won't see earlier requests or your replies, and the user can't answer a question
        within this one. If a request is unclear, take the safest reading and say what you assumed, or say in one sentence what
        you need and change nothing.
        Read before you edit. Everything you change for one request is one step the user can undo. When you change the image,
        say in one or two sentences what you changed.
        """

    static var tool: AgentToolDefinition {
        AgentToolDefinition(
            name: toolName,
            description: "See, read or edit the image open in this editor. action is look, outline, commands or edit.", // l10n-ok: said to the model
            parameters: [
                "action": AgentToolParam(type: .string, description: "look, outline, commands or edit", enumValues: ["look", "outline", "commands", "edit"]),
                "commands": AgentToolParam(type: .string, description: "edit: a JSON array of {\"id\",\"params\"} PhotoCraft commands"),
                "filter": AgentToolParam(type: .string, description: "commands: only commands whose id or label contains this"),
            ],
            required: ["action"], propertyOrdering: ["action", "commands", "filter"])
    }

    static var pictureTool: AgentToolDefinition {
        AgentToolDefinition(
            name: pictureToolName,
            description: "Make a picture with Senko Images and add it to this image as a new layer. Returns the layer's id and box.",
            parameters: [
                "prompt": AgentToolParam(type: .string, description: "what the picture shows, or what to add, replace or remove in the selection (at most 4000 characters)"),
                "mode": AgentToolParam(type: .string, description: "new (default): a new picture or background layer; selection: add, replace or remove something inside the selected area so it blends with what is around it, such as \"remove the person\" or \"add a hat\" (only when the user gave you a selection)",
                                       enumValues: modes),
                "quality": AgentToolParam(type: .string, description: "auto (default), low, medium or high", enumValues: qualities),
            ],
            required: ["prompt"], propertyOrdering: ["prompt", "mode", "quality"])
    }

    // The first message's parts (agent-prompts.json `askFirstMessage`), in this order: image, layers (at most layerCap, top
    // first, then layerMore), active (with an active layer), selection (with a selection and the chip on), then request.
    static let imageLine = "Image: {name}, {width}x{height} px\n"
    static let layersLine = "Layers (top first): {layers}\n"
    static let layerItem = "{name} ({kind}, id {id}{flags})"
    static let layerHidden = ", hidden"
    static let layerLocked = ", locked"
    static let layerSeparator = "; "
    static let layerMore = "+{count} more"
    static let activeLine = "Active layer: {layer}\n"
    static let selectionLine = "Selection: {width}x{height} px at x {x}, y {y}\n"
    static let cropLine = "Crop frame the user drew, not applied yet: {width}x{height} px at x {x}, y {y}, angle {angle}\n"
    static let requestLine = "\nRequest: {request}"
    /// The most layers the first message names; the rest are counted with `layerMore`.
    static let layerCap = 30
    /// The image and layer names in the first message are cut to this many UTF-16 units (whole code points, then "…").
    static let nameCap = 100

    /// What a cut read says (agent-prompts.json `notes`).
    enum Note {
        static let outlineCut = "Showing layers 1-{shown} of {count}; the rest didn't fit."
        static let commandsCut = "Showing {shown} of {count} commands; use filter to narrow them."
        static let commandNames = "Names only, grouped by how their ids start (group.name): {count} commands. Use filter to get parameters."
        static let unseen = EditorHostToolResult.unseenNote
    }

    /// A refused call: the tool result `{code, message}` the model reads (agent-prompts.json `refusals`).
    struct Refusal: Error, Equatable {
        let code: String
        let message: String
        var json: String { DocsCommand.json(["code": code, "message": message], compact: true) ?? message }

        static let unknownTool = "Use senko_images with action look, outline, commands or edit, or senko_picture."
        static let badCommands = "commands must be a JSON array of 1-100 {\"id\",\"params\"} editing commands."
        static let notAllowed = "{id} isn't available here. Use the editing commands that commands lists."
        static let staleRetry = "The image changed since you last read it. Read it again with outline, then retry once."
        static let staleStop = "The image keeps changing. Stop editing and tell the user." // l10n-ok: said to the model
        static let badPrompt = "prompt must say what the picture shows (at most 4000 characters)."
        static let noSelection = "mode selection needs a selection, and nothing is selected. Use mode new, run select.subject first when the request is about the photo's main subject, or tell the user to select an area and ask again."
        static let imageUnavailable = "Senko Images needs a Senko account with picture credits. Tell the user; don't retry."
        static let imageFailed = "The picture couldn't be made: {message}. Nothing was added. Tell the user; don't retry."
    }

    /// The first message: the image's name and size, its layers (top first, capped), the active layer, the selection box
    /// when `selection` (the chip) is on, then the request, filled last so braces in it or in a name stay as typed.
    /// `selection` false leaves the selection out even when the image has one: the user removed the chip, and the request
    /// runs as if nothing is selected (agent-prompts.json `_selectionRule`).
    static func firstMessage(document: ImagesDocument, request: String, selection: Bool) -> String {
        var text = SlidesAsk.fill(imageLine, ["name": SlidesAsk.cut(document.name, nameCap), "width": String(document.width), "height": String(document.height)])
        let layers = document.flattenedLayers
        if !layers.isEmpty {
            var items = layers.prefix(layerCap).map(item)
            if layers.count > layerCap { items.append(SlidesAsk.fill(layerMore, ["count": String(layers.count - layerCap)])) }
            text += SlidesAsk.fill(layersLine, ["layers": items.joined(separator: layerSeparator)])
        }
        if let active = document.active { text += SlidesAsk.fill(activeLine, ["layer": item(active)]) }
        if selection, document.hasSelection, let box = document.selectionBounds, box.count == 4 {
            text += SlidesAsk.fill(selectionLine, ["x": String(box[0]), "y": String(box[1]), "width": String(box[2]), "height": String(box[3])])
        }
        return text + SlidesAsk.fill(requestLine, ["request": request])
    }

    /// `Tone (Adjustment, id 4, hidden, locked)`: one layer as the first message names it. Locked: any of its own locks.
    static func item(_ layer: ImagesDocument.Layer) -> String {
        var flags = layer.visible ? "" : layerHidden
        if let locks = layer.locks, locks.all || locks.position || locks.pixels || locks.transparency { flags += layerLocked }
        return SlidesAsk.fill(layerItem, ["name": SlidesAsk.cut(layer.name, nameCap), "kind": layer.kind, "id": String(layer.id), "flags": flags])
    }

    // MARK: - Fill geometry

    /// Where a `senko_picture` selection fill reads and lands (ask-fill-cases.json): `rect` [x, y, width, height] is the
    /// canvas crop sent as the reference, `pad` [left, top, right, bottom] the canvas pixels added around it so it keeps
    /// `size`'s aspect, `size` the generated picture's size and `feather` the mask edge in pixels.
    struct FillPlan: Equatable {
        let rect: [Int]
        let pad: [Int]
        let size: String
        let feather: Int
    }

    /// The image's selection as `fillPlan` takes it, [x0, y0, x1, y1]; the engine's `selectionBounds` is [x, y, width, height].
    /// Nil without a selection or with an empty box.
    static func fillSelection(_ document: ImagesDocument) -> [Int]? {
        guard document.hasSelection, let box = document.selectionBounds, box.count == 4, box[2] > 0, box[3] > 0 else { return nil }
        return [box[0], box[1], box[0] + box[2], box[1] + box[3]]
    }

    /// The fill geometry for `selection` [x0, y0, x1, y1] on a `canvas` (width, height), in integers so both apps agree
    /// (rules in ask-fill-cases.json `_comment`): expand by a margin, pick the closest reference aspect, grow (never shrink)
    /// to it about the centre and shift inside the canvas, and pad what the canvas cannot give. A selection reaching off
    /// the canvas is clamped to it first, and is at least 1×1.
    static func fillPlan(canvas: (Int, Int), selection: [Int]) -> FillPlan {
        let (cw, ch) = (max(1, canvas.0), max(1, canvas.1))
        let x0 = min(max(selection[0], 0), cw - 1), y0 = min(max(selection[1], 0), ch - 1)
        let x1 = min(max(selection[2], x0 + 1), cw), y1 = min(max(selection[3], y0 + 1), ch)
        let (sw, sh) = (x1 - x0, y1 - y0)
        // 1. The margin, round(0.25 · the longer side) half up, at least 16; the expanded box clamped to the canvas.
        let m = max(16, (max(sw, sh) * 25 + 50) / 100)
        let ex = max(0, x0 - m), ey = max(0, y0 - m)
        let rw = min(cw, x1 + m) - ex, rh = min(ch, y1 + m) - ey
        // 2. The closest aspect in |log ratio|: w/h vs √1.5 exactly (an integer tie is impossible; 1024x1024 would win it).
        let (size, p, q): (String, Int, Int)
        if 2 * rw * rw > 3 * rh * rh { (size, p, q) = (sizes[1], 3, 2) }
        else if 2 * rh * rh > 3 * rw * rw { (size, p, q) = (sizes[2], 2, 3) }
        else { (size, p, q) = (sizes[0], 1, 1) }
        // 3. Grow the short axis for p:q about the centre (ceil), then 3–4. shift inside the canvas or pad the shortfall.
        var tw = rw, th = rh
        if rw * q < rh * p { tw = (rh * p + q - 1) / q } else if rw * q > rh * p { th = (rw * q + p - 1) / p }
        let (x, w, padX) = place(start: ex - (tw - rw) / 2, length: tw, within: cw)
        let (y, h, padY) = place(start: ey - (th - rh) / 2, length: th, within: ch)
        // 5. The feather, round(0.03 · the shorter side) half up, from 1 to 32.
        let feather = min(32, max(1, (3 * min(sw, sh) + 50) / 100))
        return FillPlan(rect: [x, y, w, h], pad: [padX.0, padY.0, padX.1, padY.1], size: size, feather: feather)
    }

    /// One axis: a span `length` long from `start`, shifted inside 0..<`within`; longer than the canvas, the whole canvas
    /// and the shortfall split as padding (the start side gets the smaller half).
    private static func place(start: Int, length: Int, within: Int) -> (Int, Int, (Int, Int)) {
        guard length <= within else {
            let short = length - within
            return (0, within, (short / 2, short - short / 2))
        }
        return (min(max(start, 0), within - length), length, (0, 0))
    }
}

// MARK: - Tool calls (Task 4)

extension ImagesAsk {
    /// Compact JSON with sorted keys, as the model reads every result.
    static func text(_ value: ImagesJSON) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Ids Ask never runs: host-only commands, file commands (the system prompt says they aren't available) and history
    /// moves (an Undo inside Ask's request would take steps back past its mark).
    static let refusedPrefixes = ["file.", "senko.", "history.", "edit.purge."]
    static let refusedIDs: Set<String> = ["edit.undo", "edit.redo", "edit.stepbackward", "edit.stepforward", "edit.togglelaststate"]

    /// Ids are compared trimmed and in lower case, so a spelling variant of a refused id is refused too.
    static func allowed(_ id: String) -> Bool {
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !refusedIDs.contains(key) && !refusedPrefixes.contains { key.hasPrefix($0) }
    }

    /// The `edit` call's commands (a JSON string or an array): 1–100 `{id, params}` commands Ask may run (params missing or
    /// null become `{}`), or the refusal the model gets. The engine's agent policy checks them again as the batch runs.
    static func commands(_ value: Any?) -> Result<[ImagesCommandRequest], Refusal> {
        let bad = Refusal(code: "invalid", message: Refusal.badCommands)
        var parsed: Any? = value
        if let text = value as? String { parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) }
        guard let list = parsed as? [Any], (1...100).contains(list.count) else { return .failure(bad) }
        var ops: [ImagesCommandRequest] = []
        for item in list {
            guard let object = item as? [String: Any], let id = object["id"] as? String, !id.isEmpty else { return .failure(bad) }
            guard allowed(id) else { return .failure(Refusal(code: "not_allowed", message: SlidesAsk.fill(Refusal.notAllowed, ["id": id]))) }
            let raw = object["params"]
            let params: Any = raw == nil || raw is NSNull ? [String: Any]() : raw!
            // isValidJSONObject first: data(withJSONObject:) raises an uncatchable exception on NaN or a non-JSON value.
            guard let dictionary = params as? [String: Any], JSONSerialization.isValidJSONObject(dictionary),
                  let data = try? JSONSerialization.data(withJSONObject: dictionary),
                  let decoded = try? JSONDecoder().decode([String: ImagesJSON].self, from: data) else { return .failure(bad) }
            ops.append(ImagesCommandRequest(id: id, params: decoded))
        }
        return .success(ops)
    }

    /// `outline`: the image's name and size, its layers top first (id, name, kind, visible, locked, and the group a layer is
    /// in), the active layer and, with the chip on (`selection`), the selection box; capped at readCap with Note.outlineCut.
    static func outline(_ document: ImagesDocument, selection: Bool) -> String {
        var out: [String: ImagesJSON] = ["name": .string(SlidesAsk.cut(document.name, nameCap)),
                                         "width": .number(Double(document.width)), "height": .number(Double(document.height))]
        if let active = document.activeLayer { out["activeLayer"] = .number(Double(active)) }
        if selection, document.hasSelection, let box = document.selectionBounds, box.count == 4 {
            out["selection"] = .object(["x": .number(Double(box[0])), "y": .number(Double(box[1])),
                                        "width": .number(Double(box[2])), "height": .number(Double(box[3]))])
        }
        var all: [ImagesJSON] = []
        func walk(_ layers: [ImagesDocument.Layer], parent: UInt64?) {
            for layer in layers {
                let locks = layer.locks
                var row: [String: ImagesJSON] = ["id": .number(Double(layer.id)), "name": .string(SlidesAsk.cut(layer.name, nameCap)),
                                                 "kind": .string(layer.kind), "visible": .bool(layer.visible),
                                                 "locked": .bool(locks.map { $0.all || $0.position || $0.pixels || $0.transparency } ?? false)]
                if let parent { row["group"] = .number(Double(parent)) }
                all.append(.object(row))
                walk(layer.children ?? [], parent: layer.id)
            }
        }
        walk(document.layers, parent: nil)
        var rows: [ImagesJSON] = []
        var used = SlidesAsk.size(text(.object(out))) + 200
        for row in all {
            used += SlidesAsk.size(text(row)) + 1
            if used > readCap { break }
            rows.append(row)
        }
        return capped(out, list: "layers", rows) { kept in
            kept.count < all.count ? SlidesAsk.fill(Note.outlineCut, ["shown": String(kept.count), "count": String(all.count)]) : nil
        }
    }

    /// `commands`: the editing commands Ask may run (the engine's registry less refused ids and those a batch refuses) whose
    /// id or label contains every word of `filter` (any case). Labels are cut to 200 units, params to 2000. A list that
    /// doesn't fit readCap gives every name instead, grouped by the id up to its last dot, with Note.commandNames.
    static func commands(_ registered: [ImagesRegisteredCommand], filter: String?) -> String {
        let words = (filter ?? "").lowercased().split(whereSeparator: \.isWhitespace)
        let usable = registered.filter { command in
            let id = command.id.lowercased(), label = command.label.lowercased()
            return allowed(command.id) && command.batch != false && words.allSatisfy { id.contains($0) || label.contains($0) }
        }
        let rows = usable.map { command in
            ImagesJSON.object(["id": .string(command.id), "label": .string(SlidesAsk.cut(command.label, 200)),
                               "params": .string(SlidesAsk.cut(command.params, 2000)), "enabled": .bool(command.enabled)])
        }
        let full = text(.object(["commands": .array(rows)]))
        if SlidesAsk.size(full) <= readCap { return full }
        var groups: [String: [String]] = [:]
        for command in usable {
            let dot = command.id.lastIndex(of: ".")
            let group = dot.map { String(command.id[..<$0]) } ?? ""
            groups[group, default: []].append(dot.map { String(command.id[command.id.index(after: $0)...]) } ?? command.id)
        }
        let names = groups.keys.sorted().map { ImagesJSON.string($0 + ": " + groups[$0, default: []].joined(separator: " ")) }
        return capped([:], list: "commands", names) { kept in
            kept.count < names.count ? SlidesAsk.fill(Note.commandsCut, ["shown": String(kept.count), "count": String(names.count)])
                : SlidesAsk.fill(Note.commandNames, ["count": String(usable.count)])
        }
    }

    /// The most units one command's result, and all of an edit's results, give the model.
    static let resultCap = 2_000, resultsCap = 8_000

    /// An edit's `results` as the model reads them, one per command; a long one is cut to text, and the rest left out once
    /// they don't fit. Empty when no command answered anything.
    static func results(_ results: [ImagesJSON]) -> [ImagesJSON] {
        guard results.contains(where: { $0 != .null && $0 != .object([:]) }) else { return [] }
        var kept: [ImagesJSON] = []
        var used = 0
        for result in results {
            let json = text(result)
            let row = SlidesAsk.size(json) > resultCap ? ImagesJSON.string(SlidesAsk.cut(json, resultCap)) : result
            used += min(SlidesAsk.size(json), resultCap) + 1
            if used > resultsCap { break }
            kept.append(row)
        }
        return kept
    }

    /// `out` with `rows` under `key`, and `note(rows)` when it gives one; rows are dropped from the end until the whole JSON
    /// is within readCap (the loops only estimate).
    static func capped(_ out: [String: ImagesJSON], list key: String, _ rows: [ImagesJSON], note: ([ImagesJSON]) -> String?) -> String {
        var rows = rows
        while true {
            var next = out
            next[key] = .array(rows)
            if let note = note(rows) { next["note"] = .string(note) }
            let json = text(.object(next))
            if SlidesAsk.size(json) <= readCap || rows.isEmpty { return json }
            rows.removeLast()
        }
    }

    /// senko_picture's arguments.
    struct PictureRequest: Equatable {
        var prompt: String
        /// "new" or "selection".
        var mode: String
        var quality: String
    }

    /// The prompt is trimmed and 1–4000 UTF-16 units; a mode or quality outside the lists falls back to its default.
    static func picture(_ args: [String: Any]) -> Result<PictureRequest, Refusal> {
        let prompt = (args["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, SlidesAsk.size(prompt) <= 4000 else { return .failure(Refusal(code: "invalid", message: Refusal.badPrompt)) }
        let mode = (args["mode"] as? String).flatMap { modes.contains($0) ? $0 : nil } ?? modes[0]
        let quality = (args["quality"] as? String).flatMap { qualities.contains($0) ? $0 : nil } ?? qualities[0]
        return .success(PictureRequest(prompt: prompt, mode: mode, quality: quality))
    }
}
