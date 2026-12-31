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
        .background(ShellHostReader(host: host, form: .phone, afterPanel: ShellAfterPanel()))
        .onChange(of: pickerOrAlert, initial: true) { _, up in
            guard !up else {
                othersUp = true
                return
            }
            Task {
                await host.waitUntilClear()
                if !pickerOrAlert { othersUp = false }
            }
        }
        .onChange(of: photo) { _, item in if let item { photo = nil; model.importPhoto(item) } }
        // Entering wide moves what is up into the inspector: History becomes its tab, a form or the tools Properties, Media
        // and Clip their tab (History, Media and Clip close: leaving wide later never brings back a stale one). Leaving wide
        // keeps the tab; a form and the tools go back to the panel with their values.
        .onChange(of: model.layoutMode) { old, new in
            guard new == .wide, old != .wide else { return }
            model.inspectorTab = VideoInspectorRules.tabEnteringWide(current: model.inspectorTab, history: history,
                                                                      form: model.formOpen, panel: model.openPanel)
            history = false; model.openPanel = nil
        }
        // A number still being typed in the Clip list is the clip's it was typed for.
        .onChange(of: model.selectedClip["clip"]) { model.drafts.endTyping(VideoFormDrafts.clip) }
        #if DEBUG
        // `-videosUITestOpen media|clip|history|ask`: that panel, History or Ask Senko's panel (screenshots; tabletop on the Duo's outer display
        // folds ⋯ into the system column).
        .task {
            guard let form = UserDefaults.standard.string(forKey: "videosUITestOpen") else { return }
            try? await Task.sleep(for: .seconds(1))
            guard model.open else { return }
            switch form {
            case "media": model.show(.media)
            case "clip": model.show(.clip)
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
        case .form:
            VStack(spacing: SenkoSpace.s0) {
                formHeader
                forms(.sheet)
            }
            .modifier(VideoFormSurface(panel: model.formHeader))
            .modifier(VideoFormSheet(model: model, detent: $formDetent, cap: tabletopSheetHeight))
            .modifier(VideoErrorAlert(model: model, shown: formInSheet))
        case .history: VideoHistorySheet(model: model, cap: tabletopSheetHeight)
        case .share(let url): EditorActivityView(url: url) { sheetGone(sheet) }
            .presentationDetents([.medium, .large]).ignoresSafeArea()
        case .media:
            VStack(spacing: 0) {
                EditorPanelHeader(symbol: "photo.on.rectangle", title: "Media", closable: true, closeID: "videos.panel.close") { model.openPanel = nil }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("videos.panel.header")
                media(column: false)
            }
            .background(SenkoColor.paper)
            .presentationDetents(tabletopSheetHeight.map { [.height($0)] } ?? (dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large]))
            .presentationDragIndicator(.visible)
        }
    }
    enum VideoImport { case photos, files, audio }
    private func requestImport(_ source: VideoImport) {
        pendingImport = source
        // A sheet up: the picker waits for it to go (presentPendingImport on dismiss).
        let sheet = wantedSheet != nil
        model.closeForms()
        if !sheet { presentPendingImport() }
    }
    func presentPendingImport() {
        guard let source = pendingImport else { return }
        pendingImport = nil
        switch source { case .photos: photos = true; case .files: importingAudio = false; importing = true; case .audio: importingAudio = true; importing = true }
    }
    enum VideoSheet: Identifiable {
        case form, history, media, share(URL)
        var id: String {
            switch self {
            case .form: "form"
            case .history: "history"
            case .media: "media"
            case .share(let url): "share:\(url.absoluteString)"
            }
        }
    }
    /// The sheet that is open, or waits for the shell's menu to go. A finished file's Share waits for whatever else is over
    /// the editor, its dismissal included (what is asked for before that is lost), and stays once it is up.
    var wantedSheet: VideoSheet? {
        if let url = model.sharing, shareUp { return .share(url) }
        if history, model.layoutMode != .wide { return .history }
        if model.formUp, model.formPlacement == .sheet { return .form }
        if let url = model.sharing, !pickerOrAlert, !othersUp { return .share(url) }
        if model.openPanel == .media, model.layoutMode != .wide { return .media }
        return nil
    }
    /// The open form is in a sheet, which then says what went wrong: an alert of the editor's own would take it down, and the
    /// form with it.
    var formInSheet: Bool { if case .form = wantedSheet { true } else { false } }
    var shareUp: Bool { if case .share = sheetUp { true } else { false } }
    private var pickerOrAlert: Bool { pendingImport != nil || importing || photos || deletingOpen || model.error != nil }
    private var presentedSheet: Binding<VideoSheet?> {
        Binding(get: { menuGone ? wantedSheet : nil }, set: { if $0 == nil, let sheetUp { sheetGone(sheetUp) } })
    }
    /// `sheet` was closed: it alone, so a file waiting behind it is offered next.
    private func sheetGone(_ sheet: VideoSheet) {
        switch sheet {
        case .share(let url): if model.sharing == url { model.sharing = nil }
        // Where the form goes is read now: the sheet that a rotation or a fold takes down comes here too, and its form stays.
        case .form: if model.formPlacement == .sheet { model.closeForms() }
        case .history: history = false
        case .media: model.openPanel = nil
        }
    }

    // MARK: Forms

    /// The open form and what it was opened from, for the shell's panel, the inspector or a sheet.
    func forms(_ host: StudioPanelPlacement) -> some View {
        VideoForms(model: model, host: host, importTimeline: { importingTimeline = true; relinkItem = nil; requestImport(.files) },
                   relink: { item, force in relinkItem = item; forceReplacement = force; importingTimeline = false; requestImport(.files) }) {
            if host == .inspector {
                if model.selectedClip != .null {
                    clipList(id: "videos.inspector.clip")
                } else {
                    VideoProjectSummary(model: model) { model.choose("sequence.settings") }
                }
            } else if model.openPanel == .clip {
                clipList()
            }
        }
    }
    /// The panel's header, where the shell has no panel to put it on. Nothing over the clip or the project in the inspector.
    @ViewBuilder var formHeader: some View {
        if let panel = model.formHeader {
            StudioPanelHeader(panel: panel) {
                StudioPanelTitle(title: panel.title).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8)
        }
    }
    /// The inspector's Properties (wide): the open form, else the selected clip, else the project. Closing a form leaves the
    /// tab on Properties.
    var inspectorProperties: some View {
        VStack(spacing: SenkoSpace.s0) {
            formHeader
            forms(.inspector)
        }
        .modifier(VideoFormSurface(panel: model.formHeader))
    }
    /// The Media sheet uses the same grouped list as Editing tools and the command forms, so they read as one family.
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
                                        if !column { model.openPanel = nil }
                                        model.startRecording()
                                    })
                    // In the card with Track, as New video's format chips are: one closed card under the header.
                    .listRowInsets(EdgeInsets(top: SenkoSpace.s12, leading: SenkoSpace.s20, bottom: SenkoSpace.s16, trailing: SenkoSpace.s20))
            } header: { Text("Import from") }.listRowBackground(SenkoColor.surface)
            Section {
                if model.media.isEmpty {
                    // Edge to edge with the cards above and below it.
                    VideoMediaEmptyBox(prefix: prefix)
                        .listRowInsets(EdgeInsets(top: SenkoSpace.s4, leading: SenkoSpace.s0, bottom: SenkoSpace.s4, trailing: SenkoSpace.s0))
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
                    Button("Color clip", systemImage: "paintpalette") { model.choose("file.newColorMatte") }
                        .accessibilityIdentifier("\(prefix).colorClip") // l10n-ok: a test id
                    // A title goes straight onto the timeline at the playhead, typed on the preview with the Title panel open.
                    Button("Title (text clip)", systemImage: "textformat") { model.openPanel = nil; model.addTitle() }
                        .accessibilityIdentifier("\(prefix).title")
                } header: { Text("Create") } footer: { Text("Color clips are added to this project's media. Titles go straight onto the timeline.") }
                if !model.missingMedia.isEmpty {
                    Section {
                        Button("Relink missing media (\(model.missingMedia.count))", systemImage: "exclamationmark.triangle") { model.openTools() }
                    }
                }
            }.listRowBackground(SenkoColor.surface)
        }.videoSheetPage().disabled(locked)
    }
    /// The Clip list (the Clip panel, and wide's Properties with a clip selected): the clip's header, its Sound, Timing
    /// and Effects (VideoClipHeader.swift), then Ask Senko, Move, Split and Fit to frame, its title, the nudges, masks
    /// and Delete. `id` goes on the list itself: on the page around it two elements have it, and a container of its own stays
    /// in VoiceOver's way when a form covers the list.
    private func clipList(id: String? = nil) -> some View {
        List {
            if model.selectedClip == .null {
                SenkoSectionEmpty("No clip selected", systemImage: "rectangle.dashed", message: "Tap a clip on the timeline to trim it, add effects or adjust its sound.")
                    .listRowBackground(Color.clear)
            } else {
                Section { VideoClipHeader(model: model, clip: model.selectedClip) }.listRowBackground(SenkoColor.surface)
                VideoClipQuickSections(model: model, choose: model.openForm)
                Group {
                Section {
                    // Ask Senko about this clip (its chip names it), as the phone context bar's chip.
                    Button {
                        guard let ref = model.selectedClipRef else { return }
                        // Ask Senko's panel is the editor's own: a sheet would cover it.
                        if model.formPlacement == .sheet { model.closeForms() }
                        model.performContextAction(.askSenko, ref, open: model.openForm)
                    } label: {
                        Label { Text("Ask Senko") } icon: { SenkoMark.image(size: .control).accessibilityHidden(true) }
                    }
                    .foregroundStyle(SenkoColor.ember)
                    .disabled(!model.askEntryEnabled)
                    .accessibilityIdentifier("videos.clip.askSenko")
                    Button("Move", systemImage: "arrow.left.and.right") { model.openForm("timeline.move") }
                    Button("Split at playhead", systemImage: "scissors") { model.runEdit("sequence.addEdit") }
                    if model.snapshot["sequence"]["video"].array.contains(where: { $0["items"].array.contains(where: { $0["clip"] == model.selectedClip["clip"] }) }) {
                        Toggle(isOn: Binding(get: { model.selectedClip["scaleToFrame"].flag }, set: { _ in model.runEdit("clip.scaleToFrameSize") })) {
                            Label("Fit to frame", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                    }
                }
                if let title = model.firstTitle(in: model.selectedClip) {
                    Section {
                        Button("Title (text clip)", systemImage: "textformat") { model.openTitlePanel(title) }
                            .accessibilityIdentifier("videos.clip.title")
                    }
                }
                Section("Nudge one frame") {
                    Button("Trim start later", systemImage: "arrow.right.to.line") { trim("in", 1) } // direction: absolute (timeline)
                    Button("Trim end earlier", systemImage: "arrow.left.to.line") { trim("out", -1) } // direction: absolute (timeline)
                }
                Section("Masks") {
                    Button("Create mask", systemImage: "circle.dashed") { model.openForm("masks.add") }
                    Button("Mask controls", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { model.openForm("masks.set") }
                }
                Section {
                    Button("Delete clip", systemImage: "trash", role: .destructive) { model.runEdit("edit.clear") }.foregroundStyle(SenkoColor.error)
                    // Delete leaves the clip's place empty; this one brings the later clips of its tracks up to close it.
                    Button("Ripple delete", systemImage: "delete.backward", role: .destructive) { model.rippleDelete() }.foregroundStyle(SenkoColor.error)
                        .accessibilityIdentifier("videos.clip.rippleDelete")
                }
                }.listRowBackground(SenkoColor.surface)
            }
        }.accessibilityIdentifier(id ?? "", isEnabled: id != nil).videoSheetPage().disabled(locked)
    }
    private func trim(_ edge: String, _ delta: Int64) { model.runEdit("timeline.trim", ["clip": model.selectedClip["clip"], "edge": .string(edge), "deltaFrames": .integer(delta)]) }
}

/// A form's box where the shell draws none: its header and content as one element with the panel's id, which the escape
/// gesture closes.
private struct VideoFormSurface: ViewModifier {
    let panel: StudioPanel?
    func body(content: Content) -> some View {
        content.background(SenkoColor.paper)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(panel?.id ?? "", isEnabled: panel != nil)
            .accessibilityAction(.escape) { panel?.close() }
    }
}

/// Says why something could not be done, over the editor or the sheet it is on.
struct VideoErrorAlert: ViewModifier {
    let model: VideosModel
    let shown: Bool
    func body(content: Content) -> some View {
        content.alert("Video could not be updated", isPresented: Binding(get: { shown && model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }
}

/// The forms' sheet (landscape; Project settings wherever there is no inspector): medium and large, large only at
/// accessibility sizes. While the eyedropper is armed it drops to medium and lets taps reach the monitor above. While a mask
/// or an effect's points show on the preview, the monitor (and the editor's Undo) above a medium sheet take touches too; so
/// does the Title panel's (the title is typed and chosen on the preview).
private struct VideoFormSheet: ViewModifier {
    let model: VideosModel
    @Binding var detent: PresentationDetent
    /// Tabletop: the sheet's one height, the flat half's (`VideosLayout.tabletopSheetHeight`), so it never covers the
    /// preview on the upright half (the eyedropper has no need to lower it).
    var cap: CGFloat?
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    private var opening: PresentationDetent {
        cap.map { .height($0) } ?? (dynamicTypeSize.isAccessibilitySize ? .large : .medium)
    }
    func body(content: Content) -> some View {
        let sampling = model.samplingID != nil
        // A mask or points on the preview: the monitor must be reachable, at accessibility sizes too (the sheet still opens
        // large there; it can be lowered to medium).
        let preview = sampling || model.previewTarget?.isShape == true || model.titlePanelOpen || model.transitionPanelOpen
        let detents: Set<PresentationDetent> = cap.map { [.height($0)] }
            ?? (dynamicTypeSize.isAccessibilitySize && !preview ? [.large] : [.medium, .large])
        content
            .presentationDetents(detents, selection: $detent)
            .presentationBackgroundInteraction(preview ? .enabled(upThrough: cap.map { .height($0) } ?? .medium) : .disabled)
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(model.formApplying)
            .onAppear { detent = opening }
            // Into or out of tabletop (or the flat half resizing): the sheet takes that mode's height.
            .onChange(of: cap) { detent = opening }
            .onChange(of: model.samplingID) { _, armed in if armed != nil { detent = cap.map { .height($0) } ?? .medium } }
            // A form that closes stops the eyedropper (VideosModel.formChanged); one moving to another host keeps it.
            #if DEBUG
            // `-videosUITestTimelineProbe YES`: the sheet's frame, for the tabletop test (its top against the crease).
            .background {
                if VideoTimelineStateProbe.enabled {
                    SenkoColor.ink.opacity(0.01).ignoresSafeArea().accessibilityElement()
                        .accessibilityLabel(Text(verbatim: "Form sheet")).accessibilityValue(Text(verbatim: cap.map { "cap=\(Int($0))" } ?? "cap=none"))
                        .accessibilityIdentifier("videos.debug.formSheet")
                }
            }
            #endif
    }
}
