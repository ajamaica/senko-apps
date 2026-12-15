import Speech
import SwiftUI

/// Editing tools' pages.
enum VideoToolsPage: Hashable {
    case scopes, keyframes, multicam, tracking, speech, allCommands
    var title: LocalizedStringKey {
        switch self {
        case .scopes: "Color scopes"
        case .keyframes: "Keyframe graph"
        case .multicam: "Multi-camera"
        case .tracking: "Mask tracking"
        case .speech: "Record and transcribe"
        case .allCommands: "All editing commands"
        }
    }
    /// Where the page keeps its unfinished choices among the tools' drafts (`VideoFormDraft` keys).
    var draftPrefix: String { "page.\(self)." }
}

struct VideoAdvancedTools: View {
    @VideoFormDismiss private var dismiss
    let model: VideosModel
    let importTimeline: () -> Void
    let relink: (Int64, Bool) -> Void
    /// Allow a different take, a draft: kept while the tools stay open, whichever host shows them.
    @VideoFormDraft("tools.forceReplacement") private var forceReplacement = false
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    /// The pages pushed, a draft: a layout change moving Editing tools between its sheet and the inspector keeps them.
    @VideoFormDraft("tools.path") private var path: [VideoToolsPage] = []
    /// Set in the wide inspector (its close): Editing tools there have no navigation stack of their own (one inside the
    /// editor's would push over the whole editor), so a page shows in place under a back bar.
    @Environment(\.videoFormClose) private var inlineClose
    private var pathBinding: Binding<[VideoToolsPage]> {
        Binding(get: { path }, set: { next in
            // Leaving All editing commands forgets the form it had pushed and that form's values.
            if !next.contains(.allCommands) {
                drafts?.remove("\(session)/tools.chosen")
                drafts?.drop(prefix: "\(session)/cmd:")
            }
            // A page left forgets its unfinished choices: opened again, it starts fresh.
            for page in path where !next.contains(page) { drafts?.drop(prefix: "\(session)/\(page.draftPrefix)") }
            path = next
        })
    }
    var body: some View {
        if inlineClose != nil {
            VStack(spacing: 0) {
                if let page = path.last {
                    VideoToolsBackBar(title: page.title) { pathBinding.wrappedValue.removeLast() }
                    destination(page).frame(maxHeight: .infinity, alignment: .top)
                } else {
                    EditorPanelHeader(symbol: "wrench.and.screwdriver", title: "Editing tools", closable: true, closeID: "videos.tools.done") { dismiss() }
                        .accessibilityElement(children: .contain).accessibilityIdentifier("videos.panel.header")
                    root
                }
            }
            .background(SenkoColor.paper)
        } else {
            NavigationStack(path: pathBinding) {
                root.navigationTitle("Editing tools")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button { dismiss() } label: { Label("Done", systemImage: "checkmark") }.accessibilityIdentifier("videos.tools.done")
                        }
                    }
                    .navigationDestination(for: VideoToolsPage.self) { destination($0) }
            }
        }
    }
    @ViewBuilder private func destination(_ page: VideoToolsPage) -> some View {
        switch page {
        case .scopes: VideoScopesPanel(model: model)
        case .keyframes: VideoKeyframePanel(model: model)
        case .multicam: VideoMulticamPanel(model: model)
        case .tracking: VideoTrackingPanel(model: model)
        case .speech: VideoSpeechPanel(model: model)
        case .allCommands: VideoTools(model: model)
        }
    }
    /// A page of Editing tools: pushed on the sheet's stack, shown in place in the inspector.
    private func pageLink(_ page: VideoToolsPage, systemImage: String) -> some View {
        Button { pathBinding.wrappedValue.append(page) } label: {
            HStack {
                Label(page.title, systemImage: systemImage).foregroundStyle(SenkoColor.ink)
                Spacer(minLength: SenkoSpace.s8)
                Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            }.contentShape(Rectangle())
        }
        .accessibilityIdentifier("videos.tools.page.\(page)")
    }
    private var root: some View {
            List {
                Section("Playback") {
                    VideoToggleRow(title: "Accelerated rendering", isOn: Binding(get: { model.useGPU }, set: { model.setGPU($0) }), id: "videos.tools.gpu").disabled(model.busy)
                    VideoToggleRow(title: "Hardware decoding", isOn: Binding(get: { model.hardwareDecoding }, set: { model.setHardwareDecoding($0) }), id: "videos.tools.hwDecoding").disabled(model.busy)
                    Text(AppLocalized("Preview playback follows the audio clock. Hardware decoding uses the device's video decoder when it is faster.")).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    #if DEBUG
                    LabeledContent(AppLocalized("Playback stats"), value: model.playback.stats).senkoType(.caption).monospacedDigit()
                    #endif
                }
                Section("Color and delivery") {
                    VideoMenuRow(title: "Working space", options: (VideoCommandLabels.param("sequence.settings", "workingSpace")?.choiceList ?? []).map { VideoMenuOption($0.value, videoKey($0.label)) },
                                 selection: Binding(get: { model.workingSpace }, set: { model.runEdit("sequence.settings", ["workingSpace": .string($0)]) }),
                                 id: "videos.form.sequence.settings.workingSpace", symbol: "paintpalette").disabled(model.busy)
                    if model.isHDR {
                        Button("Export HDR · PQ HEVC", systemImage: "square.and.arrow.up") { model.exportHDR(); dismiss() }
                    }
                    Text("HDR delivery requires a native HEVC Main 10 encoder. The monitor shows an SDR preview.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                if !model.missingMedia.isEmpty {
                    Section("Missing media") {
                        VideoToggleRow(title: "Allow a different take", isOn: $forceReplacement, id: "videos.tools.forceReplacement")
                        Text("Matching checks protect the original take. Enable replacement only when you intend to change it.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        ForEach(model.missingMedia, id: \.self) { media in
                            Button("Relink \(media["name"].text)", systemImage: "link") { relink(media["item"].int, forceReplacement); dismiss() }
                        }
                    }
                }
                Section("Inspect and edit") {
                    pageLink(.scopes, systemImage: "chart.bar.xaxis")
                    pageLink(.keyframes, systemImage: "diamond")
                    pageLink(.multicam, systemImage: "video.badge.plus")
                    pageLink(.tracking, systemImage: "scope")
                    pageLink(.speech, systemImage: "mic")
                    pageLink(.allCommands, systemImage: "list.bullet.rectangle")
                }
                Section("Timeline interchange") {
                    ForEach(Array(model.conversionNotes.enumerated()), id: \.offset) { _, note in Text(note).senkoType(.caption) }
                    Button("Import a timeline", systemImage: "square.and.arrow.down") { importTimeline(); dismiss() }
                    Menu("Export a timeline", systemImage: "square.and.arrow.up") {
                        ForEach(["edl", "xml", "fcpxml", "otio", "aaf", "omf"], id: \.self) { format in
                            Button(format.uppercased(), systemImage: "doc") { model.exportInterchange(format); dismiss() }
                        }
                    }
                    Text("Referenced source media is relinked through Files. Conversion notes appear here after import or export.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            }
            .videoSheetPage()
    }
}

/// Inline Editing tools' page bar: Back (icon only) and the page's title.
private struct VideoToolsBackBar: View {
    let title: LocalizedStringKey
    let back: () -> Void
    var body: some View {
        HStack(spacing: SenkoSpace.s0) {
            SenkoIconButton("chevron.backward", label: "Back", tone: .ember, action: back)
                .help("Back").accessibilityIdentifier("videos.tools.back")
            Text(title).senkoType(.headline).foregroundStyle(SenkoColor.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SenkoSpace.s4).frame(minHeight: SenkoControl.hitArea)
        .background(SenkoColor.paper)
    }
}

struct VideoSpeechPanel: View {
    let model: VideosModel
    // Drafts, not view state: a layout change or another inspector tab shows the page in a new host (Greptile on #702).
    @VideoFormDraft("page.speech.language") private var language = Locale.current.identifier
    @VideoFormDraft("page.speech.captions") private var captions = true
    /// The languages on-device speech recognition offers, by name; the current choice stays listed.
    private var languages: [VideoMenuOption] {
        var identifiers = Set(SFSpeechRecognizer.supportedLocales().map(\.identifier)); identifiers.insert(language)
        return identifiers.map { ($0, Locale.current.localizedString(forIdentifier: $0) ?? $0) }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
            .map { VideoMenuOption($0.0, verbatim: $0.1) }
    }
    var body: some View {
        Form {
            Section("Voice-over") {
                if let began = model.recordingSince {
                    TimelineView(.periodic(from: began, by: 1)) { context in Text("Recording \(Int(context.date.timeIntervalSince(began))) seconds") }
                    Button("Stop and place voice-over", systemImage: "stop.circle") { model.stopRecording() }
                    Button("Discard recording", systemImage: "trash", role: .destructive) { model.discardRecording() }.foregroundStyle(SenkoColor.error)
                } else {
                    Text("The recording starts at playhead frame \(model.frame).")
                    Button("Record voice-over", systemImage: "mic") { model.startRecording() }.disabled(model.busy)
                }
            }
            Section("Transcription") {
                VideoMenuRow(title: "Language", options: languages, selection: $language, id: "videos.tools.speech.language", symbol: "globe")
                VideoToggleRow(title: "Create timeline captions", isOn: $captions, id: "videos.tools.speech.captions")
                Button("Transcribe selected source on device", systemImage: "captions.bubble") { model.transcribeSelected(language: language, captions: captions) }
                    .disabled(model.selectedClip == .null || model.busy || model.recordingSince != nil)
                Text("Audio stays on this device. Speech support for the chosen language must be installed. Source audio is processed in 30-second sections.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                ForEach(model.transcript["words"].array, id: \.self) { word in Text(word["text"].text) }
            }
        }.navigationTitle("Record and transcribe").navigationBarTitleDisplayMode(.inline).videoSheetPage()
    }
}

struct VideoScopesPanel: View {
    let model: VideosModel
    @VideoFormDraft("page.scopes.kind") private var kind = "histogram"
    private static let kinds: [VideoMenuOption] = [
        VideoMenuOption("histogram", "Histogram"), VideoMenuOption("waveform", "Waveform"), VideoMenuOption("parade", "RGB parade"),
        VideoMenuOption("vectorscopeYuv", "Vectorscope (YUV)"), VideoMenuOption("vectorscopeHls", "Vectorscope (HLS)"),
    ]
    var body: some View {
        Form {
            VideoMenuRow(title: "Scope", options: Self.kinds, selection: $kind, id: "videos.tools.scopes.kind", symbol: "chart.bar.xaxis")
            if model.scopes == .null { Text("Reading the current frame…") }
            else {
                VideoScopePlot(value: model.scopes[kind], kind: kind).frame(height: 220)
                    .accessibilityLabel("\(Self.kinds.first { $0.value == kind }?.text ?? Text(verbatim: kind)), frame \(model.scopes["frame"].int)")
                LabeledContent("Frame (video)", value: "\(model.scopes["frame"].int)")
                LabeledContent("Color space", value: model.scopes["colorSpace"].text)
                ForEach(["r", "g", "b", "y"], id: \.self) { channel in
                    let stats = model.scopes["stats"][channel]
                    LabeledContent(channel.uppercased(), value: String(format: "%.1f…%.1f%%", stats["min"].double, stats["max"].double)) // l10n-ok: a number range
                }
            }
            Button("Read current frame", systemImage: "arrow.clockwise") { model.readScopes() }.disabled(model.busy)
        }.navigationTitle("Color scopes").navigationBarTitleDisplayMode(.inline).videoSheetPage().task { model.readScopes() }
    }
}
private struct VideoScopePlot: View {
    let value: VideoJSON
    let kind: String
    var body: some View {
        Canvas { context, size in
            // Data colors: the channels themselves.
            let colors: [Color] = [.red, .green, .blue]
            if kind.hasPrefix("vectorscope") {
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2
                context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)), with: .color(SenkoColor.secondary), lineWidth: SenkoBorder.regular)
                for peak in value["peaks"].array {
                    let point = CGPoint(x: center.x + peak["cb"].double / 60 * radius, y: center.y - peak["cr"].double / 60 * radius)
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)), with: .color(SenkoColor.ember))
                }
            } else {
                let keys = kind == "histogram" ? ["r", "g", "b"] : value["traces"].object.keys.sorted { channelRank($0) < channelRank($1) }
                for (channel, key) in keys.enumerated() {
                    let values = kind == "histogram" ? value[key].array.map(\.double) : value["traces"][key].array.map { $0["mean"].double }
                    let maxValue = kind == "histogram" ? max(1, ["r", "g", "b"].flatMap { value[$0].array.map(\.double) }.max() ?? 1) : 100
                    var path = Path()
                    for (index, point) in values.enumerated() {
                        let x = Double(index) / Double(max(1, values.count - 1)) * size.width
                        let y = size.height * (1 - min(1, max(0, point / maxValue)))
                        if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    context.stroke(path, with: .color(colors[channel % colors.count]), lineWidth: SenkoBorder.strong)
                }
            }
        }.background(SenkoColor.paper)
    }
}

struct VideoKeyframePanel: View {
    let model: VideosModel
    // The choices and the keyframe being edited are drafts, not view state: a layout change or another inspector tab shows
    // the page in a new host, and an unapplied value goes with it (Greptile on #702). The curve is read again.
    @VideoFormDraft("page.keyframes.effect") private var effectIndex = 0
    @VideoFormDraft("page.keyframes.parameter") private var parameter = ""
    @VideoFormDraft("page.keyframes.selectedTime") private var selectedTime: Int64? = nil
    @VideoFormDraft("page.keyframes.frame") private var frame: Int64 = 0
    @VideoFormDraft("page.keyframes.interpolation") private var interpolation = "linear"
    @VideoFormDraft("page.keyframes.value") private var value = VideoJSON.number(0)
    @State private var curve = VideoJSON.null
    @VideoFormDraft("page.keyframes.component") private var component = 0
    private var effects: [VideoJSON] { model.selectedClip["effects"].array }
    private var effect: VideoJSON { effects.indices.contains(effectIndex) ? effects[effectIndex] : .null }
    private var parameters: [String] { effect["params"].object.keys.sorted() }
    private var points: [VideoJSON] { effect["params"][parameter]["points"].array }
    private var base: [String: VideoJSON] { ["clip": model.selectedClip["clip"], "effect": .integer(Int64(effectIndex)), "param": .string(parameter)] }
    /// The parameter's engine description (type, range, unit), so its value is edited with the effect form's control.
    private var info: VideoJSON {
        model.effectDefinition(effect["effect"].text)["paramInfo"].array.first { $0["id"].text == parameter }
            ?? .object(["id": .string(parameter), "label": .string(videoTitle(parameter.replacingOccurrences(of: "_", with: " "))), "type": .string(value.array.count == 2 ? "point" : "float")])
    }
    private static let interpolations = ["linear", "bezier", "autoBezier", "continuousBezier", "hold", "easeIn", "easeOut"]
    /// A parameter's name: the engine's label (translated), else its id in sentence case.
    private func parameterName(_ id: String) -> String {
        let label = model.effectDefinition(effect["effect"].text)["paramInfo"].array.first { $0["id"].text == id }?["label"].text ?? ""
        return label.isEmpty ? videoTitle(id.replacingOccurrences(of: "_", with: " ")) : videoEffectText(label, .label)
    }
    private func effectName(_ id: String) -> String {
        let name = model.effectDefinition(id)["name"].text
        return videoEffectText(name.isEmpty ? id.replacingOccurrences(of: "_", with: " ") : name, .name)
    }
    var body: some View {
        Form {
            if model.selectedClip == .null { SenkoSectionEmpty("No clip selected", systemImage: "rectangle.dashed", message: "Select a clip on the timeline to see its keyframes.").listRowBackground(Color.clear) }
            else {
                VideoMenuRow(title: "Effect", options: effects.indices.map { VideoMenuOption(String($0), verbatim: effectName(effects[$0]["effect"].text)) },
                             selection: Binding(get: { String(effectIndex) }, set: { effectIndex = Int($0) ?? 0 }), id: "videos.tools.keyframes.effect", symbol: "camera.filters")
                VideoMenuRow(title: "Parameter", options: parameters.map { VideoMenuOption($0, verbatim: parameterName($0)) }, selection: $parameter,
                             id: "videos.tools.keyframes.parameter", symbol: "slider.horizontal.3")
                if curve["labels"].array.count > 1 {
                    VideoMenuRow(title: "Component", options: curve["labels"].array.indices.map { VideoMenuOption(String($0), verbatim: curve["labels"].array[$0].text) },
                                 selection: Binding(get: { String(component) }, set: { component = Int($0) ?? 0 }), id: "videos.tools.keyframes.component", symbol: "square.split.2x2")
                }
                Canvas { context, size in
                    let series = curve["series"].array
                    let numbers = series.indices.contains(component) ? series[component].array.map(\.double) : []
                    let low = numbers.min() ?? 0, high = max(low + 1, numbers.max() ?? 1)
                    var path = Path()
                    for (index, number) in numbers.enumerated() {
                        let point = CGPoint(x: Double(index) / Double(max(1, numbers.count - 1)) * size.width, y: size.height * (1 - (number - low) / (high - low)))
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    context.stroke(path, with: .color(SenkoColor.ember), lineWidth: SenkoBorder.strong)
                }.frame(height: 160)
                    .overlay { if points.isEmpty { Text("No keyframes yet. Add one at the playhead.").senkoType(.body).foregroundStyle(SenkoColor.secondary).multilineTextAlignment(.center) } }.accessibilityLabel("Parameter keyframe graph, \(AppLocalized("\(points.count) keyframes"))")
                Text("Curves use the engine's saved interpolation. Positions use source frame time.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                ForEach(points, id: \.self) { key in
                    Button("Source frame \(key["time"].int / model.ticksPerFrame)", systemImage: "diamond.fill") {
                        selectedTime = key["time"].int; frame = key["time"].int / model.ticksPerFrame; value = key["value"]; interpolation = key["interpolation"].text
                    }
                    .accessibilityIdentifier("videos.tools.keyframes.key.\(key["time"].int / model.ticksPerFrame)")
                }
                if let selectedTime {
                    VideoTimecodeField(title: "Source frame", frames: $frame, range: 0...Int64.max / max(1, model.ticksPerFrame), fps: model.nominalFPS,
                                       id: "videos.tools.keyframes.frame")
                    VideoEffectParamRow(info: info, value: $value, frame: model.frameSize, source: model.sourceSize, model: model, id: "videos.tools.keyframes.value",
                                        effect: effects.indices.contains(effectIndex) ? effects[effectIndex]["effect"].text : "")
                    VideoMenuRow(title: "Interpolation", options: Self.interpolations.map { VideoMenuOption($0, videoControlLabel($0)) },
                                 selection: $interpolation, id: "videos.tools.keyframes.interpolation", symbol: "point.topleft.down.curvedto.point.bottomright.up")
                    Button("Apply value and interpolation", systemImage: "checkmark") {
                        var next = value
                        if info["type"].text == "color" { next = .string(VideoColor.hex(VideoColor.color(rgba: value.array))) }
                        model.editKeyframe(base: base, time: selectedTime, frame: frame, value: next, interpolation: interpolation); self.selectedTime = nil
                    }.disabled(model.busy)
                    Button("Delete keyframe", systemImage: "trash", role: .destructive) { var params = base; params["mediaTime"] = .integer(selectedTime); model.runEdit("effects.deleteKeyframe", params); self.selectedTime = nil }.disabled(model.busy).foregroundStyle(SenkoColor.error)
                }
                Button("Add or remove at playhead", systemImage: "diamond") { model.runEdit("effects.addKeyframe", base) }.disabled(model.busy || parameter.isEmpty)
                    .accessibilityIdentifier("videos.tools.keyframes.add")
            }
        }.navigationTitle("Keyframes").navigationBarTitleDisplayMode(.inline).videoSheetPage().onAppear { if !parameters.contains(parameter) { parameter = parameters.first ?? "" } }.onChange(of: effectIndex) { _, _ in parameter = parameters.first ?? ""; selectedTime = nil }.onChange(of: parameter) { _, _ in selectedTime = nil; component = 0 }
            .task(id: "\(model.selectedClip["clip"].int):\(effectIndex):\(parameter):\(model.snapshot["revision"].int)") { curve = (try? await model.keyframeCurve(base)) ?? .null }
    }
}

struct VideoMulticamPanel: View {
    let model: VideosModel
    // Drafts, not view state: a layout change or another inspector tab shows the page in a new host (Greptile on #702).
    @VideoFormDraft("page.multicam.selected") private var selected = Set<Int64>()
    @VideoFormDraft("page.multicam.method") private var method = "in"
    @VideoFormDraft("page.multicam.audio") private var audio = "camera1"
    var body: some View {
        Form {
            Section("Create a camera source") {
                ForEach(model.media, id: \.self) { media in
                    Toggle(media.mediaName, isOn: Binding(get: { selected.contains(media["item"].int) }, set: { if $0 { selected.insert(media["item"].int) } else { selected.remove(media["item"].int) } }))
                        .tint(SenkoColor.ember)
                }
                VideoMenuRow(title: "Synchronize by", options: [VideoMenuOption("in", "In point"), VideoMenuOption("out", "Out point"), VideoMenuOption("timecode", "Timecode"), VideoMenuOption("audio", "Audio")],
                             selection: $method, id: "videos.tools.multicam.method", symbol: "arrow.triangle.2.circlepath")
                VideoMenuRow(title: "Audio", options: [VideoMenuOption("camera1", "Camera 1"), VideoMenuOption("all", "All cameras"), VideoMenuOption("switch", "Follow camera")],
                             selection: $audio, id: "videos.tools.multicam.audio", symbol: "speaker.wave.2")
                Button("Create and place camera source", systemImage: "plus.rectangle.on.rectangle") { model.createMulticam(items: selected.sorted().map(VideoJSON.integer), method: method, audio: audio) }.disabled(selected.count < 2 || model.busy)
            }
            Section("Camera at playhead") {
                if model.multicam["cameras"].array.isEmpty { Text("Create a camera source to switch angles here.").foregroundStyle(SenkoColor.secondary) }
                else { LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                    ForEach(model.multicam["cameras"].array.filter { $0["video"].flag && $0["enabled"].flag }, id: \.self) { camera in
                        Button { model.runEdit("multicam.switchAngle", ["angle": camera["angle"]]) } label: {
                            VStack { VideoCameraPreview(model: model, angle: camera["angle"].int); Text(camera["name"].text).senkoType(.caption) }
                        }.disabled(model.busy)
                    }
                } }
                ForEach(model.multicam["cameras"].array, id: \.self) { camera in
                    Button(camera["name"].text, systemImage: "video") { model.runEdit("multicam.switchAngle", ["angle": camera["angle"]]) }.disabled(model.busy || !camera["enabled"].flag)
                    Button("Cut to \(camera["name"].text)", systemImage: "scissors") { model.runEdit("multicam.cutToCamera", ["angle": camera["angle"]]) }.disabled(model.busy || !camera["enabled"].flag)
                }
                Button("Refresh cameras", systemImage: "arrow.clockwise") { model.readMulticam() }.disabled(model.busy)
            }
        }.navigationTitle("Multi-camera").navigationBarTitleDisplayMode(.inline).videoSheetPage().task { model.readMulticam() }.onChange(of: model.snapshot["revision"]) { _, _ in if !model.busy { model.readMulticam() } }
    }
}

private struct VideoCameraPreview: View {
    let model: VideosModel
    let angle: Int64
    @State private var bytes = Data()
    var body: some View {
        Group { if let image = UIImage(data: bytes) { Image(uiImage: image).resizable().scaledToFit() } else { Image(systemName: "video").frame(maxWidth: .infinity) } }.frame(height: 90)
            .task(id: "\(angle):\(model.frame / 12):\(model.snapshot["version"].text)") { bytes = (try? await model.cameraPreview(angle: angle, frame: model.frame)) ?? Data() }
    }
}

struct VideoTrackingPanel: View {
    let model: VideosModel
    // Drafts, not view state: a layout change or another inspector tab shows the page in a new host (Greptile on #702).
    @VideoFormDraft("page.tracking.direction") private var direction = "forward"
    @VideoFormDraft("page.tracking.frames") private var frames = 24.0
    @VideoFormDraft("page.tracking.method") private var method = "position"
    var body: some View {
        Form {
            VideoMenuRow(title: "Direction", options: [VideoMenuOption("forward", "Forward (direction)"), VideoMenuOption("backward", "Backward")], selection: $direction,
                         id: "videos.tools.tracking.direction", symbol: "arrow.left.arrow.right")
            VideoMenuRow(title: "Follow", options: (VideoCommandLabels.param("masks.set", "trackMethod")?.choiceList ?? []).map { VideoMenuOption($0.value, videoKey($0.label)) },
                         selection: $method, id: "videos.tools.tracking.method", symbol: "scope")
            VideoSliderControl(title: "Frames to track", value: $frames, range: 1...600, step: 1, id: "videos.tools.tracking.frames")
            ForEach(model.snapshot["masks"]["masks"].array, id: \.self) { mask in
                Button("Track \(mask["name"].text)", systemImage: "scope") { model.trackMask(["clip": mask["clip"], "effect": mask["effect"], "mask": mask["mask"], "direction": .string(direction), "method": .string(method), "frames": .integer(Int64(frames))]) }.disabled(model.busy || frames < 1)
            }
            if model.snapshot["masks"]["masks"].array.isEmpty { Text("Create a mask from Clip › Masks first.").foregroundStyle(SenkoColor.secondary) }
            Text("Stopping retains completed tracking. Undo removes the tracking pass.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
        }.navigationTitle("Mask tracking").navigationBarTitleDisplayMode(.inline).videoSheetPage()
    }
}

private func channelRank(_ name: String) -> Int {
    switch name.lowercased().first { case "r": 0; case "g": 1; case "b": 2; default: 3 }
}

/// The keyframe interpolations' labels (Android's videoChoiceLabel).
private func videoControlLabel(_ value: String) -> LocalizedStringKey {
    switch value {
    case "linear": "Linear (interpolation)"
    case "bezier": "Bézier"
    case "autoBezier": "Auto Bézier"
    case "continuousBezier": "Continuous Bézier"
    case "hold": "Hold"
    case "easeIn": "Ease in"
    case "easeOut": "Ease out"
    default: LocalizedStringKey(videoTitle(value.replacingOccurrences(of: "_", with: " ")))
    }
}

extension VideosModel {
    /// The working space `sequence.settings` sets: Rec. 709, or Rec. 2100 PQ / HLG.
    var workingSpace: String {
        guard isHDR else { return "rec709" }
        return snapshot["sequence"]["settings"]["color"]["working"].text.lowercased().contains("hlg") ? "rec2100-hlg" : "rec2100-pq"
    }
}
