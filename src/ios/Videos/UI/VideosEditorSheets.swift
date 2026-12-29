import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// The editor's sheets and pickers, and the Media and Clip lists they and the inspector show.
extension VideosEditor {
    /// The sheets, the pickers and what opening one changes, around the editor.
    func presentations(_ content: some View) -> some View {
        content
        .sheet(item: presentedSheet, onDismiss: presentPendingImport) { sheet in
            sheetContent(sheet).onChange(of: sheet.id, initial: true) { sheetUp = sheet }
        }
        .onChange(of: model.sharing) { if case .share = sheetUp { sheetUp = nil } }
        .background {
            Color.clear.fileImporter(isPresented: $importing, allowedContentTypes: importingTimeline ? [.data] : importingAudio ? [.audio] : [.movie, .audio, .image]) { result in
                switch result { case .success(let url): model.importMedia(url, relink: relinkItem, force: forceReplacement, interchange: importingTimeline); case .failure(let error): model.error = error.localizedDescription }
                relinkItem = nil; importingTimeline = false; importingAudio = false
            }
            Color.clear.photosPicker(isPresented: $photos, selection: $photo, matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
        }
        .onChange(of: photo) { _, item in if let item { photo = nil; model.importPhoto(item) } }
        // Entering wide moves what is up into the inspector: History becomes its tab, a form or the tools Properties, a
        // panel its tab (the History sheet and the panel close: leaving wide later never brings back a stale one).
        // Leaving wide keeps the tab; a form and the tools go back to their sheet with their values.
        .onChange(of: model.layoutMode) { old, new in
            guard new == .wide, old != .wide else { return }
            model.inspectorTab = VideoInspectorRules.tabEnteringWide(current: model.inspectorTab, history: history,
                                                                      form: model.selectedCommand != nil || tools, panel: panel)
            history = false; panel = nil
        }
        // A new form starts with fresh drafts; in wide, opening a form or the tools shows Properties.
        .onChange(of: openForm) { _, form in
            drafts.open(form)
            if form != nil, model.layoutMode == .wide { model.inspectorTab = .properties }
        }
        #if DEBUG
        // `-videosUITestOpen media|clip|history|ask`: that panel, History or Ask Senko's panel (screenshots; tabletop on the Duo's outer display
        // folds ⋯ into the system column).
        .task {
            guard let form = UserDefaults.standard.string(forKey: "videosUITestOpen") else { return }
            try? await Task.sleep(for: .seconds(1))
            guard model.open else { return }
            switch form {
            case "media": show(.media)
            case "clip": show(.clip)
            case "history": history = true
            case "ask":
                // The panel opens once the project's id is known (the open's update reads it).
                for _ in 0..<100 where model.projectID == nil { try? await Task.sleep(for: .milliseconds(100)) }
                model.openAsk()
            default: break
            }
        }
        #endif
    }
    @ViewBuilder private func sheetContent(_ sheet: VideoSheet) -> some View {
        switch sheet {
        case .tools: editingTools.modifier(VideoFormSheet(model: model, detent: $formDetent, cap: tabletopSheetHeight)).modifier(formDrafts)
        case .command(let command): VideoCommandForm(command: command, model: model)
            .modifier(VideoFormSheet(model: model, detent: $formDetent, cap: tabletopSheetHeight)).modifier(formDrafts)
        case .history: VideoHistorySheet(model: model, cap: tabletopSheetHeight)
        case .share(let url): EditorActivityView(url: url) { sheetGone(sheet) }
            .presentationDetents([.medium, .large]).ignoresSafeArea()
        case .panel(let panel):
            VStack(spacing: 0) {
                EditorPanelHeader(symbol: panel == .media ? "photo.on.rectangle" : "slider.horizontal.3", title: panel == .media ? "Media" : "Clip",
                                  closable: true, closeID: "videos.panel.close") { self.panel = nil }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("videos.panel.header")
                if panel == .media { media(column: false) } else { inspector }
            }
            .background(SenkoColor.paper)
            .presentationDetents(tabletopSheetHeight.map { [.height($0)] } ?? (dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large]))
            .presentationDragIndicator(.visible)
        }
    }
    enum VideoImport { case photos, files, audio }
    private func requestImport(_ source: VideoImport) {
        pendingImport = source
        // A sheet up: the picker waits for it to go (presentPendingImport on dismiss). Wide shows them inline: at once.
        let sheet = model.layoutMode != .wide && (panel != nil || tools || model.selectedCommand != nil)
        panel = nil; tools = false; model.selectedCommand = nil
        if !sheet { presentPendingImport() }
    }
    func presentPendingImport() {
        guard let source = pendingImport else { return }
        pendingImport = nil
        switch source { case .photos: photos = true; case .files: importingAudio = false; importing = true; case .audio: importingAudio = true; importing = true }
    }
    enum VideoSheet: Identifiable {
        case tools, history, command(VideoCommand), share(URL), panel(VideoPanel)
        var id: String {
            switch self {
            case .panel(let panel): "panel:\(panel.rawValue)"
            case .tools: "tools"
            case .history: "history"
            case .command(let command): "command:\(command.id)"
            case .share(let url): "share:\(url.absoluteString)"
            }
        }
    }
    /// The sheet that is open, or waits for the shell's menu to go. A finished file's Share waits for whatever else is over
    /// the editor, and stays once it is up.
    var wantedSheet: VideoSheet? {
        if let url = model.sharing, shareUp { return .share(url) }
        let mode = model.layoutMode
        func sheet(_ host: VideoInspectorRules.Host) -> Bool { VideoInspectorRules.isSheet(host, mode: mode) }
        if tools, sheet(.tools) { return .tools }
        if history, sheet(.history) { return .history }
        if let command = model.selectedCommand, sheet(.command) { return .command(command) }
        if let url = model.sharing, !pickerOrAlert { return .share(url) }
        if let panel, sheet(.panel) { return .panel(panel) }
        return nil
    }
    var shareUp: Bool { if case .share = sheetUp { true } else { false } }
    private var pickerOrAlert: Bool { pendingImport != nil || importing || photos || deletingOpen || model.error != nil }
    private var presentedSheet: Binding<VideoSheet?> {
        Binding(get: { menuGone ? wantedSheet : nil }, set: { if $0 == nil, let sheetUp { sheetGone(sheetUp) } })
    }
    /// `sheet` was closed: it alone, so a file waiting behind it is offered next.
    private func sheetGone(_ sheet: VideoSheet) {
        // Wide shows only Share as a sheet: an inline form and the tools stay as they are. The mode is read now: the sheet
        // a change into wide takes down comes here too.
        let inline = model.layoutMode == .wide
        switch sheet {
        case .share(let url): if model.sharing == url { model.sharing = nil }
        case .command(let command): if !inline, model.selectedCommand?.id == command.id { model.selectedCommand = nil }
        case .tools: if !inline { tools = false }
        case .history: history = false
        case .panel: panel = nil
        }
    }
    /// The open form's id (Editing tools: "tools"): drafts and the inspector follow it.
    var openForm: String? { model.selectedCommand?.id ?? (tools ? "tools" : nil) }
    /// Every form's host (sheet or inspector) gives it the drafts under the open form's id.
    var formDrafts: VideoFormDraftScope { VideoFormDraftScope(drafts: drafts, session: openForm ?? "") }
    /// The Media or Clip panel: a sheet, or in wide its inspector tab.
    func show(_ target: VideoPanel) {
        if model.layoutMode == .wide { model.inspectorTab = VideoInspectorRules.tab(for: target) } else { panel = target }
    }
    private var editingTools: some View {
        VideoAdvancedTools(model: model, importTimeline: { importingTimeline = true; relinkItem = nil; requestImport(.files) },
                           relink: { item, force in relinkItem = item; forceReplacement = force; importingTimeline = false; requestImport(.files) })
    }
    /// Media and Clip sheets use the same grouped list as Editing tools and the
    /// command forms, so every editor sheet reads as one family.
    /// `column`: the wide layout's media column, whose buttons are `videos.mediaColumn.*` (the Media sheet's stay
    /// `videos.media.*`), so each control has one id even while the sheet is open over the column.
    /// Import from (Photos, Files, Record tiles), then the project's media (a dashed box while empty), then Create and
    /// Relink (VideoProjectSummary.swift holds the tiles and the box).
    func media(column: Bool) -> some View {
        let prefix = column ? "videos.mediaColumn" : "videos.media"
        return List {
            Section {
                VideoMenuRow(title: "Track", options: [VideoMenuOption("", "Automatic")] + model.tracks.filter { !$0["locked"].flag }.map { VideoMenuOption(String($0["id"].int), verbatim: $0["name"].text) },
                             selection: Binding(get: { model.mediaTrackID.map(String.init) ?? "" }, set: { model.mediaTrackID = Int64($0) }), id: "\(prefix).track", symbol: "line.3.horizontal")
                VideoMediaImportRow(prefix: prefix, photos: { requestImport(.photos) },
                                    files: { relinkItem = nil; importingTimeline = false; requestImport(.files) },
                                    audio: { relinkItem = nil; importingTimeline = false; requestImport(.audio) },
                                    record: {
                                        // The phone's sheet goes, so the recording banner's Stop is in reach.
                                        if !column { panel = nil }
                                        model.startRecording()
                                    })
                    .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                    .listRowBackground(Color.clear)
            } header: { Text("Import from") }
            Section {
                if model.media.isEmpty {
                    VideoMediaEmptyBox(prefix: prefix)
                        .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                        .listRowBackground(Color.clear)
                }
                ForEach(Array(model.media.enumerated()), id: \.offset) { _, item in
                    Button { model.placeMedia(item["item"]) } label: {
                        HStack {
                            Text(item.mediaName).foregroundStyle(SenkoColor.ink).lineLimit(2)
                            Spacer()
                            Image(systemName: "plus.circle").foregroundStyle(SenkoColor.ember)
                        }
                    }.accessibilityLabel("Add \(item.mediaName) to timeline")
                    .listRowBackground(SenkoColor.surface)
                }
            } header: { Text("Project media") } footer: {
                if !model.media.isEmpty { Text("Tap an item to place it at the playhead.") }
            }
            Group {
                Section {
                    Button("Color clip", systemImage: "paintpalette") { choose("file.newColorMatte") }
                        .accessibilityIdentifier("\(prefix).colorClip") // l10n-ok: a test id
                    // A title goes straight onto the timeline at the playhead, typed on the preview with the Title panel open.
                    Button("Title (text clip)", systemImage: "textformat") { panel = nil; model.addTitle() }
                        .accessibilityIdentifier("\(prefix).title")
                } header: { Text("Create") } footer: { Text("Color clips are added to this project's media. Titles go straight onto the timeline.") }
                if !model.missingMedia.isEmpty {
                    Section {
                        Button("Relink missing media (\(model.missingMedia.count))", systemImage: "exclamationmark.triangle") { panel = nil; tools = true }
                    }
                }
            }.listRowBackground(SenkoColor.surface)
        }.senkoSettingsPage().disabled(locked)
    }
    /// The inspector's Properties (wide): the open form, then Editing tools, then the selected clip, else the project.
    /// Closing a form there closes it in place (`videoFormClose`); the tab stays on Properties.
    var inspectorProperties: some View {
        let content = VideoInspectorRules.properties(command: model.selectedCommand != nil, tools: tools, clip: model.selectedClip != .null)
        // One identity per kind: switching between the form, the tools, the clip and the project starts that list fresh.
        return inspectorContent(content).id(content)
    }
    @ViewBuilder private func inspectorContent(_ content: VideoInspectorRules.Properties) -> some View {
        switch content {
        case .command:
            if let command = model.selectedCommand {
                VideoCommandForm(command: command, model: model).id(command.id)
                    .environment(\.videoFormClose) { model.selectedCommand = nil }
                    .modifier(formDrafts)
            }
        case .tools:
            editingTools.environment(\.videoFormClose) { tools = false }.modifier(formDrafts)
        case .clip:
            inspector.accessibilityIdentifier("videos.inspector.clip")
        case .project:
            VideoProjectSummary(model: model) { choose("sequence.settings") }
        }
    }
    /// The Clip list (the Clip sheet, and wide's Properties with a clip selected): the clip's header, its Sound, Timing
    /// and Effects (VideoClipHeader.swift), then Ask Senko, Move, Split and Fit to frame, its title, the nudges, masks
    /// and Delete.
    private var inspector: some View {
        List {
            if model.selectedClip == .null {
                SenkoSectionEmpty("No clip selected", systemImage: "rectangle.dashed", message: "Tap a clip on the timeline to trim it, add effects or adjust its sound.")
                    .listRowBackground(Color.clear)
            } else {
                Section { VideoClipHeader(model: model, clip: model.selectedClip) }.listRowBackground(SenkoColor.surface)
                VideoClipQuickSections(model: model, choose: choose)
                Group {
                Section {
                    // Ask Senko about this clip (its chip names it), as the phone context bar's chip.
                    Button {
                        if let ref = model.selectedClipRef { model.performContextAction(.askSenko, ref, open: choose) }
                    } label: {
                        Label { Text("Ask Senko") } icon: { SenkoMark.image(size: .control).accessibilityHidden(true) }
                    }
                    .foregroundStyle(SenkoColor.ember)
                    .disabled(!model.askEntryEnabled)
                    .accessibilityIdentifier("videos.clip.askSenko")
                    Button("Move", systemImage: "arrow.left.and.right") { choose("timeline.move") }
                    Button("Split at playhead", systemImage: "scissors") { model.runEdit("sequence.addEdit") }
                    if model.snapshot["sequence"]["video"].array.contains(where: { $0["items"].array.contains(where: { $0["clip"] == model.selectedClip["clip"] }) }) {
                        Toggle(isOn: Binding(get: { model.selectedClip["scaleToFrame"].flag }, set: { _ in model.runEdit("clip.scaleToFrameSize") })) {
                            Label("Fit to frame", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                    }
                }
                if let title = model.firstTitle(in: model.selectedClip) {
                    Section {
                        Button("Title (text clip)", systemImage: "textformat") { panel = nil; model.openTitlePanel(title) }
                            .accessibilityIdentifier("videos.clip.title")
                    }
                }
                Section("Nudge one frame") {
                    Button("Trim start later", systemImage: "arrow.right.to.line") { trim("in", 1) } // direction: absolute (timeline)
                    Button("Trim end earlier", systemImage: "arrow.left.to.line") { trim("out", -1) } // direction: absolute (timeline)
                }
                Section("Masks") {
                    Button("Create mask", systemImage: "circle.dashed") { choose("masks.add") }
                    Button("Mask controls", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { choose("masks.set") }
                }
                Section { Button("Delete clip", systemImage: "trash", role: .destructive) { model.runEdit("edit.clear") }.foregroundStyle(SenkoColor.error) }
                }.listRowBackground(SenkoColor.surface)
            }
        }.senkoSettingsPage().disabled(locked)
    }
    /// Opens a command's form in place of any panel or Editing tools: one form at a time, never one stacked over the tools.
    func choose(_ id: String) { panel = nil; tools = false; model.selectedCommand = model.commands.first { $0.id == id } }
    private func trim(_ edge: String, _ delta: Int64) { model.runEdit("timeline.trim", ["clip": model.selectedClip["clip"], "edge": .string(edge), "deltaFrames": .integer(delta)]) }
}

/// The command and tools sheets: medium and large, large only at accessibility sizes; while the eyedropper is armed they
/// drop to medium and let taps reach the monitor above. While a mask or an effect's points show on the preview, the
/// monitor (and the editor's Undo) above a medium sheet take touches too; so does the Title panel's (the title is typed
/// and chosen on the preview).
private struct VideoFormSheet: ViewModifier {
    let model: VideosModel
    @Binding var detent: PresentationDetent
    /// Tabletop: the sheet's one height, the flat half's (`VideosLayout.tabletopSheetHeight`), so it never covers the
    /// preview on the upright half (the eyedropper has no need to lower it).
    var cap: CGFloat?
    /// The on-screen keyboard's height while one is up (0 when none), taken as it rises: a sheet rides up over a keyboard
    /// at its detent height, so tabletop's detent gives that height back (`typingCap`). Held until it hides, so a keyboard
    /// that changes its frame (the suggestion bar) never resizes the sheet.
    @State private var keyboard: CGFloat = 0
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    /// The keyboard counted: the real one, else (DEBUG) the `-videosDebugKeyboardHeight` seam.
    private var keyboardHeight: CGFloat {
        #if DEBUG
        keyboard > 0 ? keyboard : VideosChrome.debugKeyboardHeight ?? 0
        #else
        keyboard
        #endif
    }
    /// Tabletop with a keyboard up: the flat half's height less the keyboard's (at least 120, the content scrolling), so the
    /// lifted sheet's top stays on the flat half (Android's `tabletopTypingPanelMax`). Nil at rest: the cap holds.
    private var typingCap: CGFloat? {
        guard let cap, keyboardHeight > 0 else { return nil }
        return VideosLayout.tabletopTypingSheetHeight(cap: cap, keyboard: keyboardHeight)
    }
    private var opening: PresentationDetent {
        (typingCap ?? cap).map { .height($0) } ?? (dynamicTypeSize.isAccessibilitySize ? .large : .medium)
    }
    func body(content: Content) -> some View {
        let sampling = model.samplingID != nil
        // A mask or points on the preview: the monitor must be reachable, at accessibility sizes too (the sheet still opens
        // large there; it can be lowered to medium).
        let preview = sampling || model.previewTarget?.isShape == true || model.titlePanelOpen || model.transitionPanelOpen
        // Tabletop: the cap, and the typing height while a keyboard is up (both in the set, so the change is a detent move).
        let detents: Set<PresentationDetent> = cap.map { cap in Set([cap, typingCap].compactMap { $0 }.map { .height($0) }) }
            ?? (dynamicTypeSize.isAccessibilitySize && !preview ? [.large] : [.medium, .large])
        content
            .presentationDetents(detents, selection: $detent)
            .presentationBackgroundInteraction(preview ? .enabled(upThrough: cap.map { .height($0) } ?? .medium) : .disabled)
            .presentationDragIndicator(.visible)
            .onAppear { detent = opening }
            // Into or out of tabletop (or the flat half resizing): the sheet takes that mode's height.
            .onChange(of: cap) { detent = opening }
            .onChange(of: typingCap) { detent = opening }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
                guard keyboard == 0, let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                keyboard = frame.height
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = 0 }
            .onChange(of: model.samplingID) { _, armed in if armed != nil { detent = (typingCap ?? cap).map { .height($0) } ?? .medium } }
            // A form that closes stops the eyedropper (VideosModel.formChanged); one moving to the inspector keeps it.
            #if DEBUG
            // `-videosUITestTimelineProbe YES`: the sheet's frame, for the tabletop test (its top against the crease).
            .background {
                if VideoTimelineStateProbe.enabled {
                    SenkoColor.ink.opacity(0.01).ignoresSafeArea().accessibilityElement()
                        .accessibilityLabel(Text(verbatim: "Form sheet")).accessibilityValue(Text(verbatim: cap.map { ["cap=\(Int($0))", "detent=\(Int(typingCap ?? $0))"].joined(separator: " ") } ?? "cap=none"))
                        .accessibilityIdentifier("videos.debug.formSheet")
                }
            }
            // The editor's own toggle sits under a raised sheet (typing): the sheet carries one too.
            .overlay(alignment: .topTrailing) {
                if UserDefaults.standard.bool(forKey: "videosUITestLayoutToggle") {
                    Button { model.debugForceCompact.toggle() } label: {
                        Image(systemName: "rectangle.portrait.arrowtriangle.2.outward").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text(verbatim: "Toggle compact layout")).help(Text(verbatim: "Toggle compact layout"))
                    .accessibilityIdentifier("videos.debug.toggleCompact.sheet")
                    .padding(.top, 52)
                }
            }
            #endif
    }
}
