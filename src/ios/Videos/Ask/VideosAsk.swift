import Foundation

/// What an Ask request is about (plan 2026-10-21 V5 ruling 2): a hint in the first message, not enforced.
enum VideosAskScope: Equatable, Sendable {
    /// A selected title layer and its text (as the snapshot holds it).
    case title(VideoTitleTarget, text: String)
    /// A selected clip and its media name.
    case clip(id: Int64, name: String)
    /// The in/out range, in frames.
    case range(in: Int64, out: Int64)
    case sequence
}

/// One editing command of an Ask `edit` batch: the engine's `{"id","params"}`.
struct VideoCommandStep: Equatable, Sendable {
    let id: String
    let params: [String: VideoJSON]

    var json: VideoJSON { .object(["id": .string(id), "params": .object(params)]) }
}

/// Ask Senko in Videos (plan 2026-10-21 V5 Task 2): the prompt, the `senko_videos` tool, the first message, the outline,
/// the command list and the texts the model reads, word for word src/shared/videos/agent-prompts.json, and the scope and
/// first message of src/shared/videos/ask-cases.json (VideosAskTests checks both). Android twin: videos/ask/VideosAsk.kt.
enum VideosAsk {
    static let toolName = "senko_videos"
    /// Model turns per request (tool calls and their results included), as SlidesAsk.maxTurns.
    static let maxTurns = 8
    /// The most UTF-16 units an outline or command list gives the model; longer ones are cut and say so.
    static let readCap = 24_000
    /// The most clips the first message names; the rest are counted with `clipMore`.
    static let clipCap = 40
    /// The most commands one `commands` read lists.
    static let commandCap = 60
    /// The most commands one `edit` batch runs (the adapter's `batch` limit).
    static let batchCap = 100
    /// Ask's whole request is squashed into one History step with this label (Task 5); each `edit` batch carries it too.
    static let editLabel = "Senko Edit" // l10n-ok: an engine history label; the History list translates it
    /// Project and clip names are cut to this many UTF-16 units; title texts to `titleCap`, on one line.
    static let nameCap = 100
    static let titleCap = 80
    /// A clip's graphic layers and its text layers, as VideosModel.layerEffects and textLayerEffect (that model is main-actor).
    static let layerEffects: Set<String> = ["graphic_text", "graphic_shape"]
    static let textLayerEffect = "graphic_text"

    static let systemPrompt = """
        You are Senko, helping inside the Videos editor. The user is editing one video project and asks about it or asks
        for a change. Answer briefly in plain text, in the user's language. Change the project only through the senko_videos
        tool:
        - outline: the project's size, frame rate and length, the playhead, the in/out range and every track with its clips
          (id, frames, media name, effects, transitions). Outlines are capped; the output says when it was cut.
        - commands: the editing commands you may use and their fields (filter narrows them, such as "timeline" or "effects").
        - edit: commands, a JSON array of FilmCraft editing commands {"id","params"}, such as
          [{"id":"effects.apply","params":{"clips":[12],"effect":"gaussian_blur"}}]. The batch is applied all or
          nothing. Put the edits for one request in one edit batch when you can.
        The Scope line of the first message says what the request is about: a title, a clip, the in/out range or the whole
        sequence. Keep your changes inside it unless the user asks for more, and don't delete clips, titles or tracks beyond
        it: say what you left and why.
        You can't make new media: no generated video, pictures, music or voices. Work with the clips, titles, effects,
        transitions and audio already in the project. File, project and recording commands are not available.
        Each request stands alone: you won't see earlier requests or your replies, and the user can't answer a question
        within this one. If a request is unclear, take the safest reading and say what you assumed, or say in one sentence what
        you need and change nothing.
        Read before you edit. Everything you change for one request is one step the user can undo. When you change the video,
        say in one or two sentences what you changed.
        """

    static var tool: AgentToolDefinition {
        AgentToolDefinition(
            name: toolName,
            description: "Read or edit the video project open in this editor. action is outline, commands or edit.", // l10n-ok: said to the model
            parameters: [
                "action": AgentToolParam(type: .string, description: "outline, commands or edit", enumValues: ["outline", "commands", "edit"]),
                "commands": AgentToolParam(type: .string, description: "edit: a JSON array of 1-100 {\"id\",\"params\"} FilmCraft commands, applied all or nothing"),
                "filter": AgentToolParam(type: .string, description: "commands: only commands whose id or label contains this"),
            ],
            required: ["action"], propertyOrdering: ["action", "commands", "filter"])
    }

    // The first message's parts (agent-prompts.json `askFirstMessage`, whose `_order` gives the rules).
    static let projectLine = "Project: {name}\n"
    static let formatLine = "Format: {width}x{height} · {fps} fps · {duration}\n"
    static let playheadLine = "Playhead: {timecode}\n"
    static let scopeTitleLine = "Scope: the title \"{text}\" (clip {clip}, layer {layer})\n"
    static let scopeClipLine = "Scope: the selected clip {name} (id {id})\n"
    static let scopeRangeLine = "Scope: the in/out range, frames {in}-{out}\n"
    static let scopeSequenceLine = "Scope: the whole sequence\n"
    static let clipsLine = "Clips:\n"
    static let noClipsLine = "Clips: none\n"
    static let clipItem = "- clip {id}, {track}, frames {start}-{end}: {name}{effects}{transitions}\n"
    static let clipEffects = "; effects {effects}"
    static let clipTransitions = "; transitions {transitions}"
    static let titleEffect = "title \"{text}\""
    static let transitionIn = "in {effect}"
    static let transitionOut = "out {effect}"
    static let listSeparator = ", "
    static let clipMore = "- +{count} more clips\n"
    static let requestLine = "\nRequest: {request}"

    // The outline's own parts (agent-prompts.json `askOutline`).
    static let inOutLine = "In/out: frames {in}-{out}\n"
    static let trackLine = "Track {track}: {name}{flags}\n"
    static let trackLocked = ", locked"
    static let trackOff = ", off"
    static let trackMuted = ", muted"

    /// Every clip carries these; the first message and outline leave them out (agent-prompts.json `intrinsicEffects`).
    static let intrinsicEffects: Set<String> = ["motion", "opacity", "time_remap", "volume", "channel_volume", "panner"]

    /// What a cut read says (agent-prompts.json `notes`).
    enum Note {
        static let outlineCut = "Showing clips 1-{shown} of {count}; the rest didn't fit."
        static let commandsCut = "Showing {shown} of {count} commands; use filter to narrow them."
    }

    /// A refused call: the tool result `{code, message}` the model reads (agent-prompts.json `refusals`).
    struct Refusal: Error, Equatable {
        let code: String
        let message: String
        var json: String { DocsCommand.json(["code": code, "message": message], compact: true) ?? message }

        static let unknownTool = "Use senko_videos with action outline, commands or edit."
        static let badCommands = "commands must be a JSON array of 1-100 {\"id\",\"params\"} editing commands."
        static let notAllowed = "{id} isn't available here. Use the editing commands that commands lists."
        /// A batch the engine refused (all or nothing, so nothing landed); {message} is the engine's error.
        static let editFailed = "Nothing was changed: {message}. Fix that command and send the whole batch again."
        static let staleRetry = "The video changed since you last read it. Read it again with outline, then retry once."
        static let staleStop = "The video keeps changing. Stop editing and tell the user." // l10n-ok: said to the model
    }

    // MARK: - Refused ids

    /// Ids Ask never runs: files, projects and recording (the prompt says they aren't available), host-only `senko.*`,
    /// multicam (angles need a person watching), and history moves (an Undo inside Ask's request would take steps back
    /// past its mark). The adapter's batch refuses `senko.*`, `history.*`, undo and redo again.
    static let refusedPrefixes = ["file.", "senko.", "history.", "project.", "record.", "multicam."]
    static let refusedIDs: Set<String> = ["edit.undo", "edit.redo", "edit.purge"]

    /// Ids are compared trimmed and in lower case, so a spelling variant of a refused id is refused too; by Unicode scalar, as
    /// Android, so a combining mark after a refused prefix (`file.\u{301}x`) is refused too.
    static func allowed(_ id: String) -> Bool {
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !refusedIDs.contains { $0.unicodeScalars.elementsEqual(key.unicodeScalars) }
            && !refusedPrefixes.contains { key.unicodeScalars.starts(with: $0.unicodeScalars) }
    }

    /// Whether `text` holds `needle` as a run of Unicode scalars (not Characters, so a combining mark after a match does not
    /// hide it), as Android's `contains` on UTF-16 units.
    static func scalarsContain(_ text: String, _ needle: String) -> Bool {
        let haystack = Array(text.unicodeScalars), pattern = Array(needle.unicodeScalars)
        guard !pattern.isEmpty else { return true }
        guard haystack.count >= pattern.count else { return false }
        for start in 0...(haystack.count - pattern.count) where haystack[start..<start + pattern.count].elementsEqual(pattern) {
            return true
        }
        return false
    }

    // MARK: - Scope

    /// Plan ruling 2 (agent-prompts.json `_scopeRule`): with the chip on, a selected title layer, else the selected clip
    /// (the preview's target, then the timeline selection), else the in/out range, else the whole sequence. The chip off
    /// is always the whole sequence; it never deselects anything.
    static func scope(snapshot: VideoJSON, previewTarget: VideoPreviewTarget?, chipOn: Bool) -> VideosAskScope {
        guard chipOn else { return .sequence }
        if case let .layer(clip, layer)? = previewTarget, let item = findClip(clip, in: snapshot) {
            let layers = item["effects"].array.filter { layerEffects.contains($0["effect"].text) }
            if layers.indices.contains(layer), layers[layer]["effect"].text == textLayerEffect {
                return .title(VideoTitleTarget(clip: clip, layer: layer), text: layers[layer]["params"]["text"]["value"].text)
            }
        }
        if let previewTarget, let item = findClip(previewTarget.clip, in: snapshot) {
            return .clip(id: item["clip"].int, name: mediaName(item["name"].text))
        }
        for id in snapshot["sequence"]["selection"].array {
            if let item = findClip(id.int, in: snapshot) { return .clip(id: item["clip"].int, name: mediaName(item["name"].text)) }
        }
        if let range = range(snapshot) { return .range(in: range.in, out: range.out) }
        return .sequence
    }

    /// The in/out range in frames: a missing in is frame 0, a missing out the sequence's end; nil with neither mark.
    static func range(_ snapshot: VideoJSON) -> (in: Int64, out: Int64)? {
        let marks = (snapshot["inPoint"], snapshot["outPoint"])
        guard marks.0 != .null || marks.1 != .null else { return nil }
        let tpf = ticksPerFrame(snapshot)
        return (marks.0 == .null ? 0 : marks.0.int / tpf,
                marks.1 == .null ? snapshot["sequence"]["durationFrames"].int : marks.1.int / tpf)
    }

    // MARK: - First message

    /// The first message: the project, its format, the playhead, the scope line, the clips (at most `clipCap`), then the
    /// request, filled last so braces in it or in a name stay as typed.
    static func firstMessage(snapshot: VideoJSON, scope: VideosAskScope, request: String) -> String {
        contextNote(snapshot: snapshot, scope: scope) + SlidesAsk.fill(requestLine, ["request": request])
    }

    /// The first message without the request: the project, its format, the playhead, the scope line and the clips. The chat
    /// panel's per-request note (VideosEditorHost.contextNote).
    static func contextNote(snapshot: VideoJSON, scope: VideosAskScope) -> String {
        var text = header(snapshot) + scopeLine(scope)
        let clips = clips(snapshot)
        if clips.isEmpty {
            text += noClipsLine
        } else {
            text += clipsLine + clips.prefix(clipCap).map { line($0.item, track: $0.track, label: $0.label) }.joined()
            if clips.count > clipCap { text += SlidesAsk.fill(clipMore, ["count": String(clips.count - clipCap)]) }
        }
        return text
    }

    static func scopeLine(_ scope: VideosAskScope) -> String {
        switch scope {
        case let .title(target, text):
            SlidesAsk.fill(scopeTitleLine, ["text": title(text), "clip": String(target.clip), "layer": String(target.layer)])
        case let .clip(id, name): SlidesAsk.fill(scopeClipLine, ["name": self.name(name), "id": String(id)])
        case let .range(start, end): SlidesAsk.fill(scopeRangeLine, ["in": String(start), "out": String(end)])
        case .sequence: scopeSequenceLine
        }
    }

    // MARK: - Outline

    /// `outline`: the first message's header, the in/out range when marked, then every track and all its clips, capped at
    /// readCap: it stops at the first line that would leave no room for Note.outlineCut and ends with that note.
    static func outline(snapshot: VideoJSON) -> String {
        var text = header(snapshot)
        if let range = range(snapshot) { text += SlidesAsk.fill(inOutLine, ["in": String(range.in), "out": String(range.out)]) }
        let total = String(clips(snapshot).count)
        let reserve = SlidesAsk.size(SlidesAsk.fill(Note.outlineCut, ["shown": total, "count": total]))
        var used = SlidesAsk.size(text), shown = 0
        for (label, track) in tracks(snapshot) {
            var flags = track["locked"].flag ? trackLocked : ""
            if track["enabled"] == .bool(false) { flags += trackOff }
            if track["muted"].flag { flags += trackMuted }
            let lines = [(SlidesAsk.fill(trackLine, ["track": label, "name": name(track["name"].text), "flags": flags]), 0)]
                + track["items"].array.map { (line($0, track: track, label: label), 1) }
            for (line, clips) in lines {
                let size = SlidesAsk.size(line)
                if used + size + reserve > readCap {
                    return text + SlidesAsk.fill(Note.outlineCut, ["shown": String(shown), "count": total])
                }
                text += line; used += size; shown += clips
            }
        }
        return text
    }

    // MARK: - Commands

    /// `commands`: the supported commands Ask may run whose id or label contains `filter` (trimmed of spaces, any case), as
    /// compact sorted-key JSON `{"commands":[{enabled, fields, id, label, reason?}], "note"?}` (agent-prompts.json
    /// `_commandsRule`): the first `commandCap` of them, then the longest prefix of those rows whose whole JSON, note
    /// included, is within readCap. `fields` is one line: `name: kind`, `?` when optional, ` (a|b)` its choices and
    /// ` {…}` its children. Labels and reasons are cut to 200 units, fields to 500.
    static func commands(_ registered: [VideoCommand], filter: String?) -> String {
        let needle = (filter ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " ")).lowercased()
        let usable = registered.filter { command in
            command.supported && allowed(command.id)
                && (needle.isEmpty || scalarsContain(command.id.lowercased(), needle) || scalarsContain(command.label.lowercased(), needle))
        }
        let rows: [VideoJSON] = usable.prefix(commandCap).map { command in
            var row: [String: VideoJSON] = ["id": .string(command.id), "label": .string(SlidesAsk.cut(command.label, 200)),
                                            "enabled": .bool(command.enabled), "fields": .string(SlidesAsk.cut(fields(command.fields), 500))]
            if !command.enabled, let reason = command.reason, !reason.isEmpty { row["reason"] = .string(SlidesAsk.cut(reason, 200)) }
            return .object(row)
        }
        var shown = rows.count
        while true {
            var out: [String: VideoJSON] = ["commands": .array(Array(rows.prefix(shown)))]
            if shown < usable.count {
                out["note"] = .string(SlidesAsk.fill(Note.commandsCut, ["shown": String(shown), "count": String(usable.count)]))
            }
            let json = text(.object(out))
            if SlidesAsk.size(json) <= readCap || shown == 0 { return json }
            shown -= 1
        }
    }

    static func fields(_ fields: [VideoField]) -> String {
        fields.map { field in
            var text = "\(field.name): \(field.kind)\(field.optional ? "?" : "")"
            if !field.choices.isEmpty { text += " (\(field.choices.joined(separator: "|")))" }
            if !field.children.isEmpty { text += " {\(Self.fields(field.children))}" }
            return text
        }.joined(separator: ", ")
    }

    /// Compact JSON with sorted keys, as the model reads every result.
    static func text(_ value: VideoJSON) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: - Edit

    /// The `edit` call's commands (a JSON string or an array): 1–100 `{id, params}` commands Ask may run (params missing or
    /// null become `{}`), or throws the Refusal the model gets. The adapter's batch checks them again as it runs.
    static func parseEdit(_ args: [String: Any]) throws -> [VideoCommandStep] {
        let bad = Refusal(code: "invalid", message: Refusal.badCommands)
        var parsed: Any? = args["commands"]
        if let text = parsed as? String { parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) }
        guard let list = parsed as? [Any], (1...batchCap).contains(list.count) else { throw bad }
        var steps: [VideoCommandStep] = []
        for item in list {
            guard let object = item as? [String: Any], let id = object["id"] as? String,
                  !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw bad }
            guard allowed(id) else { throw Refusal(code: "not_allowed", message: SlidesAsk.fill(Refusal.notAllowed, ["id": id])) }
            let raw = object["params"]
            let params: Any = raw == nil || raw is NSNull ? [String: Any]() : raw!
            // isValidJSONObject first: data(withJSONObject:) raises an uncatchable exception on NaN or a non-JSON value.
            guard let dictionary = params as? [String: Any], JSONSerialization.isValidJSONObject(dictionary),
                  let data = try? JSONSerialization.data(withJSONObject: dictionary),
                  let decoded = try? JSONDecoder().decode([String: VideoJSON].self, from: data) else { throw bad }
            steps.append(VideoCommandStep(id: id, params: decoded))
        }
        return steps
    }

    /// The adapter's all-or-nothing `batch` host op (action 17) for one `edit` call: one History step labelled `label`.
    static func batch(_ steps: [VideoCommandStep], label: String = editLabel) -> [String: VideoJSON] {
        ["op": .string("batch"), "label": .string(label), "commands": .array(steps.map(\.json))]
    }

    // MARK: - Names and titles (agent-prompts.json `_textRule`)

    /// Line breaks: LF, CR (so CRLF), VT, FF, NEL, LS and PS.
    static let lineBreaks: Set<Unicode.Scalar> = ["\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"]

    /// Each run of line breaks becomes one space, then spaces (U+0020 only) are trimmed from both ends by scalar, not by
    /// Character, as Android: a combining mark after a trimmed space stays.
    static func oneLine(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var inBreak = false
        for scalar in text.unicodeScalars {
            if lineBreaks.contains(scalar) {
                if !inBreak { out.append(" ") }
                inBreak = true
            } else {
                out.append(scalar)
                inBreak = false
            }
        }
        guard let start = out.firstIndex(where: { $0 != " " }), let end = out.lastIndex(where: { $0 != " " }) else { return "" }
        return String(String.UnicodeScalarView(out[start...end]))
    }

    /// A project, track or clip name: one line, cut to `nameCap` units.
    static func name(_ text: String) -> String { SlidesAsk.cut(oneLine(text), nameCap) }
    /// A title's text: one line, cut to `titleCap` units.
    static func title(_ text: String) -> String { SlidesAsk.cut(oneLine(text), titleCap) }

    /// A managed import's name without its `<UUID>__` prefix: exactly 8-4-4-4-12 hex digits (any case) and two
    /// underscores at the start; only that first prefix goes. Anything else is the name as is.
    static func mediaName(_ name: String) -> String {
        let units = Array(name.utf8)
        guard units.count >= 38, units[36] == UInt8(ascii: "_"), units[37] == UInt8(ascii: "_") else { return name }
        for (index, unit) in units.prefix(36).enumerated() {
            let hyphen = index == 8 || index == 13 || index == 18 || index == 23
            let hex = (48...57).contains(unit) || (65...70).contains(unit) || (97...102).contains(unit)
            if hyphen ? unit != UInt8(ascii: "-") : !hex { return name }
        }
        return String(decoding: units.dropFirst(38), as: UTF8.self)
    }

    // MARK: - Snapshot reading

    /// 254 016 000 000 ticks a second over the sequence's rate (num and den at least 1), as VideosModel.ticksPerFrame.
    static func ticksPerFrame(_ snapshot: VideoJSON) -> Int64 {
        let rate = snapshot["sequence"]["settings"]["frame_rate"]
        return max(1, 254_016_000_000 * max(1, rate["den"].int) / max(1, rate["num"].int))
    }

    /// The nominal rate timecodes count frames at: num/den rounded half up, at least 1.
    static func nominalRate(_ snapshot: VideoJSON) -> Int64 {
        let rate = snapshot["sequence"]["settings"]["frame_rate"]
        let num = max(1, rate["num"].int), den = max(1, rate["den"].int)
        return max(1, (2 * num + den) / (2 * den))
    }

    /// num/den rounded half up to two decimals, without trailing zeros: 24, 29.97, 23.98.
    static func rateText(_ snapshot: VideoJSON) -> String {
        let rate = snapshot["sequence"]["settings"]["frame_rate"]
        let num = max(1, rate["num"].int), den = max(1, rate["den"].int)
        let hundredths = (200 * num + den) / (2 * den)
        let (whole, fraction) = (hundredths / 100, hundredths % 100)
        if fraction == 0 { return String(whole) }
        return fraction % 10 == 0 ? "\(whole).\(fraction / 10)" : "\(whole).\(fraction < 10 ? "0" : "")\(fraction)"
    }

    /// `HH:MM:SS:FF` at `rate` frames a second.
    static func timecode(_ frame: Int64, rate: Int64) -> String {
        let frame = max(0, frame), seconds = frame / rate
        func two(_ value: Int64) -> String { value < 10 ? "0\(value)" : String(value) }
        return "\(two(seconds / 3_600)):\(two(seconds / 60 % 60)):\(two(seconds % 60)):\(two(frame % rate))"
    }

    /// The project, format and playhead lines that open the first message and the outline.
    private static func header(_ snapshot: VideoJSON) -> String {
        let sequence = snapshot["sequence"], settings = sequence["settings"], rate = nominalRate(snapshot)
        return SlidesAsk.fill(projectLine, ["name": name(snapshot["project"]["name"].text)])
            + SlidesAsk.fill(formatLine, ["width": String(settings["width"].int), "height": String(settings["height"].int),
                                          "fps": rateText(snapshot), "duration": timecode(sequence["durationFrames"].int, rate: rate)])
            + SlidesAsk.fill(playheadLine, ["timecode": timecode(sequence["playhead"].int / ticksPerFrame(snapshot), rate: rate)])
    }

    /// The tracks, video then audio, with their labels V1, V2… and A1, A2….
    static func tracks(_ snapshot: VideoJSON) -> [(label: String, track: VideoJSON)] {
        let sequence = snapshot["sequence"]
        return sequence["video"].array.enumerated().map { ("V\($0.offset + 1)", $0.element) }
            + sequence["audio"].array.enumerated().map { ("A\($0.offset + 1)", $0.element) }
    }

    /// Every clip in track order, with its track and the track's label.
    private static func clips(_ snapshot: VideoJSON) -> [(item: VideoJSON, track: VideoJSON, label: String)] {
        tracks(snapshot).flatMap { label, track in track["items"].array.map { ($0, track, label) } }
    }

    private static func findClip(_ id: Int64, in snapshot: VideoJSON) -> VideoJSON? {
        clips(snapshot).first { $0.item["clip"].int == id }?.item
    }

    /// `- clip 12, V1, frames 150-300: Sunset.mov; effects gaussian_blur; transitions in cross_dissolve`.
    private static func line(_ item: VideoJSON, track: VideoJSON, label: String) -> String {
        let id = item["clip"]
        let effects: [String] = item["effects"].array.compactMap { effect in
            let name = effect["effect"].text
            if intrinsicEffects.contains(name) { return nil }
            if name == textLayerEffect {
                return SlidesAsk.fill(titleEffect, ["text": title(effect["params"]["text"]["value"].text)])
            }
            return name
        }
        let transitions = track["transitions"].array
        let joined = transitions.filter { $0["to"] == id }.map { SlidesAsk.fill(transitionIn, ["effect": $0["effect"].text]) }
            + transitions.filter { $0["from"] == id }.map { SlidesAsk.fill(transitionOut, ["effect": $0["effect"].text]) }
        return SlidesAsk.fill(clipItem, [
            "id": String(id.int), "track": label, "start": String(item["startFrame"].int), "end": String(item["endFrame"].int),
            "name": name(mediaName(item["name"].text)),
            "effects": effects.isEmpty ? "" : SlidesAsk.fill(clipEffects, ["effects": effects.joined(separator: listSeparator)]),
            "transitions": joined.isEmpty ? "" : SlidesAsk.fill(clipTransitions, ["transitions": joined.joined(separator: listSeparator)]),
        ])
    }
}
