import SwiftUI
import UIKit

/// The viewer panel's bar under the picture (`VideosLayout.viewerBarHeight`): the playhead's timecode leading (ember, with
/// the playback status under it while the preview prepares), the transport centred and the sequence's length trailing.
/// `stacked` (accessibility text sizes): the two timecodes on one row above the buttons, the bar growing as it needs.
/// Time and transport read left to right in every language. The playhead is read in a leaf (`VideoTimelineLeaf`), so a
/// frame tick redraws the timecode's text, not the bar.
struct VideoViewerBar: View {
    let model: VideosModel
    var stacked = false
    /// The bar's width and one timecode's (the `00:00:00` shape at the current text size): they decide, by
    /// `VideosLayout.viewerBarShowsLength`, whether the length fits. A frame tick changes neither, so it redraws only the
    /// playhead's leaf (no `ViewThatFits` measuring two candidate bars each tick).
    @State private var width: CGFloat = .infinity
    @State private var timecodeWidth: CGFloat = 0
    var body: some View {
        Group {
            if stacked {
                VStack(spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        playhead.frame(maxWidth: .infinity, alignment: .leading)
                        length
                    }
                    VideoTransport(model: model)
                }.padding(.vertical, 4)
            } else {
                // A column too narrow for both timecodes beside the buttons (landscape's monitor column) drops the
                // sequence's length first, so the playhead's timecode stays readable.
                HStack(spacing: 8) {
                    playhead.frame(maxWidth: .infinity, alignment: .leading)
                    VideoTransport(model: model)
                    if VideosLayout.viewerBarShowsLength(width: width, timecode: timecodeWidth) {
                        length.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .frame(height: VideosLayout.viewerBarHeight)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .background { timecodeShape }
                // The bar keeps its height: past this size the timecodes stack (`stacked`).
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .padding(.horizontal, SenkoSpace.s12)
        .keepsLeftToRight()
        // Once for the bar: VoiceOver hears "Preparing preview" and "Playing" one time each.
        .background { VideoPlaybackAnnouncer(playback: model.playback) }
    }

    /// A timecode's shape (digits as zeros), measured once per text size and sequence length, never drawn.
    private var timecodeShape: some View {
        let sequence = model.snapshot["sequence"]
        let total = max(1, sequence["durationFrames"].int)
        return Text(verbatim: VideoTimeline.timecode(0, fps: VideoTimeline.fps(sequence), duration: total))
            .senkoType(.footnote).monospacedDigit().fixedSize().hidden().accessibilityHidden(true)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { timecodeWidth = $0 }
    }

    /// The playhead's timecode, the status under it (only while waiting, so the timecode centres in the bar otherwise).
    private var playhead: some View {
        VideoTimelineLeaf {
            let sequence = model.snapshot["sequence"]
            let fps = VideoTimeline.fps(sequence), total = sequence["durationFrames"].int
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: VideoTimeline.timecode(model.frame, fps: fps, duration: max(1, total)))
                    .senkoType(.footnote).monospacedDigit().foregroundStyle(SenkoColor.ember)
                    .lineLimit(1).senkoFit(.strong)
                    .accessibilityLabel("Frame \(model.frame) of \(total)")
                    .accessibilityIdentifier("videos.timecode")
                if model.playback.waitingProgress != nil {
                    VideoPlaybackStatus(playback: model.playback).frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// The sequence's length (VoiceOver hears it in the playhead's label).
    private var length: some View {
        let sequence = model.snapshot["sequence"]
        let total = max(1, sequence["durationFrames"].int)
        return Text(verbatim: VideoTimeline.timecode(sequence["durationFrames"].int, fps: VideoTimeline.fps(sequence), duration: total))
            .senkoType(.footnote).monospacedDigit().foregroundStyle(SenkoColor.secondary)
            .lineLimit(1).senkoFit(.strong)
            .accessibilityHidden(true)
    }
}

/// Announces playback's phase changes to VoiceOver ("Preparing preview", "Playing"; `VideoTransport.announcement`). One
/// per viewer bar, in its own leaf: a phase or progress change re-evaluates only this.
private struct VideoPlaybackAnnouncer: View {
    let playback: VideoPlayback
    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: playback.phase) { old, new in
                guard let message = VideoTransport.announcement(from: old, to: new) else { return }
                UIAccessibility.post(notification: .announcement, argument: message)
            }
    }
}
