import SwiftUI

/// The wide inspector's Properties with nothing selected and no form open (`videos.inspector.project`): the project's
/// name, picture size, frame rate and length, and a button to its settings form (`sequence.settings`).
struct VideoProjectSummary: View {
    let model: VideosModel
    /// Opens the project settings form (the editor's `choose("sequence.settings")`).
    let openSettings: () -> Void

    var body: some View {
        let sequence = model.snapshot["sequence"]
        List {
            Group {
                Section {
                    row("Name", model.projectTitle.isEmpty ? AppLocalized("Untitled Video") : model.projectTitle, id: "name")
                    row("Size", Self.size(sequence), id: "size")
                    row("Frame rate", Self.frameRate(sequence), id: "frameRate")
                    // "Length" alone is a distance (the Glint and Long Shadow effects); the project's length is a duration.
                    row("Length (duration)", Self.length(sequence), id: "length")
                }
                Section {
                    Button(action: openSettings) { Label("Project settings", systemImage: "gearshape") }
                        .foregroundStyle(SenkoColor.ember)
                        .disabled(!model.commands.contains { $0.id == "sequence.settings" })
                        .accessibilityIdentifier("videos.inspector.project.settings")
                }
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsPage()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.inspector.project")
    }

    private func row(_ title: LocalizedStringKey, _ value: String, id: String) -> some View {
        LabeledContent {
            Text(verbatim: value).foregroundStyle(SenkoColor.secondary).monospacedDigit().lineLimit(1).truncationMode(.middle)
        } label: { Text(title).foregroundStyle(SenkoColor.ink) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("videos.inspector.project.\(id)")
    }

    /// `1920 × 1080`.
    static func size(_ sequence: VideoJSON) -> String {
        "\(sequence["settings"]["width"].int) × \(sequence["settings"]["height"].int)"
    }
    /// `30 fps`, `29.97 fps`, as the title row writes it.
    static func frameRate(_ sequence: VideoJSON) -> String {
        let rate = sequence["settings"]["frame_rate"]
        return VideosChrome.frameRateText(num: rate["num"].int, den: rate["den"].int)
    }
    /// `0:12` (`1:02:05` from an hour up), as the title row writes it.
    static func length(_ sequence: VideoJSON) -> String {
        let rate = sequence["settings"]["frame_rate"]
        return VideosChrome.durationText(frames: sequence["durationFrames"].int, rateNum: rate["num"].int, rateDen: rate["den"].int)
    }
}

/// The Media list's "Import from" row (the wide inspector's Media tab and the phone's Media sheet): Photos, Files, Audio and
/// Record as four equal tiles, an ember icon over each label. Ids `<prefix>.photos`, `.files`, `.record`.
struct VideoMediaImportRow: View {
    let prefix: String
    let photos: () -> Void
    let files: () -> Void
    let audio: () -> Void
    /// Starts the voice-over recording (`VideosModel.startRecording`), as Editing tools' Record voice-over does.
    let record: () -> Void

    var body: some View {
        HStack(spacing: SenkoSpace.s8) {
            tile("Photos", symbol: "photo.on.rectangle", spoken: "From Photos", id: "photos", action: photos)
            tile("Files", symbol: "folder", spoken: "From Files", id: "files", action: files)
            tile("Audio", symbol: "waveform", spoken: "Audio", id: "audio", action: audio)
            tile("Record", symbol: "mic", spoken: "Record voice-over", id: "record", action: record)
        }
    }

    private func tile(_ title: LocalizedStringKey, symbol: String, spoken: LocalizedStringKey, id: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: SenkoSpace.s6) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember)
                Text(title).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ink).lineLimit(1).senkoFit(.moderate)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(spoken))
        .accessibilityIdentifier("\(prefix).\(id)")
    }
}

/// The Media list's empty "Project media": a dashed box saying what will be kept there.
struct VideoMediaEmptyBox: View {
    let prefix: String
    var body: some View {
        Text("Clips, photos and sounds you import are kept here.")
            .senkoType(.body).foregroundStyle(SenkoColor.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.horizontal, SenkoSpace.s12).padding(.vertical, SenkoSpace.s8)
            .overlay {
                RoundedRectangle(cornerRadius: SenkoRadius.md)
                    .strokeBorder(SenkoColor.line, style: StrokeStyle(lineWidth: SenkoBorder.regular, dash: [4, 3]))
            }
            .accessibilityIdentifier("\(prefix).empty")
    }
}
