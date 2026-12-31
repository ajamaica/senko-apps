import SwiftUI

/// All editing commands ("Advanced"): every supported command, searchable. Its forms are the raw generic ones
/// (`VideoFieldControl`); the editor's own tools use the curated forms (VideoCommandLabels).
struct VideoTools: View {
    let model: VideosModel
    @VideoFormDraft("page.allCommands.search") private var search = ""

    var body: some View {
        VStack(spacing: SenkoSpace.s0) {
            SenkoSearchField(text: $search, prompt: "Find an editing tool")
                .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8).accessibilityIdentifier("videos.tools.search")
            list
        }
    }

    private var list: some View {
        List(model.commands.filter { $0.supported && (search.isEmpty || videoLocalized(videoCommandTitle($0)).localizedCaseInsensitiveContains(search)
                                                        || $0.label.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search)) }) { command in
            Button { model.toolsCommand = command } label: {
                Label {
                    VStack(alignment: .leading) {
                        // The curated, translated title when the command has one, else the engine's label.
                        Text(verbatim: videoLocalized(videoCommandTitle(command))).foregroundStyle(SenkoColor.ink)
                        if let reason = command.reason { Text(reason).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                    }
                } icon: {
                    Image(systemName: VideoCommandLabels.table[command.id]?.symbol ?? "slider.horizontal.3").foregroundStyle(SenkoColor.ink)
                }
            }.disabled(!command.enabled).listRowBackground(SenkoColor.surface)
        }
        .videoSheetPage()
    }
}

extension EnvironmentValues {
    /// The form belongs to All editing commands: the raw generic fields, not the curated controls.
    @Entry var videoAdvanced = false
}

/// A command's form. From the editor: the curated controls for the commands VideoCommandLabels lists, and the custom
/// forms for trim/move, effect controls, masks and the mixer. In All editing commands: the raw generic form.
struct VideoCommandForm: View {
    @Environment(\.videoAdvanced) private var advanced
    let command: VideoCommand
    let model: VideosModel
    /// A draft (VideoFormDraft): a layout change moving the form to another host keeps the values.
    @VideoFormDraft private var params: [String: VideoJSON]
    init(command: VideoCommand, model: VideosModel) {
        self.command = command; self.model = model
        _params = VideoFormDraft(wrappedValue: Self.initialParams(command, model: model), "params.\(command.id)")
    }
    /// What a form opens with: the selection, the playhead, defaults. A new title is a new clip: never the selected one.
    /// Audio gain with one clip selected targets that clip's sound (`VideosModel.audioGainFormClips`), as Volume does.
    static func initialParams(_ command: VideoCommand, model: VideosModel) -> [String: VideoJSON] {
        var initial: [String: VideoJSON] = [:]
        // A new title is a new clip: it never goes into the selected clip.
        let creates = command.id == "graphics.newText"
        for field in command.fields {
            if field.name == "clip", model.selectedClip != .null, !creates { initial[field.name] = model.selectedClip["clip"] }
            else if field.name == "clips", command.id == "clip.audioGain", let sound = model.audioGainFormClips { initial[field.name] = .array(sound) }
            else if field.name == "clips", model.selectedClip != .null, !creates { initial[field.name] = .array([model.selectedClip["clip"]]) }
            else if field.name == "time" { initial[field.name] = model.snapshot["sequence"]["playhead"] }
            else if field.name == "frame" { initial[field.name] = .integer(model.frame) }
            else if field.defaultValue != .null { initial[field.name] = field.defaultValue }
            else if !field.optional { initial[field.name] = field.initial }
        }
        if command.id == "file.newColorMatte", initial["color"] == nil { initial["color"] = .string(VideoColor.defaultHex) }
        // The engine's default title text, in the app's language (tour item 12).
        if command.id == "graphics.newText", initial["text"] == .string(VideoDefaultNames.engineNewText) { initial["text"] = .string(VideoDefaultNames.newText) }
        if command.id == "sequence.settings" { initial["workingSpace"] = .string(model.workingSpace) }
        // The first effect the selected clip can take: the engine's first choice is a picture effect, which a sound clip
        // would not get.
        if command.id == "effects.apply", let field = command.fields.first(where: { $0.name == "effect" }),
           let first = VideosModel.addableEffects(model.snapshot["effects"].array, allowed: field.choices, clip: model.selectedClip, sequence: model.snapshot["sequence"]).first {
            initial["effect"] = first["id"]
        }
        return initial
    }
    var body: some View {
        if advanced { VideoRawForm(command: command, model: model, params: $params) }
        else if command.id == VideosModel.titlePanelCommand.id { VideoTitlePanel(model: model) }
        else if command.id == VideosModel.transitionPanelCommand.id { VideoTransitionPanel(model: model) }
        else if command.id == "effects.setParam" { VideoEffectControls(model: model) }
        else if command.id == "timeline.move" || command.id == "timeline.trim" { VideoClipTimingForm(command: command, model: model) }
        else if command.id == "masks.add" || command.id == "masks.set" { VideoMaskForm(model: model, creating: command.id == "masks.add") }
        else if command.id == "mixer.setStrip" { VideoMixerForm(model: model) }
        else if let labels = VideoCommandLabels.table[command.id] { VideoCuratedForm(command: command, labels: labels, model: model, params: $params) }
        else { VideoRawForm(command: command, model: model, params: $params) }
    }
}

/// Once per open form: what it opened with is kept, and its values are drafts from now on, so the form shown again elsewhere
/// starts from them, not from where the playhead is by then.
@MainActor private func keepInitial(_ params: Binding<[String: VideoJSON]>, in initial: Binding<[String: VideoJSON]?>) {
    guard initial.wrappedValue == nil else { return }
    let opened = params.wrappedValue
    params.wrappedValue = opened
    initial.wrappedValue = opened
}

// MARK: - Curated form

/// A curated command from its label table: sliders, swatches, toggles, menus, timecode and text in the table's order;
/// hidden fields keep what the form filled (the selection, the playhead, defaults).
private struct VideoCuratedForm: View {
    @Environment(\.videoFormClose) private var dismiss
    let command: VideoCommand
    let labels: VideoCommandLabel
    let model: VideosModel
    @Binding var params: [String: VideoJSON]
    @State private var fonts: [VideoJSON] = []
    /// What the form opened with: a form that edits existing state applies only once something changed.
    @VideoFormDraft("curated.initial") private var initial: [String: VideoJSON]? = nil

    private var visible: [String] {
        labels.order.filter { name in labels.params[name]?.control != .hidden && command.fields.contains { $0.name == name } }
    }
    private var creates: Bool { ["file.newColorMatte", "graphics.newText"].contains(command.id) }
    private var targetsClip: Bool {
        model.selectedClip != .null && !creates && command.fields.contains { $0.name == "clip" || $0.name == "clips" }
    }
    private var valid: Bool { command.enabled && command.fields.allSatisfy { $0.accepts(params[$0.name] ?? .null) } }
    /// Creating (a color clip, a title), adding an effect and one-tap tools apply as they open; the rest edit what is there.
    private var needsChange: Bool {
        !creates && !visible.isEmpty && !labels.params.values.contains { $0.choicesFrom == "effects" }
    }
    private var changed: Bool { initial.map { $0 != params } ?? false }
    private var needsFonts: Bool { labels.params.values.contains { $0.choicesFrom == "fonts" } }

    var body: some View {
        VideoFormScaffold(canApply: valid && (changed || !needsChange), changed: changed, apply: apply) {
            Section {
                ForEach(visible, id: \.self) { name in row(name) }
                if visible.isEmpty { Text("Apply this tool to the current selection.").foregroundStyle(SenkoColor.secondary) }
            } header: {
                if targetsClip { Text("Applies to \(model.selectedClip.mediaName)").textCase(nil) }
            }
            if let reason = command.reason, !command.enabled { Section { Text(reason).foregroundStyle(SenkoColor.secondary) } }
        }
        .onAppear { keepInitial($params, in: $initial) }
        .task { if needsFonts { fonts = await model.titleFonts() } }
    }

    private func apply() { model.runEdit(command.id, params, onSuccess: { dismiss() }) }

    @ViewBuilder private func row(_ name: String) -> some View {
        if let label = labels.params[name] {
            let field = command.fields.first { $0.name == name }
            let id = "videos.form.\(command.id).\(name)"
            switch label.control {
            case .slider:
                if field?.kind == "array" || !(params[name]?.array.isEmpty ?? true) {
                    ForEach(0..<2, id: \.self) { axis in
                        VideoSliderControl(title: axisTitle(name, label, axis), value: axisValue(name, axis), range: range(label, axis: axis),
                                           step: label.step, unit: label.unit, id: "\(id).\(axis == 0 ? "x" : "y")")
                    }
                } else {
                    VideoSliderControl(title: label.label, value: number(name, field, label), range: range(label, axis: nil),
                                       step: label.step, unit: label.unit, id: id)
                }
            case .swatch:
                VideoColorRow(title: label.label, color: Binding(get: { VideoColor.color(hex: params[name]?.text ?? VideoColor.defaultHex) },
                                                                 set: { params[name] = .string(VideoColor.hex($0)) }), model: model, id: id)
            case .toggle:
                VideoToggleRow(title: label.label, isOn: Binding(get: { params[name]?.flag ?? field?.defaultValue.flag ?? false },
                                                                 set: { params[name] = .bool($0) }), id: id)
            case .menu:
                let options = menuOptions(name, label, field)
                VideoMenuRow(title: label.label, options: options, selection: Binding(get: { params[name]?.text ?? options.first?.value ?? "" }, set: {
                    params[name] = $0.isEmpty ? nil : .string($0)
                    // A family's styles change with it.
                    if name == "font" { params["fontStyle"] = nil }
                }), id: id)
                .disabled(label.choicesFrom == "fonts.styles" && params["font"] == nil)
            case .timecode:
                let perFrame = max(1, model.ticksPerFrame)
                VideoTimecodeField(title: label.label, frames: Binding(get: { (params[name]?.int ?? 0) / perFrame }, set: { params[name] = .integer($0 * perFrame) }),
                                   range: 0...Int64.max / perFrame, fps: model.nominalFPS, playhead: model.frame, id: id)
            case .text:
                VideoTextRow(title: label.label, text: Binding(get: { params[name]?.text ?? "" }, set: { params[name] = .string($0) }), id: id)
            case .hidden:
                EmptyView()
            }
        }
    }

    /// The slider's range: the table's, a `frame` bound taking the sequence's width (x, w) or height (y, h).
    private func range(_ label: VideoParamLabel, axis: Int?) -> ClosedRange<Double> {
        let low = label.min ?? 0
        let space = label.bound == "source" ? (model.sourceSize ?? model.frameSize) : model.frameSize
        let high = label.max ?? (label.bound != nil ? Double(axis == 1 ? space.height : space.width) : 100)
        return low...max(low + (label.step ?? 1), high)
    }
    private func axisTitle(_ name: String, _ label: VideoParamLabel, _ axis: Int) -> LocalizedStringKey {
        if name == "size" || name == "box" { return axis == 0 ? "Width" : "Height" }
        return axis == 0 ? "\(Text(label.label)) X" : "\(Text(label.label)) Y"
    }
    private func axisValue(_ name: String, _ axis: Int) -> Binding<Double> {
        Binding(get: { let a = params[name]?.array ?? []; return a.indices.contains(axis) ? a[axis].double : 0 }, set: { next in
            var a = params[name]?.array ?? []; while a.count < 2 { a.append(.number(0)) }; a[axis] = .number(next); params[name] = .array(a)
        })
    }
    /// A number; integer fields stay integers. An unset optional value shows its default (or the range's floor).
    private func number(_ name: String, _ field: VideoField?, _ label: VideoParamLabel) -> Binding<Double> {
        Binding(get: {
            if let value = params[name], value != .null { return value.double }
            if let fallback = field?.defaultValue, fallback != .null { return fallback.double }
            return min(max(0, label.min ?? 0), label.max ?? 0)
        }, set: { next in
            params[name] = field?.kind == "integer" ? .integer(Int64(next.rounded())) : .number(next)
        })
    }
    private func menuOptions(_ name: String, _ label: VideoParamLabel, _ field: VideoField?) -> [VideoMenuOption] {
        var options = label.choiceList.map { VideoMenuOption($0.value, videoKey($0.label)) }
        switch label.choicesFrom {
        case "effects":
            options += VideosModel.addableEffects(model.snapshot["effects"].array, allowed: field?.choices ?? [], clip: model.selectedClip, sequence: model.snapshot["sequence"])
                .map { VideoMenuOption($0["id"].text, verbatim: videoEffectText($0["name"].text, .name)) }
        case "fonts":
            options = [VideoMenuOption("", "Default")] + fonts.map { VideoMenuOption($0["family"].text, verbatim: $0["family"].text) }
        case "fonts.styles":
            let family = fonts.first { $0["family"].text == params["font"]?.text }
            options = [VideoMenuOption("", "Default")] + (family?["styles"].array ?? []).map { style in
                let text = style.text.isEmpty ? style["name"].text : style.text
                return VideoMenuOption(text, verbatim: text)
            }
        default: break
        }
        return options
    }
}

// MARK: - Raw form (All editing commands)

/// The generic form: one native control per engine field, optional fields under More options. Advanced only.
private struct VideoRawForm: View {
    @Environment(\.videoFormClose) private var dismiss
    let command: VideoCommand
    let model: VideosModel
    @Binding var params: [String: VideoJSON]
    @VideoFormDraft("raw.initial") private var initial: [String: VideoJSON]? = nil
    var body: some View {
        VideoFormScaffold(canApply: command.enabled && command.fields.allSatisfy { $0.accepts(params[$0.name] ?? .null) },
                          changed: initial.map { $0 != params } ?? false,
                          apply: { model.runEdit(command.id, params, onSuccess: { dismiss() }) }) {
            Section {
                ForEach(visibleFields.filter { !$0.optional }) { field in control(field) }
                if command.fields.isEmpty { Text("Apply this tool to the current selection.").foregroundStyle(SenkoColor.secondary) }
            } header: {
                if model.selectedClip != .null, command.fields.contains(where: { $0.name == "clip" || $0.name == "clips" }) { Text("Applies to \(model.selectedClip.mediaName)").textCase(nil) }
            }
            let optional = visibleFields.filter(\.optional)
            if !optional.isEmpty { Section("More options") { ForEach(optional) { field in control(field) } } }
            if let reason = command.reason, !command.enabled { Section { Text(reason).foregroundStyle(SenkoColor.secondary) } }
        }
        .onAppear { keepInitial($params, in: $initial) }
    }
    /// The selected clip already fills clip fields, so they are not asked for again.
    private var visibleFields: [VideoField] {
        command.fields.filter { !(model.selectedClip != .null && ($0.name == "clip" || $0.name == "clips")) }
    }
    @ViewBuilder private func control(_ field: VideoField) -> some View {
        VideoFieldControl(field: field, value: Binding(get: { params[field.name] ?? .null }, set: { params[field.name] = $0 == .null ? nil : $0 }))
    }
}

// MARK: - Trim and move

extension VideoTimelineMath {
    /// The clips the Move form asks `timeline.move` to move: those whose row holds another start (frames) than the clip
    /// has. A clip listed at its old start stays there; unlisted, a moved clip's linked partner (its sound) follows it.
    static func moved(_ clips: [VideoJSON], starts: [Int64: Int64]) -> [VideoJSON] {
        clips.filter { clip in starts[clip["clip"].int].map { $0 != clip["startFrame"].int } ?? false }
    }
}

/// Trim: the edge and mode menus and one "Trim by" timecode row with frame steppers. Move: one timecode row per selected
/// clip editing its start (clip and track kept), then Insert and Move linked clips.
private struct VideoClipTimingForm: View {
    @Environment(\.videoFormClose) private var dismiss
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    let command: VideoCommand
    let model: VideosModel
    @VideoFormDraft private var starts: [Int64: Int64]
    @VideoFormDraft("timing.delta") private var delta: Int64 = 0
    @VideoFormDraft("timing.edge") private var edge = "out"
    @VideoFormDraft("timing.mode") private var mode = "regular"
    @VideoFormDraft("timing.insert") private var insert = false
    @VideoFormDraft("timing.linked") private var linked = true
    init(command: VideoCommand, model: VideosModel) {
        self.command = command; self.model = model
        _starts = VideoFormDraft(wrappedValue: Dictionary(model.selectedClips.map { ($0["clip"].int, $0["startFrame"].int) }, uniquingKeysWith: { a, _ in a }), "timing.starts")
    }
    private var moving: Bool { command.id == "timeline.move" }
    private var labels: VideoCommandLabel? { VideoCommandLabels.table[command.id] }
    private func track(of clip: VideoJSON) -> VideoJSON { model.tracks.first { $0["items"].array.contains { $0["clip"] == clip["clip"] } } ?? .null }
    private var clips: [VideoJSON] { model.selectedClips }
    private var locked: Bool { clips.contains { track(of: $0)["locked"].flag } }
    private var limit: Int64 { Int64.max / max(1, model.ticksPerFrame) }
    private var valid: Bool {
        !clips.isEmpty && !locked && command.enabled && changed
    }
    private var changed: Bool {
        moving ? !VideoTimelineMath.moved(clips, starts: starts).isEmpty : delta != 0
    }
    var body: some View {
        VideoFormScaffold(canApply: valid, changed: changed, apply: apply) {
            if clips.isEmpty { Text("Select a timeline clip first.").foregroundStyle(SenkoColor.secondary) }
            else if locked { Text("Unlock this track before editing its clip.").foregroundStyle(SenkoColor.secondary) }
            else if moving {
                Section {
                    ForEach(clips, id: \.self) { clip in
                        let key = clip["clip"].int
                        // A clip and its sound share a name: the track (V1, A1) tells their rows apart.
                        let name = [clip.mediaName, VideoClipHeader.trackCode(clip: clip, sequence: model.snapshot["sequence"])].compactMap { $0 }.joined(separator: " · ")
                        VideoTimecodeField(title: clips.count == 1 ? videoLabel(command.id, "moves") : "\(Text(verbatim: name)) · \(Text(videoLabel(command.id, "moves")))",
                                           frames: Binding(get: { starts[key] ?? clip["startFrame"].int }, set: { starts[key] = $0 }),
                                           range: 0...limit, fps: model.nominalFPS, playhead: model.frame,
                                           id: clips.count == 1 ? "videos.form.timeline.move.moves" : "videos.form.timeline.move.moves.\(key)")
                            .environment(\.videoFormOwner, "\(key)")
                    }
                } header: { if clips.count == 1, let clip = clips.first { Text(verbatim: clip.mediaName).textCase(nil) } }
                Section {
                    VideoToggleRow(title: videoLabel(command.id, "insert"), isOn: $insert, id: "videos.form.timeline.move.insert")
                    VideoToggleRow(title: videoLabel(command.id, "linked"), isOn: $linked, id: "videos.form.timeline.move.linked")
                } footer: { Text(insert ? "Shifts later clips to make room." : "Replaces clips that overlap the destination.") }
            } else {
                Section {
                    VideoMenuRow(title: videoLabel(command.id, "edge"), options: options("edge"), selection: $edge, id: "videos.form.timeline.trim.edge", symbol: "arrow.left.and.right")
                    VideoMenuRow(title: videoLabel(command.id, "mode"), options: options("mode"), selection: $mode, id: "videos.form.timeline.trim.mode", symbol: "crop")
                } header: { if let clip = clips.first { Text(verbatim: clip.mediaName).textCase(nil) } } footer: {
                    Text(mode == "ripple" ? "Later clips shift to close or make space." : "Other clips stay where they are.")
                }
                Section {
                    VideoTimecodeField(title: videoLabel(command.id, "delta"), frames: $delta, range: -limit...limit, fps: model.nominalFPS, signed: true,
                                       id: "videos.form.timeline.trim.delta")
                } footer: { Text("Positive values move the edge later; negative values move it earlier.") }
            }
        }
        // A start being typed is one of the values Move keeps for each clip; Trim's number is for the clip that went.
        .onChange(of: clips.map { $0["clip"] }) { _, _ in drafts?.endTyping(session, keeping: moving) }
    }
    private func options(_ param: String) -> [VideoMenuOption] {
        (labels?.params[param]?.choiceList ?? []).map { VideoMenuOption($0.value, videoKey($0.label)) }
    }
    private func apply() {
        if moving {
            // Only the rows that were changed: a clip listed at its old start stays there, so a sound left as it was
            // would not follow its picture. Unlisted, the engine carries it along while Move linked clips is on.
            let moves = VideoTimelineMath.moved(clips, starts: starts).compactMap { clip -> VideoJSON? in
                let frame = starts[clip["clip"].int] ?? clip["startFrame"].int
                let ticks = frame.multipliedReportingOverflow(by: model.ticksPerFrame)
                guard !ticks.overflow else { return nil }
                return .object(["clip": clip["clip"], "track": track(of: clip)["id"], "time": .integer(ticks.partialValue)])
            }
            model.runEdit(command.id, ["moves": .array(moves), "insert": .bool(insert), "copy": .bool(false), "linked": .bool(linked)], onSuccess: { dismiss() })
        } else if let clip = clips.first {
            model.runEdit(command.id, ["clip": clip["clip"], "edge": .string(edge), "mode": .string(mode), "delta": .integer(delta * model.ticksPerFrame)], onSuccess: { dismiss() })
        }
    }
}

// MARK: - Effect controls

/// The selected clip's effects: one menu picks the effect, then every parameter from the engine's paramInfo (sliders
/// with its range and unit, angles −180…180°, toggles, menus, swatches). Point parameters are crosshairs on the paused
/// preview (a drag writes one at once); their X/Y sliders, bounded by the source, wait in "Exact values" (Motion's
/// Position and offsets keep theirs in the list). Apply writes the
/// changed parameters as one History step (one Undo), as keyframes at the playhead when asked.
private struct VideoEffectControls: View {
    @Environment(\.videoFormClose) private var dismiss
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    let model: VideosModel
    @VideoFormDraft("effectControls.index") private var index = 0
    @VideoFormDraft("effectControls.values") private var values: [String: VideoJSON] = [:]
    /// The values as the snapshot held them when loaded: an edit from elsewhere (a crosshair drag, Undo) replaces them.
    @VideoFormDraft("effectControls.base") private var base: [String: VideoJSON] = [:]
    @VideoFormDraft("effectControls.changed") private var changed: Set<String> = []
    @VideoFormDraft("effectControls.keyframe") private var keyframe = false
    /// The clip, and its effects' ids in order, that the values were loaded from.
    @VideoFormDraft("effectControls.source") private var source: [VideoJSON] = []
    /// Loaded once per open form: the same form shown again after a layout change keeps its edits.
    @VideoFormDraft("effectControls.started") private var started = false
    /// Counts the loads: what is typed is for the effect loaded last (`videoFormOwner`).
    @VideoFormDraft("effectControls.loads") private var loads = 0
    /// The points with a crosshair (their sliders wait in Exact values). Motion's Position (the clip box's) and offsets
    /// stay in the main list.
    private var pointInfos: [VideoJSON] { infos.filter { VideosModel.isPreviewPoint($0, effect: instance["effect"].text) } }
    private var instances: [VideoJSON] { model.selectedClip["effects"].array }
    private var instance: VideoJSON { instances.indices.contains(index) ? instances[index] : .null }
    private var infos: [VideoJSON] { model.effectDefinition(instance["effect"].text)["paramInfo"].array }
    var body: some View {
        VideoFormScaffold(canApply: !changed.isEmpty, changed: !changed.isEmpty, apply: apply) {
            if instances.isEmpty {
                SenkoSectionEmpty("No effects on this clip", systemImage: "camera.filters", message: "Add an effect, then adjust its settings here.") {
                    Button { model.openForm("effects.apply") } label: {
                        Label("Add effect", systemImage: "camera.filters")
                    }.buttonStyle(.senko(.primary, fullWidth: false)).fixedSize()
                }.listRowBackground(Color.clear)
            } else {
                Section {
                    VideoMenuRow(title: "Effect", options: instances.enumerated().map { offset, instance in
                        VideoMenuOption(String(offset), verbatim: videoEffectText(model.effectDefinition(instance["effect"].text)["name"].text.isEmpty ? instance["effect"].text : model.effectDefinition(instance["effect"].text)["name"].text, .name))
                    }, selection: Binding(get: { String(index) }, set: { index = Int($0) ?? 0 }), id: "videos.form.effects.setParam.effect", symbol: "camera.filters")
                } header: { Text(verbatim: model.selectedClip.mediaName).textCase(nil) }
                Section {
                    ForEach(infos.filter { !pointInfos.contains($0) }, id: \.self) { info in row(info) }
                    if infos.isEmpty { Text("This effect has no settings.").foregroundStyle(SenkoColor.secondary) }
                }
                if !pointInfos.isEmpty {
                    VideoExactValues(model: model) { ForEach(pointInfos, id: \.self) { info in row(info) } }
                }
                if infos.contains(where: { $0["animatable"].flag }) {
                    Section {
                        VideoToggleRow(title: "Keyframe at playhead", isOn: $keyframe, id: "videos.form.effects.setParam.keyframe")
                    } footer: { Text("Changed settings become keyframes at the playhead and animate from there.") }
                }
            }
        }
        .environment(\.videoFormOwner, "\(index).\(loads)")
        // The effect added last (not a built-in one such as Motion): the one just applied is the one to adjust.
        .onAppear {
            guard !started else { reload(); return }
            started = true
            start()
        }
        .onChange(of: index) { _, _ in load() }
        .onChange(of: model.snapshot["revision"]) { _, _ in reload() }
        .onChange(of: model.selectedClip["clip"]) { _, _ in reload() }
        .onChange(of: values) { _, _ in showPoints() }
        // The points leave the preview when the form closes (VideosModel.formChanged), not when it moves to another host or
        // hides behind another inspector tab.
    }
    private func row(_ info: VideoJSON) -> some View {
        let param = info["id"].text
        return VideoEffectParamRow(info: info, value: Binding(get: { values[param] ?? .null }, set: { values[param] = $0; changed.insert(param) }),
                                   frame: model.frameSize, source: model.sourceSize, model: model, id: "videos.form.effects.setParam.\(param)",
                                   effect: instance["effect"].text)
    }
    private func stored(_ info: VideoJSON) -> VideoJSON {
        let stored = instance["params"][info["id"].text]["value"]
        return stored == .null ? info["default"] : stored
    }
    private func start() {
        let applied = Set(model.commands.first { $0.id == "effects.apply" }?.fields.first { $0.name == "effect" }?.choices ?? [])
        index = instances.lastIndex { applied.contains($0["effect"].text) } ?? 0
        load()
    }
    private var sourceNow: [VideoJSON] { [model.selectedClip["clip"]] + instances.map { $0["effect"] } }
    /// The clip is the one the values are for, and the effect at `index` too. Effects have no ids of their own: one that went
    /// may be this one when another of its kind took its place.
    private var sameSource: Bool {
        let now = sourceNow, upTo = index + 2
        guard source.count >= upTo, now.prefix(upTo) == source.prefix(upTo) else { return false }
        return now.count >= source.count || !source.dropFirst(upTo).contains(source[upTo - 1])
    }
    /// The values of the effect at `index`, in place of those of another and of what is being typed for it.
    private func load() {
        drafts?.endTyping(session, keeping: false)
        loads += 1
        source = sourceNow
        var loaded: [String: VideoJSON] = [:]
        for info in infos { loaded[info["id"].text] = stored(info) }
        values = loaded; base = loaded; changed = []; keyframe = false
        showPoints()
    }
    /// The project changed under the form. Another clip or effect is in the place of the one it was for: its changes go, and
    /// what is typed with them. Else each parameter it changed takes the new value (an unsaved edit of it is
    /// replaced); the others keep their edits.
    private func reload() {
        guard sameSource else { return start() }
        source = sourceNow
        for info in infos {
            let param = info["id"].text, now = stored(info)
            guard now != base[param] else { continue }
            base[param] = now; values[param] = now; changed.remove(param)
        }
        showPoints()
    }
    /// The effect's point parameters as crosshairs on the preview, with the unsaved slider edits.
    private func showPoints() {
        guard model.selectedClip != .null, instances.indices.contains(index) else { model.endPreviewShape(); return }
        model.showPointsOnPreview(clip: model.selectedClip["clip"].int, effect: index)
        let points = Set(pointInfos.map { $0["id"].text })
        model.previewPointValues = values.filter { changed.contains($0.key) && points.contains($0.key) }
    }
    /// The changed parameters as one step "Edit <effect>" (VideosModel.applyEffectParams).
    private func apply() {
        model.applyEffectParams(values.filter { changed.contains($0.key) }, effect: index, keyframe: keyframe, onSuccess: { dismiss() })
    }
}

// MARK: - Masks

/// Create mask: shape, then (in "Exact values") centre and size sliders bounded by the source; the polygon and Bézier
/// start as that box. Creating opens Mask controls on the new mask. Mask controls: name, inverted, mode, tracking,
/// feather, opacity and expansion, with the mask drawn on the paused preview (drag a vertex, a tangent or the inside).
private struct VideoMaskForm: View {
    @Environment(\.videoFormClose) private var dismiss
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    let model: VideosModel
    let creating: Bool
    @VideoFormDraft("mask.selection") private var selection = ""
    @VideoFormDraft("mask.shape") private var shape = "ellipse"
    @VideoFormDraft("mask.centerX") private var centerX = 0.0
    @VideoFormDraft("mask.centerY") private var centerY = 0.0
    @VideoFormDraft("mask.width") private var width = 0.0
    @VideoFormDraft("mask.height") private var height = 0.0
    @VideoFormDraft("mask.name") private var name = ""
    @VideoFormDraft("mask.inverted") private var inverted = false
    @VideoFormDraft("mask.mode") private var mode = "add"
    @VideoFormDraft("mask.trackMethod") private var trackMethod = "position"
    @VideoFormDraft("mask.trackTouched") private var trackTouched = false
    @VideoFormDraft("mask.feather") private var feather = 10.0
    @VideoFormDraft("mask.opacity") private var opacity = 100.0
    @VideoFormDraft("mask.expansion") private var expansion = 0.0
    private var command: String { creating ? "masks.add" : "masks.set" }
    private var labels: VideoCommandLabel? { VideoCommandLabels.table[command] }
    private var masks: [VideoJSON] { model.snapshot["masks"]["masks"].array.filter { $0["clip"] == model.selectedClip["clip"] } }
    private var mask: VideoJSON { masks.first { key($0) == selection } ?? .null }
    private func key(_ mask: VideoJSON) -> String { "\(mask["effect"].int)-\(mask["mask"].int)" }
    /// Masks live in the clip's source pixels (the table's `source` bound): the sliders and defaults follow the source size,
    /// the frame only while it is unknown.
    private var bounds: CGSize { model.sourceSize ?? model.frameSize }
    /// What Mask controls loaded: Apply waits for a change.
    @VideoFormDraft("mask.loaded") private var loaded: [VideoJSON] = []
    /// Set up once per open form (VideoEffectControls.started).
    @VideoFormDraft("mask.started") private var started = false
    private var current: [VideoJSON] {
        [.string(name), .bool(inverted), .string(mode), .string(trackMethod), .number(feather), .number(opacity), .number(expansion)]
    }
    private var valid: Bool {
        guard model.selectedClip != .null else { return false }
        return creating ? width > 0 && height > 0 : changed
    }
    private var changed: Bool {
        guard creating else { return mask != .null && current != loaded }
        return started && (shape != "ellipse" || [centerX, centerY, width, height] != Self.box(in: bounds))
    }
    /// A new mask's centre and size: the middle half of the picture.
    private static func box(in bounds: CGSize) -> [Double] {
        let half = [Double(bounds.width / 2).rounded(), Double(bounds.height / 2).rounded()]
        return half + half
    }
    var body: some View {
        VideoFormScaffold(canApply: valid, changed: changed, apply: apply) {
            if creating {
                Section {
                    VideoMenuRow(title: videoLabel(command, "shape"), options: options("shape"), selection: $shape, id: "videos.form.masks.add.shape", symbol: "square.on.circle")
                } header: { Text(verbatim: model.selectedClip.mediaName).textCase(nil) } footer: {
                    Text("After you create the mask, drag its points on the preview.")
                }
                VideoExactValues(model: model) {
                    VideoSliderControl(title: "\(Text(videoLabel(command, "center"))) X", value: $centerX, range: 0...max(1, bounds.width), step: 1, unit: "px", id: "videos.form.masks.add.center.x")
                    VideoSliderControl(title: "\(Text(videoLabel(command, "center"))) Y", value: $centerY, range: 0...max(1, bounds.height), step: 1, unit: "px", id: "videos.form.masks.add.center.y")
                    VideoSliderControl(title: "Width", value: $width, range: 0...max(1, bounds.width), step: 1, unit: "px", id: "videos.form.masks.add.size.x")
                    VideoSliderControl(title: "Height", value: $height, range: 0...max(1, bounds.height), step: 1, unit: "px", id: "videos.form.masks.add.size.y")
                }
            } else if masks.isEmpty {
                SenkoSectionEmpty("No masks on this clip", systemImage: "circle.dashed", message: "Create a mask to limit an effect to part of the frame.") {
                    Button { model.openForm("masks.add") } label: {
                        Label("Create mask", systemImage: "plus")
                    }.buttonStyle(.senko(.primary, fullWidth: false)).fixedSize()
                }.listRowBackground(Color.clear)
            } else {
                Section {
                    if masks.count > 1 {
                        VideoMenuRow(title: "Mask", options: masks.map { VideoMenuOption(key($0), verbatim: VideoDefaultNames.mask($0["name"].text)) }, selection: $selection,
                                     id: "videos.form.masks.set.mask", symbol: "circle.dashed")
                    }
                    VideoTextRow(title: videoLabel(command, "name"), text: $name, id: "videos.form.masks.set.name")
                    VideoToggleRow(title: videoLabel(command, "inverted"), isOn: $inverted, id: "videos.form.masks.set.inverted")
                    VideoMenuRow(title: videoLabel(command, "mode"), options: options("mode"), selection: $mode, id: "videos.form.masks.set.mode", symbol: "circle.lefthalf.filled")
                    VideoMenuRow(title: videoLabel(command, "trackMethod"), options: options("trackMethod"),
                                 selection: Binding(get: { trackMethod }, set: { trackMethod = $0; trackTouched = true }), id: "videos.form.masks.set.trackMethod", symbol: "scope")
                } header: { Text(verbatim: model.selectedClip.mediaName).textCase(nil) }
                Section {
                    slider("feather", $feather)
                    slider("opacity", $opacity)
                    slider("expansion", $expansion)
                }
                Section {
                    Button(role: .destructive) {
                        model.runEdit("masks.remove", ["clip": model.selectedClip["clip"], "effect": mask["effect"], "mask": mask["mask"]], onSuccess: { dismiss() })
                    } label: { Label("Delete mask", systemImage: "trash") }
                        .foregroundStyle(SenkoColor.error).disabled(model.busy).accessibilityIdentifier("videos.form.masks.set.delete")
                }
            }
        }
        .onAppear {
            if started {
                if !creating, mask != .null { model.showMaskOnPreview(clip: mask["clip"].int, effect: Int(mask["effect"].int), mask: Int(mask["mask"].int)) }
                return
            }
            started = true
            start()
        }
        .onChange(of: selection) { _, _ in load() }
        .onChange(of: model.selectedClip["clip"]) { _, _ in start() }
        .environment(\.videoFormOwner, "\(model.selectedClip["clip"].int).\(selection)")
        // The mask leaves the preview when the form closes (VideosModel.formChanged).
    }
    private func options(_ param: String) -> [VideoMenuOption] {
        (labels?.params[param]?.choiceList ?? []).map { VideoMenuOption($0.value, videoKey($0.label)) }
    }
    private func slider(_ param: String, _ value: Binding<Double>) -> some View {
        let label = labels?.params[param]
        return VideoSliderControl(title: label?.label ?? LocalizedStringKey(param), value: value, range: (label?.min ?? 0)...(label?.max ?? 100),
                                  step: label?.step, unit: label?.unit, id: "videos.form.masks.set.\(param)")
    }
    private func start() {
        let box = Self.box(in: bounds)
        centerX = box[0]; centerY = box[1]; width = box[2]; height = box[3]
        // The engine's selected mask (the one just created), else the first.
        selection = (masks.first { $0["selected"].flag } ?? masks.first).map(key) ?? ""
        load()
    }
    /// The picked mask's values, in place of another's and of what is being typed for it.
    private func load() {
        drafts?.endTyping(session, keeping: false)
        guard mask != .null else { return }
        if !creating { model.showMaskOnPreview(clip: mask["clip"].int, effect: Int(mask["effect"].int), mask: Int(mask["mask"].int)) }
        name = VideoDefaultNames.mask(mask["name"].text); inverted = mask["inverted"].flag; mode = mask["mode"].text.lowercased()
        let method = mask["trackMethod"].text.lowercased().filter(\.isLetter)
        trackMethod = ["position", "positionRotation", "positionScaleRotation"].first { $0.lowercased() == method } ?? "position"
        trackTouched = false
        feather = mask["feather"].double; opacity = mask["opacity"].double; expansion = mask["expansion"].double
        loaded = current
    }
    private func apply() {
        let clip = model.selectedClip
        if creating {
            // No effect named: the engine masks the clip's Opacity.
            var params: [String: VideoJSON] = ["clip": clip["clip"], "shape": .string(shape),
                                               "center": .array([.number(centerX), .number(centerY)]), "size": .array([.number(width), .number(height)])]
            // The engine draws a Bézier only from points: it starts as the box.
            if shape == "bezier" {
                let (x0, y0, x1, y1) = (centerX - width / 2, centerY - height / 2, centerX + width / 2, centerY + height / 2)
                let zero = VideoJSON.array([.number(0), .number(0)])
                params["path"] = .object(["closed": .bool(true), "vertices": .array([(x0, y0), (x1, y0), (x1, y1), (x0, y1)].map {
                    .object(["p": .array([.number($0.0), .number($0.1)]), "in": zero, "out": zero])
                })])
            }
            // Then Mask controls on the new mask (the engine selects it), drawn on the preview to shape it there.
            model.runEdit("masks.add", params, onSuccess: { model.openForm("masks.set") })
        } else {
            var params: [String: VideoJSON] = ["clip": clip["clip"], "effect": mask["effect"], "mask": mask["mask"],
                                               "inverted": .bool(inverted), "mode": .string(mode), "feather": .number(feather),
                                               "opacity": .number(opacity), "expansion": .number(expansion), "time": model.snapshot["sequence"]["playhead"]]
            if trackTouched { params["trackMethod"] = .string(trackMethod) }
            // The name is written only when it was edited: a localized "Mask (1)" stays the engine's name.
            if name != VideoDefaultNames.mask(mask["name"].text) { params["name"] = .string(name) }
            model.runEdit("masks.set", params, onSuccess: { dismiss() })
        }
    }
}

/// The engine's default names, shown in the app's language. They are project content once the user renames them.
enum VideoDefaultNames {
    /// `graphics.newText`'s default text.
    static let engineNewText = "New Text" // l10n-ok: the engine's default, compared, never shown
    static var newText: String { AppLocalized("New Text") }
    /// A mask the engine named `Mask (n)` reads as the localized "Mask (n)"; any other name as it is.
    static func mask(_ name: String) -> String {
        guard let match = name.wholeMatch(of: /Mask \((\d+)\)/), let n = Int(match.1) else { return name }
        return AppLocalized("Mask (\(n))")
    }
}

// MARK: - Mixer

/// One strip: the track menu (every strip, by name), volume and pan sliders, mute and solo, automation, and the output
/// (Mix or a submix other than this one; the Mix strip has none).
private struct VideoMixerForm: View {
    @Environment(\.videoFormClose) private var dismiss
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    let model: VideosModel
    @VideoFormDraft("mixer.strip") private var strip = ""
    @VideoFormDraft("mixer.volume") private var volume = 0.0
    @VideoFormDraft("mixer.pan") private var pan = 0.0
    @VideoFormDraft("mixer.muted") private var muted = false
    @VideoFormDraft("mixer.solo") private var solo = false
    @VideoFormDraft("mixer.output") private var output = "Mix"
    @VideoFormDraft("mixer.mode") private var mode = "Read"
    private var labels: VideoCommandLabel? { VideoCommandLabels.table["mixer.setStrip"] }
    private var strips: [VideoJSON] { model.snapshot["mixer"]["strips"].array }
    private var selected: VideoJSON { strips.first { $0["ref"].text == strip } ?? .null }
    private var isMix: Bool { selected["kind"].text == "mix" }
    /// What the strip loaded with: Apply waits for a change.
    @VideoFormDraft("mixer.loaded") private var loaded: [VideoJSON] = []
    /// Set up once per open form (VideoEffectControls.started).
    @VideoFormDraft("mixer.started") private var started = false
    private var current: [VideoJSON] { [.number(volume), .number(pan), .bool(muted), .bool(solo), .string(output), .string(mode)] }
    private var changed: Bool { started && current != loaded }
    var body: some View {
        VideoFormScaffold(canApply: selected != .null && changed, changed: changed, apply: apply) {
            Section {
                VideoMenuRow(title: videoLabel("mixer.setStrip", "strip"), options: VideoMixerChoices.strips(strips), selection: $strip, id: "videos.form.mixer.setStrip.strip", symbol: "waveform")
                slider("volumeDb", $volume)
                if !isMix {
                    VideoSliderControl(title: videoLabel("mixer.setStrip", "pan"), value: $pan, range: -100...100, step: 1, format: VideoValueFormat.pan, origin: 0, id: "videos.form.mixer.setStrip.pan")
                    VideoToggleRow(title: videoLabel("mixer.setStrip", "muted"), isOn: $muted, id: "videos.form.mixer.setStrip.muted")
                    VideoToggleRow(title: videoLabel("mixer.setStrip", "solo"), isOn: $solo, id: "videos.form.mixer.setStrip.solo")
                }
            }
            Section {
                VideoMenuRow(title: videoLabel("mixer.setStrip", "mode"), options: (labels?.params["mode"]?.choiceList ?? []).map { VideoMenuOption($0.value, videoKey($0.label)) },
                             selection: $mode, id: "videos.form.mixer.setStrip.mode", symbol: "waveform.path")
                if !isMix {
                    VideoMenuRow(title: videoLabel("mixer.setStrip", "output"), options: VideoMixerChoices.outputs(strips, editing: strip), selection: $output, id: "videos.form.mixer.setStrip.output", symbol: "speaker.wave.2")
                }
            } footer: {
                Text("Track volume and pan apply to every clip on this track. Read plays existing automation. Lane keyframes are available in Editing tools.")
            }
        }
        .onAppear { if !started { started = true; strip = strips.first?["ref"].text ?? ""; load() } }
        .onChange(of: strip) { _, _ in load() }
        .environment(\.videoFormOwner, strip)
    }
    private func slider(_ param: String, _ value: Binding<Double>) -> some View {
        let label = labels?.params[param]
        return VideoSliderControl(title: videoLabel("mixer.setStrip", param), value: value, range: (label?.min ?? -96)...(label?.max ?? 15),
                                  step: label?.step, unit: label?.unit, id: "videos.form.mixer.setStrip.\(param)")
    }
    private func load() {
        drafts?.endTyping(session, keeping: false)
        volume = selected["volumeDb"].double; pan = selected["pan"].double; muted = selected["muted"].flag; solo = selected["solo"].flag
        output = selected["output"].text.isEmpty ? "Mix" : selected["output"].text; mode = selected["mode"].text.isEmpty ? "Read" : selected["mode"].text
        loaded = current
    }
    private func apply() {
        var params: [String: VideoJSON] = ["strip": .string(strip), "volumeDb": .number(volume), "mode": .string(mode)]
        if !isMix { params["pan"] = .number(pan); params["muted"] = .bool(muted); params["solo"] = .bool(solo); params["output"] = .string(output) }
        model.runEdit("mixer.setStrip", params, onSuccess: { dismiss() })
    }
}

/// The mixer menus' choices (command-labels.json `choicesFrom`).
enum VideoMixerChoices {
    /// `mixer.strips`: every strip, value its ref (A1, S1, Mix), label its name (the ref when the name is empty).
    static func strips(_ strips: [VideoJSON]) -> [VideoMenuOption] {
        strips.map { VideoMenuOption($0["ref"].text, verbatim: $0["name"].text.isEmpty ? $0["ref"].text : $0["name"].text) }
    }
    /// Output: Mix, then `mixer.submixes` (strips of kind submix) other than the strip being edited.
    static func outputs(_ strips: [VideoJSON], editing: String) -> [VideoMenuOption] {
        [VideoMenuOption("Mix", "Mix")] + strips.filter { $0["kind"].text == "submix" && $0["ref"].text != editing }
            .map { VideoMenuOption($0["ref"].text, verbatim: $0["name"].text.isEmpty ? $0["ref"].text : $0["name"].text) }
    }
}

// MARK: - Model helpers

extension VideosModel {
    /// Every selected timeline clip, in track order.
    var selectedClips: [VideoJSON] {
        let selection = snapshot["sequence"]["selection"].array
        return tracks.flatMap { $0["items"].array }.filter { selection.contains($0["clip"]) }
    }
    /// The sequence frame in pixels (1920 × 1080 until a project is open).
    var frameSize: CGSize {
        let settings = snapshot["sequence"]["settings"]
        return CGSize(width: Double(max(1, settings["width"].int == 0 ? 1920 : settings["width"].int)),
                      height: Double(max(1, settings["height"].int == 0 ? 1080 : settings["height"].int)))
    }
    /// Frames per second, rounded (timecode's frame field).
    var nominalFPS: Int64 {
        let rate = snapshot["sequence"]["settings"]["frame_rate"]
        return max(1, Int64((Double(max(1, rate["num"].int)) / Double(max(1, rate["den"].int))).rounded()))
    }
    /// The selected clip's source size in pixels (masks and the anchor point live there); nil when unknown.
    var sourceSize: CGSize? {
        let size = selectedClip["sourceSize"].array
        guard size.count == 2, size[0].double > 0, size[1].double > 0 else { return nil }
        return CGSize(width: size[0].double, height: size[1].double)
    }
    func effectDefinition(_ id: String) -> VideoJSON { snapshot["effects"].array.first { $0["id"].text == id } ?? .null }
}

// MARK: - Generic fields (All editing commands)

extension VideoJSON: Hashable { func hash(into hasher: inout Hasher) { hasher.combine(try? data()) } }
private extension VideoJSON {
    var isValidInput: Bool {
        switch self {
        case .number(let number): return number.isFinite
        case .object(let map): return map["__invalidVideoField"] == nil && map.values.allSatisfy(\.isValidInput)
        case .array(let entries): return entries.allSatisfy(\.isValidInput)
        default: return true
        }
    }
}

extension VideoField {
    var initial: VideoJSON {
        if defaultValue != .null { return defaultValue }
        switch kind { case "array": return .array([]); case "object": return .object(Dictionary(uniqueKeysWithValues: children.filter { !$0.optional }.map { ($0.name, $0.initial) }))
        case "bool": return .bool(false); case "integer", "time": return .integer(0); case "number": return .number(0)
        case "color": return .string(VideoColor.defaultHex); case "path": return .object(["closed": .bool(true), "vertices": .array([])]); case "choice": return .string(choices.first ?? ""); default: return .string("") }
    }
    func accepts(_ value: VideoJSON) -> Bool {
        if value == .null { return optional }
        if !value.isValidInput { return false }
        switch kind {
        case "path": return value["vertices"].array.count >= 3 && value["vertices"].array.allSatisfy { vertex in ["p", "in", "out"].allSatisfy { key in vertex[key].array.count == 2 && vertex[key].array.allSatisfy { if case .integer = $0 { return true }; if case .number = $0 { return true }; return false } } }
        case "integer", "time": if case .integer = value { return true }; return false
        case "number": switch value { case .number, .integer: return true; default: return false }
        case "color": return value.text.range(of: "^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$", options: .regularExpression) != nil
        case "object": return children.allSatisfy { $0.accepts(value[$0.name]) }
        case "array": return value.array.allSatisfy { children.first?.accepts($0) ?? true }
        default: return true
        }
    }
}

/// The raw generic control for one engine field (All editing commands only): nested objects and lists, typed numbers
/// and the value type picker stay here, behind Advanced.
struct VideoFieldControl: View {
    let field: VideoField
    @Binding var value: VideoJSON
    var body: some View { AnyView(content) }
    @ViewBuilder private var content: some View {
        if field.optional {
            if field.kind == "bool" {
                Toggle(field.label, isOn: Binding(get: { value.flag }, set: { value = $0 ? .bool(true) : .null }))
            } else {
                Toggle("Set \(field.label)", isOn: Binding(get: { value != .null }, set: { value = $0 ? field.initial : .null }))
            }
        }
        if (value != .null && !(field.optional && field.kind == "bool")) || !field.optional {
            switch field.kind {
            case "path": VideoPathControl(value: $value)
            case "object":
                DisclosureGroup {
                    ForEach(field.children) { child in
                        VideoFieldControl(field: child, value: Binding(get: { value[child.name] }, set: { newValue in
                            var map: [String: VideoJSON] = [:]; if case .object(let stored) = value { map = stored }
                            map[child.name] = newValue == .null ? nil : newValue; value = .object(map)
                        }))
                    }
                } label: { Label(field.label, systemImage: "curlybraces") }
            case "array":
                DisclosureGroup {
                    ForEach(Array(value.array.enumerated()), id: \.offset) { index, _ in
                        if let child = field.children.first {
                            VideoFieldControl(field: child, value: Binding(get: { value.array.indices.contains(index) ? value.array[index] : .null }, set: { v in
                                var array = value.array; if array.indices.contains(index) { array[index] = v; value = .array(array) }
                            }))
                        }
                        Button("Remove entry", systemImage: "minus.circle", role: .destructive) { var array = value.array; array.remove(at: index); value = .array(array) }.foregroundStyle(SenkoColor.error)
                    }
                    Button("Add entry", systemImage: "plus.circle") { value = .array(value.array + [field.children.first?.initial ?? .string("")]) }
                } label: { Label(field.label, systemImage: "list.bullet") }
            case "bool": Toggle(field.label, isOn: Binding(get: { value.flag }, set: { value = .bool($0) }))
            case "choice": Picker(selection: Binding(get: { value.text }, set: { value = .string($0) })) { ForEach(field.choices, id: \.self) { Text($0).tag($0) } } label: { Label(field.label, systemImage: "list.bullet") }
            case "integer", "time", "number", "color": VideoScalarInput(field: field, value: $value)
            case "value": VideoUnionInput(field: field, value: $value)
            default: LabeledContent(field.label) { TextField(field.label, text: Binding(get: { value.text }, set: { value = .string($0) })).multilineTextAlignment(.trailing) }
            }
        }
    }
}

private struct VideoScalarInput: View {
    let field: VideoField
    @Binding var value: VideoJSON
    @State private var text = ""
    @State private var lastEditedValue = VideoJSON.null
    private var formattedValue: String { field.kind == "color" ? value.text : field.kind == "integer" ? String(value.int) : String(field.kind == "time" ? value.double / 254_016_000_000 : value.double) }
    private var label: String { field.name == "seconds" ? AppLocalized("Duration · seconds") : field.kind == "time" ? AppLocalized("\(field.label) · seconds") : field.label }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if field.kind == "color" {
                ColorPicker(label, selection: Binding(get: { VideoColor.color(hex: value.text) }, set: { text = VideoColor.hex($0) }), supportsOpacity: false)
            }
            LabeledContent(field.kind == "color" ? AppLocalized("Hex color") : label) {
                TextField(label, text: $text).multilineTextAlignment(.trailing)
                    .keyboardType(field.kind == "color" ? .asciiCapable : .numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            if !field.accepts(value) {
                VideoValidationNote(text: field.kind == "color" ? "Enter a hex color, such as #AF451F." : field.kind == "integer" ? "Enter a whole number." : "Enter a finite number within range.")
            }
        }.onAppear {
            lastEditedValue = value; text = formattedValue
        }.onChange(of: value) { _, next in
            if next != lastEditedValue, field.accepts(next) { text = formattedValue }
        }.onChange(of: text) { _, input in
            let clean = input.trimmingCharacters(in: .whitespaces)
            let next: VideoJSON
            if field.kind == "color" { next = .string(clean) }
            else if field.kind == "integer", let parsed = Int64(clean) { next = .integer(parsed) }
            else if field.kind != "integer", let parsed = Double(clean.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")), parsed.isFinite {
                if field.kind == "time", let ticks = Int64(exactly: (parsed * 254_016_000_000).rounded()) { next = .integer(ticks) }
                else if field.kind == "number" { next = .number(parsed) }
                else { next = .object(["__invalidVideoField": .string(input)]) }
            } else { next = .object(["__invalidVideoField": .string(input)]) }
            lastEditedValue = next; value = next
        }
    }
}

private struct VideoUnionInput: View {
    let field: VideoField
    @Binding var value: VideoJSON
    @State private var kind = "text"
    var body: some View {
        Picker(selection: Binding(get: { kind }, set: { next in kind = next; value = next == "number" ? .number(0) : next == "integer" ? .integer(0) : next == "bool" ? .bool(false) : .string("") })) { Label("Text", systemImage: "textformat").tag("text"); Label("ID / whole number", systemImage: "number").tag("integer"); Label("Number", systemImage: "textformat.123").tag("number"); Label("Toggle", systemImage: "switch.2").tag("bool") } label: { Label("\(field.label) type", systemImage: "list.bullet") }
            .onAppear { switch value { case .integer: kind = "integer"; case .number: kind = "number"; case .bool: kind = "bool"; default: kind = "text" } }
        VideoFieldControl(field: VideoField(name: field.name, kind: kind, optional: false, choices: [], children: [], defaultValue: .null), value: $value).id(kind)
    }
}

extension VideoField {
    static let path = VideoField(name: "Path", kind: "path", optional: false, choices: [], children: [], defaultValue: .null) // l10n-ok: never shown
    static func number(_ name: String) -> VideoField { VideoField(name: name, kind: "number", optional: false, choices: [], children: [], defaultValue: .number(0)) }
}

/// Clip-pixel vertices and relative Bézier handles (All editing commands). Keeps the engine's full path geometry.
struct VideoPathControl: View {
    @Binding var value: VideoJSON
    private var vertices: [VideoJSON] { value["vertices"].array }
    var body: some View {
        Toggle("Closed path", isOn: Binding(get: { value["closed"] == .null || value["closed"].flag }, set: { set("closed", .bool($0)) }))
        Text("Coordinates are source pixels. Handles are offsets from each vertex.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
        ForEach(Array(vertices.enumerated()), id: \.offset) { index, _ in
            DisclosureGroup {
                point(index, "p")
                DisclosureGroup { point(index, "in"); point(index, "out") } label: { Label("Bézier handles", systemImage: "point.topleft.down.curvedto.point.bottomright.up") }
                Button("Remove vertex", systemImage: "minus.circle", role: .destructive) { var entries = vertices; guard entries.indices.contains(index) else { return }; entries.remove(at: index); set("vertices", .array(entries)) }.foregroundStyle(SenkoColor.error)
            } label: { Label("Vertex \(index + 1)", systemImage: "smallcircle.filled.circle") }
        }
        Button("Add vertex", systemImage: "point.3.connected.trianglepath.dotted") { set("vertices", .array(vertices + [.object(["p": .array([.number(0), .number(0)]), "in": .array([.number(0), .number(0)]), "out": .array([.number(0), .number(0)])])])) }
        if !VideoField.path.accepts(value) { VideoValidationNote(text: "A mask needs at least three vertices with finite coordinates.") }
    }
    private func set(_ key: String, _ next: VideoJSON) { var map: [String: VideoJSON] = [:]; if case .object(let stored) = value { map = stored }; map[key] = next; value = .object(map) }
    /// A vertex's position or handle coordinate; the field's name is its (translated) label.
    private func coordinateLabel(_ key: String, _ axis: String) -> String {
        switch key {
        case "p": AppLocalized("Position \(axis)")
        case "in": AppLocalized("Incoming \(axis)")
        default: AppLocalized("Outgoing \(axis)")
        }
    }
    @ViewBuilder private func point(_ index: Int, _ key: String) -> some View {
        ForEach(0..<2, id: \.self) { axis in
            VideoFieldControl(field: .number(coordinateLabel(key, axis == 0 ? "X" : "Y")), value: Binding(get: {
                guard vertices.indices.contains(index) else { return .number(0) }
                let coordinates = vertices[index][key].array
                return coordinates.indices.contains(axis) ? coordinates[axis] : .number(0)
            }, set: { coordinate in
                var entries = vertices; guard entries.indices.contains(index) else { return }
                var vertex: [String: VideoJSON] = [:]; if case .object(let stored) = entries[index] { vertex = stored }
                var coordinates = vertex[key]?.array ?? []; if coordinates.count != 2 { coordinates = [.number(0), .number(0)] }
                coordinates[axis] = coordinate; vertex[key] = .array(coordinates); entries[index] = .object(vertex); set("vertices", .array(entries))
            }))
        }
    }
}

extension VideoField {
    /// Engine names are identifiers ("newClip", "db"); show sentence-case labels (All editing commands: the known ones
    /// translated, the engine's other field names in English).
    var label: String {
        if name.contains(" ") { return name }
        switch name {
        case "fps": return AppLocalized("Frame rate")
        case "db": return AppLocalized("Gain · dB")
        case "relative": return AppLocalized("Relative to current gain")
        case "newClip": return AppLocalized("Create a new clip")
        case "fontStyle": return AppLocalized("Font style")
        case "clips": return AppLocalized("Clips")
        default: break
        }
        return videoTitle(name.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression).replacingOccurrences(of: "_", with: " "))
    }
}

/// Sentence case for engine command labels: "Audio Gain…" reads "Audio gain".
func videoTitle(_ raw: String) -> String {
    let words = raw.trimmingCharacters(in: CharacterSet(charactersIn: "…. ")).split(separator: " ").map(String.init) // l10n-ok: trimmed characters
    return words.enumerated().map { index, word in
        // Acronyms, words with a capital inside (kHz, DeEsser) and Hz stay as they are (office_strings.py's video_title).
        if word.count > 1, word == word.uppercased() || word.dropFirst() != word.dropFirst().lowercased() || word == "Hz" { return word } // l10n-ok: a unit
        return index == 0 ? word.prefix(1).uppercased() + word.dropFirst().lowercased() : word.lowercased()
    }.joined(separator: " ")
}

/// English words Videos looks up under a context key, because the app's plain key means something else in some locales
/// ("Split" splits Slides table cells, German "Teilen", which is also Share). Mirrored by office_strings.py's
/// VIDEOS_CONTEXT_KEYS; each context key's English value is the plain word.
let videoContextKeys: [String: String] = [
    "Split": "Split (clip)",
    "Start": "Start (edge)",
    "End": "End (edge)",
    "Center": "Center (point)",
    "Frame": "Frame (video)",
    "Time": "Time (timeline)",
    "Temperature": "Temperature (color)",
    "Normal": "Normal (blend mode)",
    "Highlight": "Highlight (tonal range)",
    "Dissolve": "Dissolve (blend mode)",
    "Linear": "Linear (interpolation)",
    "Reverse": "Reverse (effect)",
    "Duration": "Duration (clip)",
    "Title": "Title (text clip)",
    "Background": "Background (color)",
    "Slide": "Slide (transition)",
    "From": "From (color)",
    "Forward": "Forward (direction)",
    "Bypass": "Bypass (effect)",
    "Feedback": "Feedback (audio)",
    "Duplicate": "Duplicate (clip)",
    "Transition": "Transition (video)",
    "Style": "Style (font)",
]

/// The catalog key for a run-time English string: its Videos context key, else itself.
func videoKey(_ english: String) -> LocalizedStringKey { LocalizedStringKey(videoContextKeys[english] ?? english) }

/// A run-time string key (a curated table label, an effect catalog string) in the app's language; English when the
/// catalog lacks it.
func videoLocalized(_ english: String) -> String {
    english.isEmpty ? english : AppBundle.current.localizedString(forKey: videoContextKeys[english] ?? english, value: english, table: nil)
}

/// Where an effect-catalog string shows. The catalog is its own context: an effect name takes only
/// `videoEffectNameKeys` ("Frame" is a border there), labels and options take `videoContextKeys` with their overrides.
/// Mirrored by office_strings.py's VIDEOS_EFFECT_*_KEYS (test_office_strings.py compares them).
enum VideoEffectRole { case name, label, option }
let videoEffectNameKeys: [String: String] = [
    "Frame": "Frame (border)",
    "Slide": "Slide (transition)",
    "Split": "Split (clip)",
]
let videoEffectLabelKeys: [String: String] = [
    "Mix": "Mix (wet/dry)",
]
let videoEffectOptionKeys: [String: String] = [
    "Center": "Center (alignment)",
]

/// The catalog key of an effect-catalog string (sentence case) shown as `role`.
func videoEffectKey(_ title: String, _ role: VideoEffectRole) -> String {
    switch role {
    case .name: videoEffectNameKeys[title] ?? title
    case .label: videoEffectLabelKeys[title] ?? videoContextKeys[title] ?? title
    case .option: videoEffectOptionKeys[title] ?? videoContextKeys[title] ?? title
    }
}

/// An effect name, parameter label or menu option from the engine's catalog: sentence case, translated under its
/// catalog key (src/shared/videos/ui/effects.json); English for anything new. `bundle`: a test seam.
func videoEffectText(_ raw: String, _ role: VideoEffectRole, bundle: Bundle = AppBundle.current) -> String {
    let title = videoTitle(raw)
    return title.isEmpty ? title : bundle.localizedString(forKey: videoEffectKey(title, role), value: title, table: nil)
}

/// The curated table's label for `command`'s `param` (the English key when the table doesn't list it).
func videoLabel(_ command: String, _ param: String) -> LocalizedStringKey {
    VideoCommandLabels.param(command, param)?.label ?? LocalizedStringKey(param)
}

/// A command's title: the curated table's, else the engine's label in sentence case.
func videoCommandTitle(_ command: VideoCommand) -> String {
    VideoCommandLabels.table[command.id]?.titleText ?? videoTitle(command.label)
}
