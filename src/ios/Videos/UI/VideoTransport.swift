import SwiftUI
import UIKit

/// Previous frame · Play/Pause · Next frame, centred in the viewer bar (`VideoViewerBar`): Style icon buttons around Play,
/// the filled `SenkoCircleButton`. While the preview prepares or stalls, Play becomes an ember ring filling with the progress around a stop glyph (no spinner over the preview);
/// tapping it cancels. VoiceOver hears "Preparing preview" when a start begins and "Playing" once it plays (announced once,
/// by the viewer bar: `VideoPlaybackAnnouncer`).
struct VideoTransport: View {
    let model: VideosModel
    var body: some View {
        let waiting = model.playback.waitingProgress
        let locked = model.busy || model.recordingSince != nil
        let steps = Self.stepsEnabled(durationFrames: model.snapshot["sequence"]["durationFrames"].int, locked: locked)
        // Play (a read) stays usable while Ask Senko holds the editor; the frame steps write the playhead and wait.
        let playLocked = (model.busy && !model.askHolding) || model.recordingSince != nil
        HStack(spacing: 4) {
            // Each in the bar's 44-point slot (`VideosLayout.transportSlot`); the Style buttons' 48-point targets reach 2
            // points past it on each side, into the 4-point gaps, so the bar keeps its width.
            SenkoIconButton("backward.frame", label: "Previous frame") { model.stepFrame(-1) }
                .disabled(!steps)
                .accessibilityIdentifier("videos.transport.previous")
                .frame(width: VideosLayout.transportSlot, height: VideosLayout.transportSlot)
            SenkoCircleButton(waiting != nil ? "stop.fill" : model.isPlaying ? "pause.fill" : "play.fill",
                              spoken: Text(verbatim: playTitle(waiting)), filled: true, progress: waiting) { model.togglePlay() }
                // Pause and cancel always work; a new start waits for the engine (a commit in flight),
                // shown as disabled rather than a tap that does nothing.
                .disabled(model.snapshot["sequence"]["durationFrames"].int == 0 || (!model.isPlaying && playLocked))
                .accessibilityValue(playValue(waiting))
                .accessibilityIdentifier("videos.transport.play")
                .frame(width: VideosLayout.transportSlot, height: VideosLayout.transportSlot)
            SenkoIconButton("forward.frame", label: "Next frame") { model.stepFrame(1) }
                .disabled(!steps)
                .accessibilityIdentifier("videos.transport.next")
                .frame(width: VideosLayout.transportSlot, height: VideosLayout.transportSlot)
        }
            // Transport reads left to right everywhere: previous frame on the left, next on the right.
            .keepsLeftToRight()
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    /// The frame steps: an empty sequence has nothing to step through (dim, as Play); work running or a voice-over
    /// recording holds them too.
    nonisolated static func stepsEnabled(durationFrames: Int64, locked: Bool) -> Bool { durationFrames > 0 && !locked }
    private func playTitle(_ waiting: Double?) -> String {
        if waiting != nil { return AppLocalized("Cancel preview") }
        return model.isPlaying ? AppLocalized("Pause preview") : AppLocalized("Play preview")
    }
    private func playValue(_ waiting: Double?) -> String {
        if let waiting { return AppLocalized("Preparing preview, \(waiting.formatted(.percent.precision(.fractionLength(0))))") }
        return model.playback.phase == .playing ? AppLocalized("Playing") : ""
    }
    /// What VoiceOver hears for a phase change: preparing when a start or a stall begins, playing
    /// once it plays (after preparing or a stall); nil for no announcement.
    static func announcement(from old: VideoPlayback.Phase, to new: VideoPlayback.Phase) -> String? {
        switch (old, new) {
        case (.idle, .preparing), (.ended, .preparing), (.failed, .preparing): AppLocalized("Preparing preview")
        // A stall: playback waits on the current frame until enough is ready again.
        case (.playing, .stalled): AppLocalized("Preparing preview")
        case (.preparing, .playing), (.stalled, .playing): AppLocalized("Playing")
        default: nil
        }
    }
}

/// Status under the viewer bar's timecode while the preview prepares or stalls.
struct VideoPlaybackStatus: View {
    let playback: VideoPlayback
    var body: some View {
        let waiting = playback.waitingProgress != nil
        Label {
            Text(verbatim: AppLocalized("Preparing preview…"))
        } icon: {
            Image(systemName: "hourglass").senkoIcon(SenkoIconSize.small)
        }
            .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
            .opacity(waiting ? 1 : 0)
            .accessibilityHidden(!waiting)
            .accessibilityIdentifier(waiting ? "videos.status" : "")
    }
}
