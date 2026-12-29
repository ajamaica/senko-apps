import SwiftUI

/// The Title panel (in the form host, beside or under the preview): the selected title layer's text, font and style, size,
/// color (swatches and the eyedropper), alignment, background and the clip's duration. Each control writes one command
/// when it is let go (one undo step): `graphics.set` with one property, or `timeline.trim` for the duration. The text
/// types like the field on the preview (one typing session, one undo step).
struct VideoTitlePanel: View {
    let model: VideosModel
    @Environment(\.videoFormClose) private var dismiss
    @State private var fonts: [VideoJSON] = []
    @State private var size = 100.0
    @State private var seconds = 5.0
    /// The color shown while a pick waits to be written (the system picker changes it continuously).
    @State private var color: Color?
    @State private var backgroundColor: Color?
    @FocusState private var typing: Bool
    @Environment(\.videoFormDrafts) private var drafts
    /// This panel's Text field among the form's fields (`VideoFormDrafts.setFocused`).
    @State private var fieldID = UUID()
    @Environment(\.videoFormHost) private var host

    /// The engine's defaults for a layer that never set them (font names, compared and sent, shown as the font menu shows
    /// any family).
    static let engineFont = "Inter" // l10n-ok: a font family name
    static let engineStyle = "Regular" // l10n-ok: a font style name, as the font lists it

    private var target: VideoTitleTarget? { model.titlePanelTarget }
    private var present: Bool { target.flatMap(model.titleEffectIndex) != nil }

    var body: some View {
        VideoFormScaffold {
            if let target, present {
                Section {
                    textRow(target)
                    VideoMenuRow(title: "Font", options: fontOptions(target), selection: menu(target, "font", fallback: Self.engineFont), id: "videos.panel.title.font", symbol: "textformat")
                    VideoMenuRow(title: "Style (font)", options: styleOptions(target), selection: menu(target, "font_style", fallback: Self.engineStyle), id: "videos.panel.title.style", symbol: "bold.italic.underline")
                    VideoSliderControl(title: "Size", value: $size, range: 8...400, step: 1, unit: "px", limit: 1...2000, id: "videos.panel.title.size",
                                       onCommit: { model.setTitleProp(target, "size", .number($0)) })
                        .environment(\.videoFormOwner, owner(target))
                    VideoColorRow(title: "Color", color: colorBinding(target, "fill_color", fallback: [1, 1, 1, 1], shown: $color), model: model,
                                  id: "videos.panel.title.color")
                    alignRow(target)
                }
                Section {
                    VideoToggleRow(title: "Background (color)", isOn: Binding(get: { model.titleParam(target, "background").flag },
                                                                      set: { model.setTitleProp(target, "background", .bool($0)) }),
                                   id: "videos.panel.title.background")
                    if model.titleParam(target, "background").flag {
                        VideoColorRow(title: "Background color", color: colorBinding(target, "background_color", fallback: [0, 0, 0, 1], shown: $backgroundColor),
                                      model: model, id: "videos.panel.title.background.color")
                    }
                    VideoSliderControl(title: "Duration (clip)", value: $seconds, range: 0.5...30, step: 0.5, unit: "s", limit: 0.5...3_600,
                                       id: "videos.panel.title.duration", onCommit: { model.setTitleDuration(target, seconds: $0) })
                        .environment(\.videoFormOwner, owner(target))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.panel.title")
        .task { fonts = await model.titleFonts() }
        .onAppear(perform: load)
        .onChange(of: model.snapshot["revision"]) { _, _ in load() }
        .onChange(of: model.titlePanelTarget) { _, _ in load() }
        // Closing the panel ends its typing session and writes a change waiting for its debounce (VideosModel.formChanged);
        // moving to another host, or another inspector tab, keeps both.
    }

    /// Reads the layer's size and its clip's duration (after any edit, here or elsewhere); a layer that went away closes
    /// the panel.
    private func load() {
        guard let target, present else {
            if model.titlePanelOpen, model.snapshot["sequence"] != .null { dismiss() }
            return
        }
        if model.titlePendingWrite == nil { color = nil; backgroundColor = nil }
        let value = model.titleParam(target, "size")
        size = value == .null ? 100 : value.double
        seconds = Double(model.snapshotClip(target.clip)["durationFrames"].int) / Double(model.nominalFPS)
    }

    private func owner(_ target: VideoTitleTarget) -> String { "\(target.clip).\(target.layer)" }

    // MARK: Text

    /// The layer's text, typed as one session (one undo step) like the field on the preview.
    private func textRow(_ target: VideoTitleTarget) -> some View {
        let text = Binding<String>(get: {
            if let editing = model.titleEditing, editing.target == target { return editing.text }
            return model.titleText(target)
        }, set: { next in
            if model.titleEditing?.target != target { model.beginTitleTyping(target, text: model.titleText(target), inline: false) }
            model.typeTitle(next)
        })
        return SenkoField("Text", focused: typing) {
            TextField("Text", text: text).senkoType(.headline, plain: true)
                .submitLabel(.done).focused($typing)
                .onSubmit { model.endTitleEditing() }
                .accessibilityIdentifier("videos.panel.title.text")
        }
        .onChange(of: typing) { _, now in
            drafts?.setFocused("titlePanel.text", fieldID, now)
            // The inline session on this title carries on here; else a new one starts from the text last sent (I1).
            if now { model.beginTitleTyping(target, text: model.titleText(target), inline: false) }
            else if let editing = model.titleEditing, !editing.inline {
                // Losing the keyboard in the host the editor shows ends this session. Losing it because that host is no
                // longer shown (a layout change moved the panel, another tab hid it) does not, and a close ends it itself
                // (VideosModel.formChanged). Decided once this update is done (the layout has its new mode), for this
                // session only.
                let host = host, session = editing.session
                Task { @MainActor in
                    await Task.yield(); await Task.yield()
                    if model.formHostIsLive(host), model.titleEditing?.session == session, model.titleEditing?.inline == false {
                        model.endTitleEditing()
                    }
                }
            }
        }
        .onAppear {
            // Shown again in the other host mid-session: the field takes the keyboard back and the session goes on.
            guard let editing = model.titleEditing, editing.target == target, !editing.inline else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                if !(drafts?.anyFocused ?? false) { typing = true }
            }
        }
        .onDisappear { drafts?.setFocused("titlePanel.text", fieldID, false) }
    }

    // MARK: Menus

    /// A menu writing `key` when a different choice is picked.
    private func menu(_ target: VideoTitleTarget, _ key: String, fallback: String) -> Binding<String> {
        Binding(get: {
            let value = model.titleParam(target, key).text
            return value.isEmpty ? fallback : value
        }, set: { next in
            let value = model.titleParam(target, key).text
            guard next != (value.isEmpty ? fallback : value) else { return }
            model.setTitleProp(target, key, .string(next))
        })
    }

    private func fontOptions(_ target: VideoTitleTarget) -> [VideoMenuOption] {
        fonts.map { VideoMenuOption($0["family"].text, verbatim: $0["family"].text) }
    }

    /// The chosen family's styles (the host op `fonts`).
    private func styleOptions(_ target: VideoTitleTarget) -> [VideoMenuOption] {
        let current = model.titleParam(target, "font").text
        let family = fonts.first { $0["family"].text == (current.isEmpty ? Self.engineFont : current) }
        return (family?["styles"].array ?? []).map { style in
            let text = style.text.isEmpty ? style["name"].text : style.text
            return VideoMenuOption(text, verbatim: text)
        }
    }

    // MARK: Color

    /// The layer's color `key` (RGBA in the snapshot). A pick shows at once and is written once the picks stop (0.4 s):
    /// a swatch or the eyedropper is one command, a drag in the system picker too.
    private func colorBinding(_ target: VideoTitleTarget, _ key: String, fallback: [Double], shown: Binding<Color?>) -> Binding<Color> {
        Binding(get: {
            if let pending = shown.wrappedValue { return pending }
            let value = model.titleParam(target, key).array
            return VideoColor.color(rgba: value.count >= 3 ? value : fallback.map(VideoJSON.number))
        }, set: { next in
            shown.wrappedValue = next
            // Written by the model after the picks stop; Done, Play, Undo and closing the panel write it at once. The
            // panel reads the engine's color again when the write's refresh lands (`load`).
            model.setTitlePropLater(target, key, .string(VideoColor.hex(next)))
        })
    }

    // MARK: Alignment

    private static let alignments: [(value: String, symbol: String, label: LocalizedStringKey)] = [
        ("left", "text.alignleft", "Left"), ("center", "text.aligncenter", "Center (alignment)"), ("right", "text.alignright", "Right")]

    /// Left, centre, right as one segmented control of glyphs (the engine's `align` choice 0, 1, 2).
    private func alignRow(_ target: VideoTitleTarget) -> some View {
        let current = Self.alignments.indices.contains(Int(model.titleParam(target, "align").int)) ? Self.alignments[Int(model.titleParam(target, "align").int)].value : "left"
        let selection = Binding<String>(get: { current }, set: { next in
            if next != current { model.setTitleProp(target, "align", .string(next)) }
        })
        return HStack(spacing: 8) {
            Text("Alignment").senkoType(.body)
            Spacer(minLength: SenkoSpace.s8)
            Picker(selection: selection) {
                ForEach(Self.alignments, id: \.value) { option in
                    Image(systemName: option.symbol).accessibilityLabel(Text(option.label)).tag(option.value)
                }
            } label: { Text("Alignment") }
                .pickerStyle(.segmented).fixedSize()
                .accessibilityIdentifier("videos.panel.title.align")
        }
        .frame(minHeight: 44)
    }
}
