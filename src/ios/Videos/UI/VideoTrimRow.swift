import SwiftUI
import UIKit

/// Trim in the clip's context bar: one clip's edges, a frame at a time, with the timeline in view. No form: it holds nothing
/// that isn't in the project, so it locks nothing, and Undo works.
struct VideoTrimRow: Equatable {
    let clip: Int64
    /// The clip's length when the row opened (ticks).
    let length: Int64
    var edge = VideoEdge.in
}

extension VideosModel {
    /// Opens the row on the clip's start.
    func openTrimRow(_ ref: VideoClipRef) {
        afterSettlingTitle { [weak self] in
            guard let self, self.selectedClip["clip"].int == ref.clip else { return }
            self.trimRow = VideoTrimRow(clip: ref.clip, length: ref.end - ref.start)
            self.showTrimEdge()
        }
    }
    func endTrimRow() { if trimRow != nil { trimRow = nil } }
    /// It goes with its clip: another one selected, or none, ends it. So does a cut of the clip, its Undo or its Redo, as the
    /// length then changes by what nobody trimmed.
    func followTrimRow(from old: VideoJSON) {
        guard let trimRow else { return }
        if selectedClip["clip"].int != trimRow.clip || wasCut(trimRow.clip, from: old) { self.trimRow = nil }
    }
    /// The clip has another length and its track other clips: a trim changes only the first.
    private func wasCut(_ clip: Int64, from old: VideoJSON) -> Bool {
        func track(_ project: VideoJSON) -> (length: Int64, clips: Set<Int64>)? {
            for track in project["sequence"]["video"].array + project["sequence"]["audio"].array {
                let items = track["items"].array
                if let item = items.first(where: { $0["clip"].int == clip }) {
                    return (item["end"].int - item["start"].int, Set(items.map { $0["clip"].int }))
                }
            }
            return nil
        }
        guard let was = track(old), let now = track(snapshot) else { return false }
        return was.length != now.length && was.clips != now.clips
    }
    func setTrimEdge(_ edge: VideoEdge) {
        guard trimRow != nil, trimRow?.edge != edge else { return }
        trimRow?.edge = edge
        showTrimEdge()
    }

    /// The frame at the edge: the clip's first, or the last one inside it. Nil while no row shows (wide and landscape keep it
    /// for when their layout goes).
    private var trimEdgeFrame: Int64? {
        guard layoutMode.hasContextBar, let trimRow, let ref = clipRef(trimRow.clip) else { return nil }
        return trimFrame(trimRow.edge, start: ref.start, end: ref.end)
    }
    /// The playhead is on the row's edge: it goes with it when Undo or Redo moves it.
    var isOnTrimEdge: Bool { trimEdgeFrame == frame }
    /// The monitor shows the edge.
    func showTrimEdge() {
        guard let shown = trimEdgeFrame else { return }
        if shown != frame || isPlaying || pendingPlayhead != nil { movePlayhead(to: shown) }
    }
    private func trimFrame(_ edge: VideoEdge, start: Int64, end: Int64) -> Int64 { (edge == .in ? start : end - 1) / ticksPerFrame }

    /// How far a step of `frames` moves the row's edge now (ticks); 0 at a limit, the clip's or that of one linked to it.
    private func trimStep(_ trimRow: VideoTrimRow, _ frames: Int64) -> Int64 {
        guard let track = tracks.first(where: { $0["items"].array.contains { $0["clip"].int == trimRow.clip } }), !track["locked"].flag,
              let clip = track["items"].array.first(where: { $0["clip"].int == trimRow.clip }) else { return 0 }
        return VideoTimelineMath.trim(trimRow.edge, of: clip, in: tracks, by: frames * ticksPerFrame, frameTicks: ticksPerFrame, ripple: timelineRipple)
    }
    /// Off at a limit, while something long has the editor, and under an alert, which a hold ends at. Not for the work of a
    /// step: that would end the hold too.
    func canStepTrim(_ frames: Int64) -> Bool {
        guard let trimRow else { return false }
        return open && !askHolding && recordingSince == nil && transferLabel == nil && error == nil && trimStep(trimRow, frames) != 0
    }
    /// Moves the edge, one undo step, and the playhead with it. One at a time: a held button's next step is the one after this
    /// has landed. It is for the clip and the edge it was asked for, whatever the row has gone on to when its turn comes, and
    /// what is asked for after it (Undo, Ask Senko, Close) waits for it.
    func stepTrim(_ frames: Int64) {
        guard let row = trimRow, canStepTrim(frames), !trimStepPending else { return }
        trimStepPending = true
        takeSettingTurn { [weak self] here in
            guard let self else { return }
            let delta = here ? self.trimStep(row, frames) : 0
            guard delta != 0, let ref = self.clipRef(row.clip) else { return self.trimStepPending = false }
            var steps = [self.trimCommand(clip: row.clip, edge: row.edge, delta: delta, ripple: self.timelineRipple)]
            if self.trimRow == row, self.layoutMode.hasContextBar {
                // With the later clips following, the clip still starts where it did.
                let start = row.edge == .in && !self.timelineRipple ? ref.start + delta : ref.start
                let shown = self.trimFrame(row.edge, start: start, end: row.edge == .out ? ref.end + delta : ref.end)
                steps.append((id: "playhead.set", params: ["frame": .integer(shown)]))
            }
            if let calls = self.previewCalls { self.trimStepPending = false; return calls.run(steps) }
            // The row can have gone on to the clip's other edge, which a step can move too (later clips following).
            let landing = self.runAll(steps) { [weak self] in if self?.trimRow?.clip == row.clip { self?.showTrimEdge() } }
            Task { [weak self] in await landing?.value; self?.trimStepPending = false }
        }
    }

    /// How much longer or shorter the clip is than when the row opened, as a timecode.
    var trimmedText: String {
        guard let trimRow, let ref = clipRef(trimRow.clip) else { return "" }
        let frames = (ref.end - ref.start - trimRow.length) / ticksPerFrame
        let time = VideoTimeline.timecode(abs(frames), fps: VideoTimeline.fps(snapshot["sequence"]), duration: snapshot["sequence"]["durationFrames"].int)
        return (frames < 0 ? "−" : frames > 0 ? "+" : "") + time
    }
}

/// The row: Start or End, one frame earlier and later (held, they repeat), what is trimmed so far, and Done, which is always in
/// view. In a narrow window the time goes first, then Done's word (VoiceOver still speaks it).
struct VideoTrimBar: View {
    let model: VideosModel
    let row: VideoTrimRow

    var body: some View {
        let trimmed = model.trimmedText
        ViewThatFits(in: .horizontal) {
            line(trimmed)
            line(nil)
            line(nil, word: false)
            line(nil, word: false, squeezed: true)
        }
        .padding(.leading, SenkoSpace.s12).padding(.trailing, SenkoSpace.s8)
        .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, maxHeight: SenkoControl.hitArea)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.trim")
        .accessibilityAction(.escape) { model.endTrimRow() }
        .onChange(of: trimmed) { _, now in UIAccessibility.post(notification: .announcement, argument: now) }
    }

    private func line(_ trimmed: String?, word: Bool = true, squeezed: Bool = false) -> some View {
        HStack(spacing: SenkoSpace.s8) {
            edges.fixedSize(horizontal: !squeezed, vertical: false)
            HStack(spacing: SenkoSpace.s0) {
                step(-1, "chevron.left", id: "earlier") // direction: absolute (timeline)
                step(1, "chevron.right", id: "later") // direction: absolute (timeline)
            }
            .keepsLeftToRight()
            if let trimmed { time(trimmed) }
            Spacer(minLength: SenkoSpace.s0)
            Button { model.endTrimRow() } label: {
                if word { Label("Done", systemImage: "checkmark") } else { Label("Done", systemImage: "checkmark").labelStyle(.iconOnly) }
            }
            .buttonStyle(.senko(.primary, size: .compact, fullWidth: false, dense: word))
            .fixedSize()
            .accessibilityIdentifier("videos.trim.done")
        }
    }

    private var edges: some View {
        Picker(selection: Binding(get: { row.edge }, set: { model.setTrimEdge($0) })) {
            Text("Start (edge)").tag(VideoEdge.in)
            Text("End (edge)").tag(VideoEdge.out)
        } label: { Text("Edge") }
            .pickerStyle(.segmented)
            .keepsLeftToRight()
            .accessibilityIdentifier("videos.trim.edge")
    }

    private func step(_ frames: Int64, _ symbol: String, id: String) -> some View {
        let label: LocalizedStringKey = switch (row.edge, frames < 0) {
        case (.in, true): "Trim start earlier"
        case (.in, false): "Trim start later"
        case (.out, true): "Trim end earlier"
        case (.out, false): "Trim end later"
        }
        return SenkoIconButton(symbol, label: label) { model.stepTrim(frames) }
            .buttonRepeatBehavior(.enabled)
            .disabled(!model.canStepTrim(frames))
            .accessibilityIdentifier("videos.trim.\(id)")
    }

    /// With the sign's room kept, so nothing moves under a held button.
    private func time(_ trimmed: String) -> some View {
        Text(verbatim: "−" + trimmed.filter { $0 != "−" && $0 != "+" }).hidden()
            .overlay(alignment: .trailing) { Text(verbatim: trimmed).foregroundStyle(SenkoColor.secondary) }
            .senkoType(.caption).monospacedDigit().lineLimit(1).fixedSize()
            .keepsLeftToRight()
            .accessibilityElement()
            .accessibilityLabel("Trim")
            .accessibilityValue(trimmed)
            .accessibilityIdentifier("videos.trim.value")
    }
}
