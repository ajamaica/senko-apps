import SwiftUI

/// The notices above the workspace (the library shows them at the bottom): a voice-over recording, a transfer, a
/// running export, and "Updated by Senko" after the agent changed the project.
struct VideosNotices: View {
    let model: VideosModel
    /// Shows a voice-over recording.
    var recording = true
    /// Shows the passing ones: a transfer, an export, "Updated by Senko".
    var notices = true
    /// On `VideosNoticeCard`: the banners draw no tint or margin of their own.
    var floating = false
    private var locked: Bool { model.editsRefused }

    var body: some View {
        if recording, let began = model.recordingSince {
            TimelineView(.periodic(from: began, by: 1)) { context in
                SenkoBanner(text: Text("Voice-over · \(Int(context.date.timeIntervalSince(began))) s").monospacedDigit(), symbol: "mic.fill") {
                    Button { model.stopRecording() } label: {
                        Label("Stop and save", systemImage: "record.circle").labelStyle(.titleAndIcon).frame(minHeight: 44)
                    }.accessibilityIdentifier("videos.editor.recording.stop")
                    Button(role: .destructive) { model.discardRecording() } label: {
                        Label("Discard", systemImage: "trash").labelStyle(.titleAndIcon).frame(minHeight: 44)
                    }.foregroundStyle(SenkoColor.error).accessibilityIdentifier("videos.editor.recording.discard")
                }
                .accessibilityElement(children: .contain).accessibilityIdentifier("videos.editor.recording")
            }
        }
        if notices, model.recordingSince == nil, let label = model.transferLabel {
            SenkoBanner(text: model.cancellingTransfer ? Text("Cancelling…") : Text(LocalizedStringKey(label)), symbol: "arrow.down.circle", floating: floating,
                         detail: model.transferProgress.map { Text($0, format: .percent.precision(.fractionLength(0)).rounded(rule: .down)) },
                         progress: model.transferProgress.map { .fraction($0) } ?? .running) {
                Button { model.cancelTransfer() } label: {
                    Label("Cancel transfer", systemImage: "xmark.circle").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }.help("Cancel transfer").disabled(model.cancellingTransfer).accessibilityIdentifier("videos.editor.transfer.cancel")
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("videos.editor.transfer")
        } else if notices, model.recordingSince == nil, let progress = model.progress {
            // "Working" then its percentage, apart: only the word may truncate (a narrow monitor column, German).
            SenkoBanner(text: Text("Working (progress)"), symbol: "gearshape.2", floating: floating,
                         detail: Text(progress, format: .percent.precision(.fractionLength(0)).rounded(rule: .down)), progress: .fraction(progress)) {
                Button { model.cancelExport() } label: {
                    Label("Stop", systemImage: "stop.circle").labelStyle(.titleAndIcon).frame(minHeight: 44)
                }.accessibilityIdentifier("videos.editor.progress.stop")
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("videos.editor.progress")
        }
        if notices, Self.showsSenkoNotice(model) {
            SenkoBanner(text: Text("Updated by Senko"), symbol: nil, floating: floating) {
                Button { model.undoSenkoUpdate() } label: {
                    Image(systemName: "arrow.uturn.backward").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("Undo").help("Undo").disabled(locked).accessibilityIdentifier("videos.editor.senkoBanner.undo")
                Button { model.dismissSenkoUpdate() } label: { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Dismiss update").help("Dismiss update").accessibilityIdentifier("videos.editor.senkoBanner.dismiss")
            }
            .accessibilityIdentifier("videos.editor.senkoBanner")
        }
    }
    /// "Updated by Senko" steps aside while the preview's handles show (it would sit on them, at the top of the monitor);
    /// transfers and exports keep showing their progress.
    static func showsSenkoNotice(_ model: VideosModel) -> Bool { model.senkoUpdate && !model.previewToolActive }
}

/// The passing notices on an opaque card (they float over the monitor).
struct VideosNoticeCard: View {
    let model: VideosModel
    var body: some View {
        if VideosNotices.showsSenkoNotice(model) || (model.recordingSince == nil && (model.transferLabel != nil || model.progress != nil)) {
            // One surface: the banners inside draw no tint or margin of their own (`floating`).
            VStack(spacing: 0) { VideosNotices(model: model, recording: false, floating: true) }
                .background(SenkoColor.paper, in: RoundedRectangle(cornerRadius: SenkoRadius.xl))
                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xl).strokeBorder(SenkoColor.ember.opacity(0.18), lineWidth: SenkoBorder.regular))
                .shadow(color: SenkoColor.shadow, radius: SenkoElevation.dialog, y: 2)
                // The frame already holds the monitor's 12pt paddings: another 12 floats the card inside the picture.
                .padding(.horizontal, 24)
        }
    }
}
