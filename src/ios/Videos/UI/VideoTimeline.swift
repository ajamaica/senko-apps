import SwiftUI
import UIKit

/// A clip edge: `in` (its start) or `out` (its end), as `timeline.trim` and the transition commands name them.
enum VideoEdge: String {
    case `in`, out
}

/// The timeline's pure geometry: scrolling, zoom, trim limits and snapping. Frames for positions, ticks for edits.
enum VideoTimelineMath {
    /// The zoom factor's range, relative to the whole sequence fitting the width.
    static let zoomRange: ClosedRange<Double> = 0.25...16
    /// Snapping reaches this far (points on screen) to the playhead and other clip edges.
    static let snapPoints: CGFloat = 8

    /// Points a frame: at zoom 1 the whole sequence fits the `viewport` between `lead` and `tail` of room.
    static func scale(viewport: CGFloat, lead: CGFloat, tail: CGFloat, duration: Int64, zoom: Double) -> Double {
        Double(max(1, viewport - lead - tail)) / Double(max(1, duration)) * zoom
    }

    /// The frames the timeline lays out (its scale, content width, lane backgrounds and ruler): the sequence's, or ten
    /// seconds while it is empty, so an empty timeline's ruler reads 0:00 … 0:10 as the mockup shows. Scrubbing, timecodes
    /// and edits keep the real duration.
    static func layoutSpan(durationFrames: Int64, fps: Int64) -> Int64 { durationFrames > 0 ? durationFrames : 10 * max(1, fps) }

    /// A ruler label: `m:ss` (`h:mm:ss` from an hour), with `.ff` frames only when the step is under a second.
    static func rulerLabel(_ frame: Int64, step: Int64, fps: Int64) -> String {
        let seconds = frame / fps
        let base = seconds >= 3_600 ? String(format: "%lld:%02lld:%02lld", seconds / 3_600, seconds / 60 % 60, seconds % 60)
            : "\(seconds / 60):\(String(format: "%02lld", seconds % 60))"
        return step < fps ? "\(base).\(String(format: "%02lld", frame % fps))" : base
    }

    /// Ruler steps land on whole seconds (or whole frames when zoomed in) and stay at least 72 points apart, and at least
    /// a label's width + 12 (a frame-suffixed "0:01.06" or an hour's "1:00:00"), so labels never crowd.
    static func rulerStep(span: Int64, fps: Int64, scale: Double, width: (String) -> CGFloat = VideoRulerLabelWidths.width) -> Int64 {
        let candidates: [Int64] = [1, 2, 5, 10] + [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1_800, 3_600].map { $0 * fps }
        return candidates.first { candidate in
            let widest = width(rulerLabel(span, step: candidate, fps: fps))
            return CGFloat(Double(candidate) * scale) >= max(72, widest + 12)
        } ?? 3_600 * fps
    }

    /// The labelled ticks in the culling `window` of a `span`-frame layout.
    static func rulerMarks(window: ClosedRange<Int64>, span: Int64, step: Int64) -> [Int64] {
        let last = min(window.upperBound, span)
        let first = (window.lowerBound + step - 1) / step * step
        return first <= last ? Array(stride(from: first, through: last, by: Int(step))) : []
    }

    /// The scrolled content's width: `duration` frames at `scale` points a frame.
    static func contentWidth(duration: Int64, scale: Double) -> CGFloat { CGFloat(Double(max(0, duration)) * scale) }

    /// The frames a viewport `width` wide shows when scrolled `offset` points in (a partial frame at either end counts).
    static func visibleRange(offset: CGFloat, width: CGFloat, scale: Double) -> ClosedRange<Int64> {
        let s = max(scale, 1e-9)
        let lower = max(0, Int64((Double(offset) / s).rounded(.down)))
        return lower...max(lower, Int64((Double(offset + width) / s).rounded(.up)))
    }

    /// A clip `start..<end` (frames) is drawn when it reaches into `range`; the rest are culled.
    static func overlaps(start: Int64, end: Int64, _ range: ClosedRange<Int64>) -> Bool { start <= range.upperBound && end > range.lowerBound }

    /// Zooms `scale` (the zoom factor) by `factor`, clamped to `zoomRange`, keeping the playhead at the same screen x:
    /// `playheadX` is its x in the viewport (points past frame 0's), `offset` the scroll offset. Returns the new factor and
    /// offset (never before the start).
    static func zoom(scale: Double, by factor: Double, keeping playheadX: CGFloat, offset: CGFloat) -> (scale: Double, offset: CGFloat) {
        let next = min(zoomRange.upperBound, max(zoomRange.lowerBound, scale * factor))
        let k = CGFloat(next / max(scale, 1e-9))
        return (next, max(0, (playheadX + offset) * k - playheadX))
    }

    /// How far (ticks) a drag of `dragTicks` may move `clip`'s `edge`: the clip keeps at least one frame and never reaches
    /// before its media's start or past its end (`mediaStart` / `mediaDuration` from the snapshot; a null duration is
    /// unlimited, as stills, mattes and titles). Speed converts media to timeline time; a reversed clip uses the other end.
    static func trimDelta(edge: VideoEdge, dragTicks: Int64, clip: VideoJSON, frameTicks: Int64) -> Int64 {
        let duration = clip["duration"].int
        let speed = max(abs(clip["speed"] == .null ? 1 : clip["speed"].double), 1e-9)
        let reverse = clip["reverse"].flag
        let head = max(0, clip["sourceIn"].int - clip["mediaStart"].int)
        let tail: Int64? = clip["mediaDuration"] == .null ? nil : max(0, clip["mediaDuration"].int - clip["sourceOut"].int)
        func timeline(_ media: Int64) -> Int64 { Int64((Double(media) / speed).rounded(.down)) }
        switch edge {
        case .in:
            let handle: Int64? = reverse ? tail : head
            let lower = handle.map { -timeline($0) } ?? Int64.min
            return min(duration - frameTicks, max(lower, dragTicks))
        case .out:
            let handle: Int64? = reverse ? head : tail
            let lower = -(duration - frameTicks)
            let upper = max(lower, handle.map(timeline) ?? Int64.max)
            return min(upper, max(lower, dragTicks))
        }
    }

    /// A regular trim also stops at the neighbouring clips (`previousEnd`, `nextStart`, ticks); a ripple trim pushes them.
    static func trimRoom(edge: VideoEdge, clip: VideoJSON, previousEnd: Int64, nextStart: Int64?, ripple: Bool) -> ClosedRange<Int64> {
        if ripple { return Int64.min...Int64.max }
        switch edge {
        case .in: return min(0, previousEnd - clip["start"].int)...Int64.max
        case .out: return Int64.min...(nextStart.map { max(0, $0 - clip["end"].int) } ?? Int64.max)
        }
    }

    /// What is beside `clip` on its track (ticks): where the clip before it ends (0: none) and the one after it starts.
    static func neighbours(_ clip: VideoJSON, track: VideoJSON) -> (previousEnd: Int64, nextStart: Int64?) {
        let others = track["items"].array.filter { $0["clip"] != clip["clip"] }
        let previous = others.filter { $0["end"].int <= clip["start"].int }.map { $0["end"].int }.max() ?? 0
        let next = others.filter { $0["start"].int >= clip["end"].int }.map { $0["start"].int }.min()
        return (previous, next)
    }

    /// How far (ticks) `edge` goes when it is moved `by` ticks: within the clip's media, its last frame and its neighbours.
    static func trim(_ edge: VideoEdge, of clip: VideoJSON, on track: VideoJSON, by ticks: Int64, frameTicks: Int64, ripple: Bool) -> Int64 {
        let near = neighbours(clip, track: track)
        let room = trimRoom(edge: edge, clip: clip, previousEnd: near.previousEnd, nextStart: near.nextStart, ripple: ripple)
        return min(room.upperBound, max(room.lowerBound, trimDelta(edge: edge, dragTicks: ticks, clip: clip, frameTicks: frameTicks)))
    }

    /// The same for a command: `timeline.trim` moves the clips linked to `clip` (its sound) with it, by what each has room for,
    /// and records a step even when that is nothing. As the engine does while Linked Selection is on, which it is unless it was
    /// turned off (the snapshot doesn't say).
    static func trim(_ edge: VideoEdge, of clip: VideoJSON, in tracks: [VideoJSON], by ticks: Int64, frameTicks: Int64, ripple: Bool) -> Int64 {
        func holds(_ track: VideoJSON) -> Bool { track["items"].array.contains { $0["clip"] == clip["clip"] } }
        guard let own = tracks.first(where: holds) else { return 0 }
        var room = trim(edge, of: clip, on: own, by: ticks, frameTicks: frameTicks, ripple: ripple)
        guard clip["link"] != .null else { return room }
        for track in tracks {
            for item in track["items"].array where item["link"] == clip["link"] && item["clip"] != clip["clip"] {
                let its = trim(edge, of: item, on: track, by: room, frameTicks: frameTicks, ripple: ripple)
                if abs(its) < abs(room) { room = its }
            }
        }
        return room
    }

    /// The clip on `track` under `ticks` when that lies outside `clip` past its `edge` (before its start for `in`, from its
    /// end on for `out`): what a tap on the outer half of that edge's grip is on.
    static func clipBeside(_ clip: VideoJSON, edge: VideoEdge, at ticks: Int64, on track: VideoJSON) -> VideoJSON? {
        guard edge == .in ? ticks < clip["start"].int : ticks >= clip["end"].int else { return nil }
        return track["items"].array.first { $0["clip"] != clip["clip"] && $0["start"].int <= ticks && ticks < $0["end"].int }
    }

    /// `ticks`, or the nearest candidate within `within` of it.
    static func snap(ticks: Int64, to candidates: [Int64], within: Int64) -> Int64 {
        let near = candidates.filter { abs($0 - ticks) <= within }
        return near.min { abs($0 - ticks) < abs($1 - ticks) } ?? ticks
    }

    /// The frame at the viewport's leading edge when scrolled `offset` points in at `scale` points a frame, past `lead`
    /// points of room before frame 0: 0 while that room shows (or on an overscroll).
    static func leadingFrame(offset: CGFloat, scale: Double, lead: CGFloat) -> Int64 {
        offset <= lead ? 0 : Int64((Double(offset - lead) / max(scale, 1e-9)).rounded())
    }

    /// The scroll offset that puts frame `leading` at the viewport's leading edge (frame 0: no scroll), clamped to the
    /// last viewport of a `contentWidth`-wide content (0 when it is narrower than the `viewport`). A width change keeps the
    /// frame: the same frame at the new scale.
    static func offset(leading frame: Int64, scale: Double, lead: CGFloat, contentWidth: CGFloat, viewport: CGFloat) -> CGFloat {
        frame <= 0 ? 0 : max(0, min(contentWidth - viewport, lead + CGFloat(Double(frame) * scale)))
    }

    /// `points` on screen as ticks at `scale` points a frame.
    static func snapTicks(points: CGFloat, scale: Double, frameTicks: Int64) -> Int64 {
        Int64((Double(points) / max(scale, 1e-9) * Double(frameTicks)).rounded())
    }

    /// Where each clip of one row (`items`) shows: the snapshot's place, or the live trim / move (`edit`, on this row);
    /// with `ripple`, the clips after a trimmed one follow its end.
    static func shownSpans(_ items: [VideoJSON], edit: VideoTimelineEdit?, ripple: Bool) -> [(start: Int64, end: Int64)] {
        // Ripple: the edited clip's end, looked up once for the row.
        var editedEnd: Int64?
        if let edit, case .trim = edit.kind, ripple {
            #if DEBUG
            VideoTimelineProbe.rippleLookups += 1
            #endif
            editedEnd = items.first { $0["clip"].int == edit.clip }?["end"].int
        }
        return items.map { clip in
            let start = clip["start"].int, end = clip["end"].int
            guard let edit else { return (start, end) }
            let d = edit.delta
            if edit.clip == clip["clip"].int {
                switch edit.kind {
                case .move: return (start + d, end + d)
                case .trim(.in): return ripple ? (start, end - d) : (start + d, end)
                case .trim(.out): return (start, end + d)
                }
            }
            if case .trim(let edge) = edit.kind, let editedEnd, start >= editedEnd {
                let shift = edge == .out ? d : -d
                return (start + shift, end + shift)
            }
            return (start, end)
        }
    }

    /// Source ticks one waveform read may span: 5 minutes (the engine refuses more than 10 of source, whatever the speed).
    static let waveformSegmentSourceTicks: Int64 = 300 * 254_016_000_000
    /// A segment's width at its zoom bucket (points): 1536, read as up to 512 peaks (3 points each).
    static let waveformSegmentPoints = 1536.0

    /// The reads that cover `from..<to` (ticks) of a clip. The clip is cut into fixed segments from its start: at most 5
    /// minutes of source, and at most 1536 points at the zoom bucket (the clip's width in points down to a power of two),
    /// so a long clip gets a waveform and a zoomed-in one keeps about one peak per 3 points. A segment is read once per
    /// (clip, version, bucket, segment) and the culling window only slices it (`waveformBars`): a scroll reads nothing
    /// new until a segment comes into view.
    static func waveformRequests(clip: VideoJSON, fullWidth: CGFloat, version: String, from: Int64, to: Int64) -> [VideoWaveformRequest] {
        let start = clip["start"].int, duration = max(0, clip["end"].int - start)
        let lower = max(from, start), upper = min(to, start + duration)
        guard duration > 0, fullWidth >= 1, upper > lower else { return [] }
        let width = Int(fullWidth)
        let bucket = Double(1 << (Int.bitWidth - 1 - width.leadingZeroBitCount))
        let speed = max(1, abs(clip["speed"] == .null ? 1 : clip["speed"].double))
        let bySource = Double(waveformSegmentSourceTicks) / speed
        let byPoints = Double(duration) * waveformSegmentPoints / bucket
        let segment = max(1, Int64(min(bySource, byPoints, Double(duration))))
        let first = (lower - start) / segment, last = (upper - 1 - start) / segment
        return (first...last).map { k in
            let segmentStart = start + k * segment, length = min(segment, start + duration - segmentStart)
            let points = Double(length) * bucket / Double(duration)
            let bins = min(512, max(16, Int(points / 3)))
            return VideoWaveformRequest(clip: clip["clip"].int, start: segmentStart, duration: length, bins: bins, version: version)
        }
    }

    /// The bars that draw `from..<to` (ticks) from the segments read so far, in order: each peak at its own time, as a
    /// fraction of the window. Segments hold different peak counts (at least 16 each, whatever their length), so a short
    /// tail segment's peaks take its own share of the window, never a share by count.
    static func waveformBars(_ loaded: [(request: VideoWaveformRequest, peaks: [Double])], from: Int64, to: Int64) -> [VideoWaveformBar] {
        guard to > from else { return [] }
        let span = Double(to - from)
        return loaded.sorted { $0.request.start < $1.request.start }.flatMap { part -> [VideoWaveformBar] in
            let request = part.request, peaks = part.peaks, end = request.start + request.duration
            guard !peaks.isEmpty, request.duration > 0, to > request.start, from < end else { return [] }
            let step = Double(request.duration) / Double(peaks.count)
            let lower = max(0, Int((Double(max(from, request.start) - request.start) / step).rounded(.down)))
            let upper = min(peaks.count, Int((Double(min(to, end) - request.start) / step).rounded(.up)))
            guard upper > lower else { return [] }
            let offset = Double(request.start - from)
            return (lower..<upper).map { index in
                let a = offset + Double(index) * step
                return VideoWaveformBar(start: max(0, a / span), end: min(1, (a + step) / span), peak: peaks[index])
            }
        }
    }
}

/// One peak placed in a waveform's window: `start..<end` as fractions of its width.
struct VideoWaveformBar: Equatable {
    let start: Double
    let end: Double
    let peak: Double
}

#if DEBUG
/// Test probes for the timeline's per-frame work (B8): how often the track rows and the toolbar are built, and how often
/// the ripple preview looks up an edited clip's end.
enum VideoTimelineProbe {
    nonisolated(unsafe) static var rowBuilds = 0
    nonisolated(unsafe) static var toolbarBuilds = 0
    nonisolated(unsafe) static var rippleLookups = 0
}
#endif

/// One read of a clip's peaks (host op `clipWaveform`): `duration` ticks from `start`, in `bins` peaks, at a project
/// `version`.
struct VideoWaveformRequest: Hashable {
    let clip: Int64
    let start: Int64
    let duration: Int64
    let bins: Int
    let version: String
}

/// Clip peaks kept across culling: a tile that scrolls out and back, or a window that moves, reads nothing again. Only
/// the latest version's peaks are kept.
@MainActor
final class VideoWaveformCache {
    private let fetch: @MainActor (VideoWaveformRequest) async throws -> [Double]
    private var entries: [VideoWaveformRequest: Task<[Double]?, Never>] = [:]
    private var version: String?
    /// Reads sent to the engine (a test probe).
    private(set) var fetches = 0
    init(fetch: @escaping @MainActor (VideoWaveformRequest) async throws -> [Double]) { self.fetch = fetch }

    func peaks(_ request: VideoWaveformRequest) async -> [Double] {
        if request.version != version { entries = [:]; version = request.version }
        if let entry = entries[request] { return await entry.value ?? [] }
        fetches += 1
        let fetch = self.fetch
        let task = Task { @MainActor in try? await fetch(request) }
        entries[request] = task
        let peaks = await task.value
        // A failed read (the engine busy, the clip gone) is not kept: the next ask reads again.
        if peaks == nil, entries[request] == task { entries[request] = nil }
        return peaks ?? []
    }
}

/// Ruler label widths, measured once per label shape (digits as 0: one per step kind and length) and locale, never per
/// redraw (V2 parked item).
@MainActor
final class VideoRulerLabelWidths {
    private let measure: (String) -> CGFloat
    private var cache: [String: CGFloat] = [:]
    init(measure: @escaping (String) -> CGFloat) { self.measure = measure }

    func width(_ text: String, locale: String) -> CGFloat {
        let shape = String(text.map { $0.isNumber ? "0" : $0 })
        let key = locale + "|" + shape
        if let cached = cache[key] { return cached }
        let width = measure(shape)
        cache[key] = width
        return width
    }

    /// The timeline's: the micro role with monospaced digits, keyed by the locale and the text size.
    static let shared = VideoRulerLabelWidths { text in
        let font = SenkoType.micro.uiFont(monospacedDigits: true)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
    static func width(_ text: String) -> CGFloat {
        shared.width(text, locale: "\(Locale.current.identifier)@\(UIFont.preferredFont(forTextStyle: .caption2).pointSize)")
    }
}

/// What each track offers: the empty timeline's slot, or the "+" after its last clip.
private enum VideoTimelineAdd { case slot, end }

/// A trim or move in progress (or sent and held until the engine answers): drawn locally, written once on release.
struct VideoTimelineEdit: Equatable {
    enum Kind: Equatable { case trim(VideoEdge), move }
    let clip: Int64
    let track: Int64
    let kind: Kind
    var delta: Int64
    /// The snapshot it was started on: a newer one cancels it (nothing is written).
    let revision: VideoJSON
    var held = false
}

/// The live scroll offset, kept out of the view's state so scrolling only redraws when the culling window moves.
@MainActor
private final class VideoTimelineScroll {
    var offset: CGFloat = 0
    /// A finger is on the scroll view, or its fling is still running: only then does a scroll-offset change move the
    /// model's leading frame. A width change re-lays the content (and the scroll view may clamp its offset) before the
    /// restore runs; those offsets are not the user's and must not overwrite the frame being restored.
    var userDriven = false
}

/// The sequence timeline (V3): its toolbar (`VideoTimelineToolbar`: "+ Media", the clip actions in wide, ripple and
/// zoom), then the tracks. It scrolls the whole sequence (clips outside the view are culled), zooms around the playhead
/// (buttons, the wide slider and pinch, 0.25…16× of the fitted width), scrubs from the ruler and the playhead's ember
/// head, trims the selected clip from its ember grips (ripple when the toolbar's toggle is on), moves a clip held for
/// 0.35 s, and shows each video track's transitions as chips ("+" at the selected clip's cuts). Each gesture draws
/// locally and sends one command on release. Each empty track offers an "Add media" slot at frame 0;
/// populated tracks offer a "+" after their last clip.
struct VideoTimeline: View {
    let model: VideosModel
    /// Wide: the toolbar shows the zoom slider.
    var wide = false
    /// The toolbar carries the selected clip's Split, Duplicate and Delete (wide and landscape, which show no context bar).
    var clipActions = false
    /// A form is open (iPad's form sheet leaves the timeline in view): the ruler and the playhead head still scrub; clip
    /// selection, trim, move and the transition chips wait until it closes.
    var editsLocked = false
    /// Opens Media (the toolbar's "+ Media", the empty slot, and after the "+" tile moved the playhead to the end).
    var addMedia: () -> Void = {}
    /// A toolbar clip action, for the selected clip.
    var chooseClipAction: (VideoContextAction) -> Void = { _ in }
    /// The timeline panel: the tracks scroll up and down under the toolbar, which stays put (fills the height given). Off
    /// where the whole column scrolls (tabletop's flat half, the large-text column): the toolbar scrolls with it there.
    var scrollsTracks = false
    /// Clip selection, trim, move and the transition chips wait: a form is open, or Ask Senko holds the editor (the ruler
    /// and the playhead head still scrub; the model parks the playhead until Ask lets go).
    private var clipsLocked: Bool { editsLocked || model.askHolding }
    @State private var scrubFrame: Int64?
    /// True while the ruler drag is live; SwiftUI resets it even when the drag is cancelled
    /// (the scroll view or a system gesture takes over), when `onEnded` never runs.
    @GestureState private var scrubbing = false
    @GestureState private var headLive = false
    @GestureState private var trimLive = false
    @State private var headStart: Int64?
    /// The zoom factor and the leading frame live on the model (`timelineZoom`, `timelineLeadingFrame`), so a layout
    /// change that rebuilds or moves this view keeps them.
    private var zoom: Double { model.timelineZoom }
    @State private var viewportWidth: CGFloat = 300
    @State private var pinchBase: (zoom: Double, offset: CGFloat)?
    @State private var position = ScrollPosition(edge: .leading)
    @State private var scroll = VideoTimelineScroll()
    /// Which half-viewport the scroll offset is in: the culling window moves (and the rows redraw) only when it changes.
    @State private var chunk = 0
    @State private var edit: VideoTimelineEdit?
    @State private var snapTarget: Int64?
    // Track headers, rows and the ruler grow with Dynamic Type so labels stay whole.
    @ScaledMetric(relativeTo: .caption) private var scaledHeader: CGFloat = 56
    @ScaledMetric(relativeTo: .caption) private var scaledRuler: CGFloat = 28
    @ScaledMetric(relativeTo: .caption) private var scaledRow: CGFloat = 52
    @Environment(\.displayScale) private var displayScale
    private var headerWidth: CGFloat { min(scaledHeader, 132) }
    private var rulerHeight: CGFloat { min(scaledRuler, 64) }
    private var rowHeight: CGFloat { min(scaledRow, 96) }
    /// Room before frame 0 and after the end: at frame 0 the 44 pt playhead head and the first clip's 48 pt In grip keep
    /// their whole hit region inside the scroll view (as Android's 24 dp); after the end, the last Out grip's 24 points
    /// and the "+" tile's 44 pt hit region (26–70 past the end, `addEndHit`) with 2 to spare.
    private let lead = Self.lead
    private let tail = Self.tail
    static let lead: CGFloat = 24
    static let tail: CGFloat = addEndOffset + addEndTarget + 2
    /// A trim grip's hit region reaches this far either side of its clip's edge (its 48-point column).
    static let gripReach: CGFloat = 24
    /// The add-transition "+" capsule's touch target (the capsule is 24 wide, centred in it). It lies over the next clip,
    /// so it is no wider than what is drawn and a little slop: a full 44 points took most of a short clip's taps.
    static let addTransitionTarget: CGFloat = 32
    /// A touch on a grip that moved less than this far is a tap.
    static let tapSlop: CGFloat = 8
    /// The coordinate space of one track's row: a grip reads where it was touched in it.
    static let rowSpace = "videos.timeline.row"
    /// The "+" tile's touch target (its drawn tile is 30 wide, centred in it).
    static let addEndTarget: CGFloat = 44
    /// The "+" tile's 44-point hit region starts this far past the first video track's last clip: 2 points past the
    /// selected clip's Out grip (`gripReach`), so the grip never covers any of the tile, and the grip stays as it is.
    /// With `tail`, the whole region lies inside the content when that clip ends the sequence. Android: ADD_END_OFFSET.
    static let addEndOffset: CGFloat = gripReach + 2
    /// The "+" tile's hit region, from a clip ending at `edge` (points).
    static func addEndHit(edge: CGFloat) -> ClosedRange<CGFloat> { (edge + addEndOffset)...(edge + addEndOffset + addEndTarget) }
    /// The Out grip's hit region on a clip ending at `edge`.
    static func outGripHit(edge: CGFloat) -> ClosedRange<CGFloat> { (edge - gripReach)...(edge + gripReach) }
    /// Above the ruler, so the playhead head's 44-point hit region fits inside the scrolled content.
    private let top: CGFloat = 6
    private var duration: Int64 { max(1, model.snapshot["sequence"]["durationFrames"].int) }
    /// The frames laid out: `duration`, or ten seconds while the sequence is empty (`VideoTimelineMath.layoutSpan`).
    private var span: Int64 { VideoTimelineMath.layoutSpan(durationFrames: model.snapshot["sequence"]["durationFrames"].int, fps: fps) }
    private var fps: Int64 { Self.fps(model.snapshot["sequence"]) }
    private var tpf: Int64 { max(1, model.ticksPerFrame) }
    /// The scrolling part's width (the headers stay fixed).
    private var trackViewport: CGFloat { max(1, viewportWidth - headerWidth) }
    /// Points a frame: the whole sequence fits at zoom 1.
    private var scale: Double { scale(viewport: trackViewport) }
    private func scale(viewport: CGFloat) -> Double { VideoTimelineMath.scale(viewport: viewport, lead: lead, tail: tail, duration: span, zoom: zoom) }
    private var contentWidth: CGFloat { lead + VideoTimelineMath.contentWidth(duration: span, scale: scale) + tail }
    private func x(_ frame: Int64) -> CGFloat { lead + CGFloat(Double(frame) * scale) }
    private func x(ticks: Int64) -> CGFloat { lead + CGFloat(Double(ticks) / Double(tpf) * scale) }
    private var chunkWidth: CGFloat { max(1, trackViewport / 2) }
    /// The frames drawn: the viewport and a viewport either side, in half-viewport steps.
    private var window: ClosedRange<Int64> {
        VideoTimelineMath.visibleRange(offset: CGFloat(chunk - 2) * chunkWidth - lead, width: trackViewport * 3, scale: scale)
    }
    private var playhead: Int64 { scrubFrame ?? model.frame }
    private var videoTrackIDs: Set<Int64> { Set(model.snapshot["sequence"]["video"].array.map { $0["id"].int }) }

    var body: some View {
        // Read once for the whole timeline (the snapshot's selection): rows and tiles take it as a value (B8).
        let selected = model.selectedClip["clip"]
        VStack(alignment: .leading, spacing: scrollsTracks ? 0 : 8) {
            // The timecode and the playback status live in the viewer panel's bar (VideoViewerBar).
            VideoTimelineToolbar(model: model, wide: wide, clipActions: clipActions, locked: clipsLocked, addMedia: addMedia,
                                 choose: chooseClipAction, zoomBy: { zoom(by: $0) })
            // Time runs left to right in every language: the ruler, rows, trims and playhead are a left-to-right island
            // (their offsets and drags are physical); the toolbar above mirrors.
            if scrollsTracks {
                ScrollView(.vertical) { trackArea(selected: selected).keepsLeftToRight().padding(.vertical, 8) }
            } else {
                trackArea(selected: selected).keepsLeftToRight()
            }
        }.frame(maxHeight: scrollsTracks ? .infinity : nil, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
            .disabled((model.busy && !model.askHolding) || model.recordingSince != nil)
            .onChange(of: model.snapshot["revision"]) { _, revision in
                // The engine answered (the held edit is now the snapshot's), or something else changed the sequence
                // under a live gesture: drop it without writing.
                if let edit, edit.held || edit.revision != revision { self.edit = nil; snapTarget = nil }
            }
            // The playhead and playback are read in a leaf (VideoTimelineLeaf), never in this body: a frame tick redraws
            // the playhead, not the rows (B8).
            .background {
                VideoTimelineLeaf {
                    Color.clear
                        .onChange(of: model.isPlaying) { _, playing in if playing, edit?.held == false { edit = nil; snapTarget = nil } }
                        .onChange(of: model.frame) { _, _ in followPlayhead() }
                }
            }
            .onChange(of: trimLive) { _, live in if !live, edit?.held == false { edit = nil; snapTarget = nil } }
            .onChange(of: headLive) { _, live in
                // A cancelled head drag: commit where the playhead was dragged to (a no-op after onEnded).
                guard !live, let frame = scrubFrame else { return }
                model.endScrub(at: frame); scrubFrame = nil; headStart = nil
            }
            .onChange(of: trackViewport) { _, _ in
                // A rotation, Split View, unfold or layout change rescales the frames: scroll back to the model's leading
                // frame at the new scale (the zoom factor is relative to the width, so it stays), and move the culling
                // window. The frame is not written back: a clamp at this width must not lose it for the next one.
                scrollTo(offset(leading: model.timelineLeadingFrame), note: false)
            }
            // A new arrangement (or a project reopened in it) starts where the model's timeline was. The viewport may not be
            // measured yet, so this doesn't write the leading frame back (the width's onChange restores it again).
            .onAppear { scrollTo(offset(leading: model.timelineLeadingFrame), note: false) }
            // The zoom keys moved the zoom and the leading frame on the model: show them.
            .onChange(of: model.timelineScrollRequest) { _, _ in scrollTo(offset(leading: model.timelineLeadingFrame), note: false) }
            .task(id: edit?.held == true ? edit?.revision : nil) {
                // A sent edit that never produced a revision (refused): stop drawing it.
                guard edit?.held == true else { return }
                try? await Task.sleep(for: .seconds(3))
                if edit?.held == true { edit = nil }
            }
            .senkoHaptic(.lightTap, trigger: snapTarget) { old, new in new != nil && new != old }
    }
    // MARK: Zoom and scrolling

    /// The playhead's x in the viewport (past frame 0's), or the viewport's middle when it is out of view.
    private func zoomAnchor(offset: CGFloat) -> CGFloat {
        let screen = x(playhead) - offset
        return (0...trackViewport).contains(screen) ? screen - lead : trackViewport / 2 - lead
    }
    private func zoom(by factor: Double) {
        let offset = scroll.offset
        let next = VideoTimelineMath.zoom(scale: zoom, by: factor, keeping: zoomAnchor(offset: offset), offset: offset)
        model.setTimelineZoom(next.scale, keepingFrameAt: anchorFrame(offset: offset))
        scrollTo(next.offset)
    }
    /// The frame a zoom keeps in place: the playhead when it is in view, else the viewport's middle frame.
    private func anchorFrame(offset: CGFloat) -> Int64 {
        let screen = x(playhead) - offset
        if (0...trackViewport).contains(screen) { return playhead }
        return max(0, Int64((Double(offset + trackViewport / 2 - lead) / max(scale, 1e-9)).rounded()))
    }
    /// The frame at the viewport's leading edge for scroll `offset`, and back (VideoTimelineMath).
    private func leadingFrame(_ offset: CGFloat) -> Int64 { VideoTimelineMath.leadingFrame(offset: offset, scale: scale, lead: lead) }
    private func offset(leading frame: Int64) -> CGFloat {
        VideoTimelineMath.offset(leading: frame, scale: scale, lead: lead, contentWidth: contentWidth, viewport: trackViewport)
    }
    private func scrollTo(_ offset: CGFloat, note: Bool = true) {
        scroll.offset = offset
        chunk = Int(offset / chunkWidth)
        position.scrollTo(x: offset)
        if note { noteLeadingFrame(offset) }
    }
    private func noteLeadingFrame(_ offset: CGFloat) {
        let frame = leadingFrame(offset)
        if frame != model.timelineLeadingFrame { model.timelineLeadingFrame = frame }
    }
    /// While playing (or after a step), the view pages along so the playhead stays in sight.
    private func followPlayhead() {
        guard scrubFrame == nil, edit == nil, pinchBase == nil else { return }
        let screen = x(playhead) - scroll.offset
        if screen < 0 || screen > trackViewport - 16 { scrollTo(max(0, min(contentWidth - trackViewport, x(playhead) - trackViewport / 4))) }
    }
    private var pinch: some Gesture {
        MagnifyGesture().onChanged { value in
            let base = pinchBase ?? (zoom, scroll.offset)
            if pinchBase == nil { pinchBase = base }
            let next = VideoTimelineMath.zoom(scale: base.zoom, by: value.magnification,
                                              keeping: zoomAnchorAt(zoom: base.zoom, offset: base.offset), offset: base.offset)
            model.setTimelineZoom(next.scale, keepingFrameAt: anchorFrame(offset: scroll.offset))
            scrollTo(next.offset)
        }.onEnded { _ in pinchBase = nil }
    }
    private func zoomAnchorAt(zoom base: Double, offset: CGFloat) -> CGFloat {
        let px = lead + CGFloat(Double(playhead) * scale / zoom * base)
        let screen = px - offset
        return (0...trackViewport).contains(screen) ? screen - lead : trackViewport / 2 - lead
    }

    // MARK: Tracks

    /// What each clip tile draws, by clip id: read once per build from the project's item types (B8).
    private func clipContents() -> [Int64: VideoClipContent] {
        let types = Dictionary(model.media.map { ($0["item"].int, $0["type"].text) }, uniquingKeysWith: { a, _ in a })
        let videoCount = model.snapshot["sequence"]["video"].array.count
        var out: [Int64: VideoClipContent] = [:]
        for (index, track) in model.tracks.enumerated() {
            for clip in track["items"].array {
                out[clip["clip"].int] = VideoClipContent.of(clip, audioTrack: index >= videoCount, itemType: types[clip["item"].int])
            }
        }
        return out
    }

    private func trackArea(selected: VideoJSON) -> some View {
        let contents = clipContents()
        let videoCount = model.snapshot["sequence"]["video"].array.count
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.frame(height: rulerHeight + top)
                ForEach(Array(model.tracks.enumerated()), id: \.offset) { index, track in
                    let audio = index >= videoCount
                    // A video track holding only titles shows the text glyph.
                    let items = track["items"].array
                    let titles = !audio && !items.isEmpty && items.allSatisfy { contents[$0["clip"].int] == .title }
                    let kind: VideoClipContent = audio ? .audio : titles ? .title : .video
                    HStack(spacing: SenkoSpace.s4) {
                        Image(systemName: kind.symbol).senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.secondary)
                        // V1, V2, A1: the engine's names ("Video 1") stay for VoiceOver.
                        Text(verbatim: audio ? "A\(index - videoCount + 1)" : "V\(index + 1)")
                            .senkoType(.caption, emphasis: true).monospacedDigit().foregroundStyle(SenkoColor.ink).lineLimit(1).senkoFit(.moderate)
                    }.frame(width: headerWidth - 8, height: rowHeight, alignment: .leading)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: track["name"].text))
                }
            }.frame(width: headerWidth, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    ZStack(alignment: .topLeading) {
                        VideoTimelineLeaf { readyBand }; ruler
                        // The in and out points (I / O), over the ruler.
                        VideoInOutMarks(marks: model.inOutFrames, height: rulerHeight, x: { x($0) }, timecode: { timecode($0) })
                    }
                    ForEach(Array(model.tracks.enumerated()), id: \.offset) { _, track in
                        trackRow(track, selected: selected, contents: contents, add: track["items"].array.isEmpty ? .slot : .end)
                    }
                }.padding(.top, top)
                    .frame(width: contentWidth, alignment: .leading)
                    .overlay(alignment: .topLeading) { VideoTimelineLeaf { playheadLine } }
                    .overlay(alignment: .topLeading) { VideoTimelineLeaf { playheadHead } }
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, offset in
                scroll.offset = offset
                let next = Int(max(0, offset) / chunkWidth)
                if next != chunk { chunk = next }
                if scroll.userDriven { noteLeadingFrame(offset) }
            }
            .onScrollPhaseChange { _, phase in
                scroll.userDriven = phase == .tracking || phase == .interacting || phase == .decelerating
            }
            .simultaneousGesture(pinch)
        }
    }
    /// The 2-point ember line through the tracks (never takes touches).
    private var playheadLine: some View {
        Rectangle().fill(SenkoColor.ember).frame(width: 2).frame(maxHeight: .infinity)
            .padding(.top, top + rulerHeight)
            .offset(x: x(playhead) - 1)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    /// The playhead's ember head (14 × 18 at the ruler's foot, a 44-point hit region): drag it to scrub. VoiceOver adjusts
    /// it a frame at a time, through the same path as the frame buttons (a title being typed ends first).
    private var playheadHead: some View {
        // style: exception (Document and canvas content: the playhead's head on the timeline, a 3/7 tab shape)
        UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 7, bottomTrailingRadius: 7, topTrailingRadius: 3)
            .fill(SenkoColor.ember).frame(width: 14, height: 18)
            .frame(width: 44, height: rulerHeight + top + 6, alignment: .bottom)
            .padding(.bottom, 6)
            .frame(width: 44, height: max(44, rulerHeight + top + 6), alignment: .top)
            .contentShape(Rectangle())
            .offset(x: x(playhead) - 22)
            .gesture(DragGesture(minimumDistance: 0).updating($headLive) { _, state, _ in state = true }.onChanged { value in
                let start = headStart ?? model.frame
                if headStart == nil { headStart = start }
                let frame = min(duration - 1, max(0, start + Int64((Double(value.translation.width) / scale).rounded())))
                if frame != scrubFrame { scrubFrame = frame; model.scrub(to: frame) }
            }.onEnded { _ in
                if let frame = scrubFrame { model.endScrub(at: frame) }
                scrubFrame = nil; headStart = nil
            })
            .accessibilityElement()
            .accessibilityLabel("Playhead")
            .accessibilityValue("Frame \(model.frame) of \(model.snapshot["sequence"]["durationFrames"].int)")
            .accessibilityHint("Swipe up or down to move one frame.")
            .accessibilityAdjustableAction { direction in model.stepFrame(direction == .increment ? 1 : -1) }
            .accessibilityIdentifier("videos.timeline.playhead")
    }

    /// One track's row. It takes the selection as a value and never reads the playhead (B8). `add`: each
    /// track's slot or "+" tile.
    private func trackRow(_ track: VideoJSON, selected: VideoJSON, contents: [Int64: VideoClipContent], add: VideoTimelineAdd?) -> some View {
        let window = self.window
        let lower = window.lowerBound * tpf, upper = (window.upperBound + 1) * tpf
        #if DEBUG
        VideoTimelineProbe.rowBuilds += 1
        #endif
        let clips = track["items"].array
        let spans = VideoTimelineMath.shownSpans(clips, edit: edit?.track == track["id"].int ? edit : nil, ripple: model.timelineRipple)
        let items = zip(clips, spans).map { (clip: $0, at: $1) }.filter { $0.at.start < upper && $0.at.end > lower }
        let video = videoTrackIDs.contains(track["id"].int)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: SenkoRadius.sm).fill(SenkoColor.surface).frame(width: max(1, x(span) - lead)).offset(x: lead)
            ForEach(items, id: \.clip["clip"].int) { item in
                clipView(item.clip, track: track, at: item.at, window: lower..<upper, selected: item.clip["clip"] == selected,
                         content: contents[item.clip["clip"].int] ?? (video ? .video : .audio))
                    .zIndex(edit?.clip == item.clip["clip"].int ? 2 : 0)
            }
            if video { transitionChips(track, window: lower..<upper) }
            if let clip = items.first(where: { $0.clip["clip"] == selected }), !clipsLocked {
                trimGrips(clip.clip, track: track, at: clip.at, window: lower..<upper)
                if video, edit == nil { addTransitionChips(clip.clip, track: track) }
            }
            switch add {
            case .slot: addSlot(track: track)
            case .end:
                // After the last clip where it is drawn now (a live trim or move carries it along).
                if let end = spans.map(\.end).max(), (lower...upper).contains(end) { addEndTile(after: end, track: track) }
            case nil: EmptyView()
            }
        }.frame(width: contentWidth, height: rowHeight, alignment: .leading)
            .coordinateSpace(.named(Self.rowSpace))
    }

    // MARK: Add media

    /// The empty timeline's dashed ember slot from frame 0 (at most 320 wide, inset 5 in its lane): "Add media", and where
    /// it comes from when the lane is tall enough. It opens Media, as the toolbar's "+ Media".
    private func addSlot(track: VideoJSON) -> some View {
        let shape = RoundedRectangle(cornerRadius: SenkoRadius.sm)
        return Button { model.addMediaAtEnd(track: track["id"].int, then: addMedia) } label: {
            HStack(spacing: SenkoSpace.s8) {
                Image(systemName: "plus").senkoIcon(SenkoIconSize.inline, weight: .semibold).accessibilityHidden(true)
                ViewThatFits {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Add media").senkoType(.caption, emphasis: true)
                        Text("Photos, Files or a recording").senkoType(.micro).foregroundStyle(SenkoColor.secondary)
                    }.lineLimit(1).fixedSize()
                    Text("Add media").senkoType(.caption, emphasis: true).lineLimit(1)
                }
            }
            .foregroundStyle(SenkoColor.ember)
            .padding(.horizontal, SenkoSpace.s12)
            .frame(width: min(320, max(44, trackViewport - lead - tail)), height: max(1, rowHeight - 10), alignment: .leading)
            .background(SenkoColor.ember.opacity(SenkoOpacity.bannerTint), in: shape)
            .overlay {
                // style: exception (Document and canvas content: the empty lane's dashed 1.5 slot on the timeline)
                shape.strokeBorder(SenkoColor.ember, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            }
            // The whole lane height takes touches.
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: lead)
        .disabled(clipsLocked || track["locked"].flag)
        .accessibilityLabel("Add media")
        .accessibilityValue(Text(verbatim: track["name"].text))
        .accessibilityHint("Photos, Files or a recording")
        .help("Add media")
        .accessibilityIdentifier(track["id"] == model.snapshot["sequence"]["video"].array.first?["id"] ? "videos.timeline.addSlot" : "videos.timeline.addSlot.\(track["id"].int)")
    }

    /// The dashed 30-point "+" 33 points after the track's last clip (`end`, ticks), in a 44-point target
    /// that starts past a selected last clip's Out grip (`addEndHit`, `outGripHit`): the grip keeps its 24 points past
    /// the edge and the whole target stays tappable. The playhead goes to the track's end, and Media opens once it is
    /// there (a refused move opens nothing).
    private func addEndTile(after end: Int64, track: VideoJSON) -> some View {
        Button {
            model.addMediaAtEnd(track: track["id"].int, then: addMedia)
        } label: {
            Image(systemName: "plus").senkoIcon(SenkoIconSize.small, weight: .bold).foregroundStyle(SenkoColor.secondary)
                .frame(width: 30, height: max(1, rowHeight - 10))
                .overlay {
                    // style: exception (Document and canvas content: the dashed tile after a track's last clip, radius 7 as the clips)
                    RoundedRectangle(cornerRadius: 7).strokeBorder(SenkoColor.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                .frame(width: Self.addEndTarget, height: rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: x(ticks: end) + Self.addEndOffset)
        .zIndex(3)
        .disabled(clipsLocked || track["locked"].flag)
        .accessibilityLabel("Add media at the end")
        .accessibilityValue(Text(verbatim: track["name"].text))
        .help("Add media at the end")
        .accessibilityIdentifier(track["id"] == model.snapshot["sequence"]["video"].array.first?["id"] ? "videos.timeline.addEnd" : "videos.timeline.addEnd.\(track["id"].int)")
    }

    /// The sequence frame's aspect (width / height): each filmstrip tile's.
    private var frameAspect: Double {
        let settings = model.snapshot["sequence"]["settings"]
        return settings["height"].int > 0 ? Double(settings["width"].int) / Double(settings["height"].int) : 16.0 / 9
    }

    private func clipView(_ clip: VideoJSON, track: VideoJSON, at: (start: Int64, end: Int64), window: Range<Int64>, selected: Bool,
                          content: VideoClipContent) -> some View {
        let id = clip["clip"].int
        let drawStart = max(at.start, window.lowerBound), drawEnd = min(at.end, window.upperBound)
        let moving = edit?.clip == id && edit?.kind == .move
        // Its long-press menu is open: an ember outline says which clip the menu acts on (nothing is selected).
        let menuTarget = model.clipMenu == VideoClipMenuTarget(clip: id, preview: false)
        // Inset 4 points in its lane, radius 7 (the boards).
        // style: exception (Document and canvas content: a clip on the timeline, radius 7 as the boards)
        let shape = RoundedRectangle(cornerRadius: 7)
        let outlined = selected || moving || menuTarget
        // Not a Button: a button's own gesture kept the hold-and-drag recognizer below from ever starting.
        let select = {
            // A title being typed ends first (its text is sent), as before any other timeline action.
            if !clipsLocked { model.selectFromTimeline(clip["clip"]) }
        }
        // From the snapshot's place, so a live trim or move stretches the tiles and peaks rather than reading them again.
        let shownStart = max(clip["start"].int, window.lowerBound), shownEnd = max(shownStart, min(clip["end"].int, window.upperBound))
        let fullWidth = x(ticks: clip["end"].int) - x(ticks: clip["start"].int)
        return ZStack(alignment: .topLeading) {
            switch content {
            case .video:
                VideoGatedFilmstrip(model: model, clip: clip,
                                    request: VideoTimelineMath.filmstripRequest(clip: clip, fullWidth: fullWidth, rowHeight: rowHeight, aspect: frameAspect,
                                                                                from: shownStart, to: shownEnd, displayScale: displayScale),
                                    from: shownStart, to: shownEnd)
            case .title:
                VideoClipColors.title
            case .audio:
                VideoClipColors.audio
                VideoClipWaveform(cache: model.waveforms, from: shownStart, to: shownEnd, color: VideoClipColors.waveform,
                                  requests: VideoTimelineMath.waveformRequests(clip: clip, fullWidth: fullWidth, version: model.snapshot["version"].text,
                                                                               from: shownStart, to: shownEnd))
                    .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 3)
            }
            // The name on a paper scrim at top leading.
            Text(clip.mediaName).lineLimit(1)
                // style: exception (Document and canvas content: the clip's name on the clip, heavier while selected)
                .font(.caption2.weight(selected ? .semibold : .medium)).foregroundStyle(SenkoColor.ink)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(VideoClipColors.scrim, in: RoundedRectangle(cornerRadius: SenkoRadius.xs))
                .padding(4)
        }
            .frame(width: max(12, x(ticks: drawEnd) - x(ticks: drawStart) - 2), height: max(1, rowHeight - 8), alignment: .topLeading)
            .clipShape(shape)
            .overlay { shape.strokeBorder(outlined ? SenkoColor.ember : SenkoColor.line, lineWidth: outlined ? SenkoBorder.strong : SenkoBorder.hairline) }
            // The whole lane height takes touches (44 points and more).
            .frame(height: rowHeight)
            .contentShape(Rectangle())
            .onTapGesture(perform: select)
            // style: exception (Document and canvas content: a moving clip's lift over the timeline)
            .shadow(color: .black.opacity(moving ? 0.25 : 0), radius: 6, y: 2)
            // Before the offset, so the popover points at the tile where it is drawn.
            .videoClipMenu(model, target: VideoClipMenuTarget(clip: id, preview: false))
            .offset(x: x(ticks: drawStart) + 1)
            .disabled(clipsLocked)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, select)
            .videoClipMenuActions(model, ref: clipsLocked ? nil : VideoClipRef(clip: id, track: track["id"].int, start: clip["start"].int, end: clip["end"].int))
            .accessibilityLabel("\(clip.mediaName), starts \(timecode(clip["startFrame"].int)), \(AppLocalized("\(clip["durationFrames"].int) frames"))")
            .accessibilityHint("Hold, then drag to move the clip.")
            .accessibilityIdentifier("videos.timeline.clip.\(id)")
            // Hold 0.35 s, then drag: a UIKit long press, which fails as soon as the finger moves first, so a pan on a clip
            // still scrolls the timeline (SwiftUI's sequenced long press held the scroll view's pan). Lifted in place
            // (under 8 points), the hold opens the clip's menu instead.
            .gesture(VideoHoldDrag(moved: { dx in moveChanged(clip, track: track, dx: dx) }, ended: { end, _ in
                switch end {
                case .moved: moveEnded(clip, track: track)
                case .held: cancelLiveEdit(); if !clipsLocked { model.openClipMenu(id, preview: false) }
                case .cancelled: cancelLiveEdit()
                }
            }))
    }

    // MARK: Trim and move

    /// Every other clip's edges and the playhead (ticks): what a dragged edge snaps to.
    private func snapCandidates(excluding clip: Int64) -> [Int64] {
        var out = [model.snapshot["sequence"]["playhead"].int]
        for track in model.tracks {
            for item in track["items"].array where item["clip"].int != clip { out += [item["start"].int, item["end"].int] }
        }
        return out
    }
    private var snapWithin: Int64 { VideoTimelineMath.snapTicks(points: VideoTimelineMath.snapPoints, scale: scale, frameTicks: tpf) }
    private func dragTicks(_ dx: CGFloat) -> Int64 { Int64((Double(dx) / scale).rounded()) * tpf }

    private func trimGrips(_ clip: VideoJSON, track: VideoJSON, at: (start: Int64, end: Int64), window: Range<Int64>) -> some View {
        ForEach([VideoEdge.in, .out], id: \.self) { edge in
            let ticks = edge == .in ? at.start : at.end
            if window.contains(ticks) || ticks == window.upperBound { trimGrip(clip, track: track, edge: edge, x: x(ticks: ticks)) }
        }
    }
    /// A 12-point ember grip inside the clip at `edge`, with a 48-point hit region centred on the edge.
    private func trimGrip(_ clip: VideoJSON, track: VideoJSON, edge: VideoEdge, x: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: SenkoRadius.xs).fill(SenkoColor.ember).frame(width: 12, height: rowHeight - 6)
            .overlay { Capsule().fill(SenkoColor.paper).frame(width: 2, height: min(18, rowHeight / 3)) }
            .offset(x: edge == .in ? 7 : -7)
            .frame(width: Self.gripReach * 2, height: rowHeight)
            .contentShape(Rectangle())
            .offset(x: x - Self.gripReach)
            // Above the chips: the whole 48-point column trims (a transition chip under it is reached from its sides,
            // or with the clip deselected; "+" sits outside the column).
            .zIndex(5)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.rowSpace)).updating($trimLive) { _, state, _ in state = true }
                .onChanged { value in trimChanged(clip, track: track, edge: edge, dx: value.translation.width) }
                .onEnded { value in
                    // A touch that never moved and trimmed nothing is a tap: on the column's outer half it is on the
                    // clip beside this one, which it selects (the column covers that clip's first 24 points).
                    let tap = abs(value.translation.width) < Self.tapSlop && abs(value.translation.height) < Self.tapSlop && (edit?.delta ?? 0) == 0
                    trimEnded(clip, edge: edge)
                    if tap { gripTapped(clip, track: track, edge: edge, x: value.startLocation.x) }
                })
            .accessibilityElement()
            .accessibilityLabel(edge == .in ? Text("Trim start") : Text("Trim end"))
            .accessibilityHint("Drag to trim. Swipe up or down to trim one frame.")
            .accessibilityAdjustableAction { direction in
                // One frame later (increment) or earlier, one command, within the clip's limits.
                let delta = VideoTimelineMath.trim(edge, of: clip, in: model.tracks, by: (direction == .increment ? 1 : -1) * tpf, frameTicks: tpf,
                                                   ripple: model.timelineRipple)
                // Nothing to trim (a neighbour, the media's end, its sound's): no command, no empty step.
                model.timelineTrim(clip: clip["clip"].int, edge: edge, delta: delta, ripple: model.timelineRipple)
            }
            .accessibilityIdentifier("videos.timeline.trim.\(edge.rawValue)")
    }
    /// A tap on a grip's column at `x` (the row's points): past the clip's edge, the clip under it is selected.
    private func gripTapped(_ clip: VideoJSON, track: VideoJSON, edge: VideoEdge, x: CGFloat) {
        guard !clipsLocked, scale > 0 else { return }
        let ticks = Int64((Double(x - lead) / scale * Double(tpf)).rounded(.down))
        if let other = VideoTimelineMath.clipBeside(clip, edge: edge, at: ticks, on: track) { model.selectFromTimeline(other["clip"]) }
    }
    private func trimChanged(_ clip: VideoJSON, track: VideoJSON, edge: VideoEdge, dx: CGFloat) {
        guard !model.isPlaying, !clipsLocked, edit?.held != true else { return }
        let edgeTicks = edge == .in ? clip["start"].int : clip["end"].int
        let raw = edgeTicks + dragTicks(dx)
        let snapped = VideoTimelineMath.snap(ticks: raw, to: snapCandidates(excluding: clip["clip"].int), within: snapWithin)
        let delta = VideoTimelineMath.trim(edge, of: clip, on: track, by: snapped - edgeTicks, frameTicks: tpf, ripple: model.timelineRipple)
        snapTarget = snapped != raw && edgeTicks + delta == snapped ? snapped : nil
        let revision = edit?.revision ?? model.snapshot["revision"]
        edit = VideoTimelineEdit(clip: clip["clip"].int, track: track["id"].int, kind: .trim(edge), delta: delta, revision: revision)
    }
    private func trimEnded(_ clip: VideoJSON, edge: VideoEdge) {
        snapTarget = nil
        guard var done = edit, done.kind == .trim(edge), !done.held else { return }
        guard done.revision == model.snapshot["revision"], !model.isPlaying, done.delta != 0 else { edit = nil; return }
        done.held = true
        edit = done
        model.timelineTrim(clip: done.clip, edge: edge, delta: done.delta, ripple: model.timelineRipple)
    }
    private func moveChanged(_ clip: VideoJSON, track: VideoJSON, dx: CGFloat) {
        guard !model.isPlaying, !clipsLocked, edit?.held != true else { return }
        let start = clip["start"].int, length = clip["end"].int - start
        let candidates = snapCandidates(excluding: clip["clip"].int)
        let raw = max(0, start + dragTicks(dx))
        var moved = VideoTimelineMath.snap(ticks: raw, to: candidates, within: snapWithin)
        if moved == raw { moved = VideoTimelineMath.snap(ticks: raw + length, to: candidates, within: snapWithin) - length }
        moved = max(0, moved)
        snapTarget = moved != raw ? moved : nil
        let revision = edit?.revision ?? model.snapshot["revision"]
        edit = VideoTimelineEdit(clip: clip["clip"].int, track: track["id"].int, kind: .move, delta: moved - start, revision: revision)
    }
    private func cancelLiveEdit() {
        if edit?.held == false { edit = nil }
        snapTarget = nil
    }
    private func moveEnded(_ clip: VideoJSON, track: VideoJSON) {
        snapTarget = nil
        guard var done = edit, done.kind == .move, !done.held else { return }
        guard done.revision == model.snapshot["revision"], !model.isPlaying, done.delta != 0 else { edit = nil; return }
        done.held = true
        edit = done
        model.timelineMove(clip: done.clip, track: track["id"], start: clip["start"].int + done.delta)
    }

    // MARK: Transitions

    /// Each transition on a video track: a chip across its span (at least 24 points) with its type's icon; a tap opens
    /// the Transition panel. Chips touching the clip being trimmed or moved step aside until it lands.
    @ViewBuilder private func transitionChips(_ track: VideoJSON, window: Range<Int64>) -> some View {
        let chips = track["transitions"].array.filter { chip in
            let start = chip["start"].int, end = start + chip["duration"].int
            let touched = edit.map { [chip["from"].int, chip["to"].int].contains($0.clip) } ?? false
            return !touched && start < window.upperBound && end > window.lowerBound
        }
        ForEach(chips, id: \.["id"].int) { chip in
            let start = x(ticks: chip["start"].int), end = x(ticks: chip["start"].int + chip["duration"].int)
            let width = max(24, end - start)
            let definition = model.effectDefinition(chip["effect"].text)
            let name = videoEffectText(definition["name"].text.isEmpty ? chip["effect"].text : definition["name"].text, .name)
            Button {
                let target = VideosModel.transitionTarget(chip, track: track["id"].int)
                model.afterSettlingTitle { model.openTransitionPanel(target) }
            } label: {
                Image(systemName: VideoTransitionStyle.symbol(id: chip["effect"].text, folder: definition["folder"].text))
                    .senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.ember)
                    .frame(width: width, height: 22)
                    .background(SenkoColor.paper, in: Capsule())
                    // style: exception (Document and canvas content: a transition chip on a cut, its 1.5 ember ring)
                    .overlay { Capsule().strokeBorder(SenkoColor.ember, lineWidth: 1.5) }
                    .frame(width: max(44, width), height: rowHeight / 2, alignment: .bottom)
                    .padding(.bottom, 3)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .offset(x: (start + end) / 2 - max(44, width) / 2, y: rowHeight / 4 - 3)
                .zIndex(4)
                .disabled(clipsLocked)
                .accessibilityLabel(Text(verbatim: "\(name), \(AppLocalized("\(chip["duration"].int / tpf) frames"))"))
                .help(Text(verbatim: name))
                .accessibilityHint("Opens the transition's settings.")
                .accessibilityIdentifier("videos.timeline.transition.\(chip["id"].int)")
        }
    }
    /// "+" at the selected clip's cuts that join another clip and have no transition yet: applies the default one, then
    /// opens its panel.
    @ViewBuilder private func addTransitionChips(_ clip: VideoJSON, track: VideoJSON) -> some View {
        let items = track["items"].array
        let transitions = track["transitions"].array
        ForEach([VideoEdge.in, .out], id: \.self) { edge in
            let cut = edge == .in ? clip["start"].int : clip["end"].int
            let joins = items.contains { $0["clip"] != clip["clip"] && (edge == .in ? $0["end"].int == cut : $0["start"].int == cut) }
            let taken = transitions.contains { $0[edge == .in ? "to" : "from"] == clip["clip"] }
            if joins && !taken {
                Button { model.applyTransition(clip: clip["clip"].int, edge: edge) } label: {
                    Image(systemName: "plus").senkoIcon(SenkoIconSize.small, weight: .bold).foregroundStyle(SenkoColor.paper)
                        .frame(width: 24, height: 22)
                        .background(SenkoColor.ember, in: Capsule())
                        .frame(width: Self.addTransitionTarget, height: rowHeight / 2, alignment: .bottom)
                        .padding(.bottom, 3)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    // Past the grip's 48-point column, over the clip it would join: 6 points clear of the column, and
                    // only as wide as the capsule and 4 points either side, so the rest of that clip still selects it.
                    .offset(x: edge == .out ? x(ticks: cut) + Self.gripReach + 6 : x(ticks: cut) - Self.gripReach - 6 - Self.addTransitionTarget, y: rowHeight / 4 - 3)
                    .zIndex(4)
                    .accessibilityLabel("Add transition")
                    .help("Add transition")
                    .accessibilityIdentifier("videos.timeline.addTransition.\(edge.rawValue)")
            }
        }
    }

    // MARK: Ruler

    /// `VideoTimelineMath.rulerStep` over the laid-out span (label widths are cached).
    private var rulerStep: Int64 { VideoTimelineMath.rulerStep(span: span, fps: fps, scale: scale) }
    /// Ticks and labels are drawn for the culling window only; the scrub area spans the whole sequence.
    private var ruler: some View {
        let step = rulerStep, window = self.window
        let last = min(window.upperBound, span)
        let marks = VideoTimelineMath.rulerMarks(window: window, span: span, step: step)
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                // Ticks stand on the ruler's bottom edge; the labels sit above them.
                var base = Path(); base.move(to: CGPoint(x: 0, y: size.height - 0.5)); base.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
                context.stroke(base, with: .color(SenkoColor.line), lineWidth: SenkoBorder.regular)
                let minor = max(1, step / 4)
                var tick = (window.lowerBound + minor - 1) / minor * minor
                while tick <= last {
                    let px = CGFloat(Double(tick - window.lowerBound) * scale)
                    let major = tick % step == 0
                    var path = Path(); path.move(to: CGPoint(x: px, y: size.height)); path.addLine(to: CGPoint(x: px, y: size.height - (major ? 10 : 5)))
                    context.stroke(path, with: .color(SenkoColor.line), lineWidth: SenkoBorder.regular)
                    tick += minor
                }
            }.frame(width: max(1, x(last) - x(window.lowerBound) + 1), height: rulerHeight)
                .offset(x: x(window.lowerBound))
            ForEach(marks, id: \.self) { mark in rulerMark(mark, step: step, last: mark == marks.last) }
        }.frame(width: contentWidth, height: rulerHeight, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($scrubbing) { _, state, _ in state = true }.onChanged { value in
                let frame = min(duration - 1, max(0, Int64((Double(value.location.x - lead) / scale).rounded(.down))))
                if frame != scrubFrame { scrubFrame = frame; model.scrub(to: frame) }
            }.onEnded { value in
                model.endScrub(at: min(duration - 1, max(0, Int64((Double(value.location.x - lead) / scale).rounded(.down)))))
                scrubFrame = nil
            })
            .onChange(of: scrubbing) { _, live in
                // A cancelled drag: commit where the playhead was dragged to (a no-op after onEnded).
                guard !live, let frame = scrubFrame else { return }
                model.endScrub(at: frame)
                scrubFrame = nil
            }
            // VoiceOver moves the playhead from its head (`videos.timeline.playhead`).
            .accessibilityHidden(true)
    }
    /// What is ready to play, behind the ruler: the live range while playing or preparing, else
    /// the cached ranges read after the last pause or edit.
    private var readyFrames: [ClosedRange<Int64>] {
        if model.playback.isActive { return model.playback.readyRange.map { [$0] } ?? [] }
        return model.readyRanges
    }
    @ViewBuilder private var readyBand: some View {
        let window = self.window
        let all = readyFrames
        let visible = all.compactMap { range -> ClosedRange<Int64>? in
            let from = max(range.lowerBound, window.lowerBound), to = min(range.upperBound, window.upperBound)
            return from <= to ? from...to : nil
        }
        if !all.isEmpty {
            ZStack(alignment: .topLeading) {
                ForEach(visible, id: \.lowerBound) { range in
                    Rectangle().fill(SenkoColor.ember.opacity(0.18))
                        .frame(width: max(2, CGFloat(Double(range.upperBound - range.lowerBound + 1) * scale)), height: rulerHeight)
                        .offset(x: x(range.lowerBound))
                }
            }.frame(width: contentWidth, height: rulerHeight, alignment: .topLeading)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AppLocalized("Ready to play"))
                .accessibilityValue(all.map { "\(timecode($0.lowerBound))–\(timecode($0.upperBound))" }.joined(separator: ", "))
                .accessibilityIdentifier("videos.timeline.ready")
        }
    }
    /// A ruler label, 4pt right of its tick. The last one is pulled in to end inside the timeline (iPad's "0:05." cut at
    /// the edge) and dropped when that would crowd the one before it.
    @ViewBuilder private func rulerMark(_ mark: Int64, step: Int64, last: Bool) -> some View {
        let text = rulerLabel(mark, step: step)
        let width = VideoRulerLabelWidths.width(text)
        let natural = x(mark) + 4
        let px = min(natural, x(span) + tail - width - 2)
        if !last || natural - px <= CGFloat(Double(step) * scale) - width - 12 - 4 {
            Text(text).senkoType(.micro).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                .fixedSize().offset(x: max(0, px), y: 2)
        }
    }
    private func rulerLabel(_ frame: Int64, step: Int64) -> String { VideoTimelineMath.rulerLabel(frame, step: step, fps: fps) }
    /// Hours appear only for sequences an hour or longer, so the readout fits narrow phones.
    /// "playhead / total". Media time reads left to right in every language, like the timeline and transport;
    /// mirrored, the slash ended up after both times (RTL tour).
    static func timecodeText(_ playhead: String, total: String?, stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Text(playhead).foregroundStyle(SenkoColor.ink)
            if let total { Text("/ \(total)").foregroundStyle(SenkoColor.secondary) }
        }.senkoType(.body).monospacedDigit().lineLimit(1)
            .keepsLeftToRight()
            .modifier(VideoFixedWidth(fixed: !stacked))
    }

    private func timecode(_ frame: Int64) -> String { Self.timecode(frame, fps: fps, duration: duration) }
    /// `frame` as `MM:SS:FF`, with hours (`HH:MM:SS:FF`) for a sequence `duration` frames long that runs an hour or more.
    static func timecode(_ frame: Int64, fps: Int64, duration: Int64) -> String {
        let seconds = frame / fps
        if duration < 3_600 * fps { return String(format: "%02lld:%02lld:%02lld", seconds / 60, seconds % 60, frame % fps) }
        return String(format: "%02lld:%02lld:%02lld:%02lld", seconds / 3_600, seconds / 60 % 60, seconds % 60, frame % fps)
    }
    /// The sequence's whole frames a second (at least 1).
    static func fps(_ sequence: VideoJSON) -> Int64 {
        let rate = sequence["settings"]["frame_rate"]
        return max(1, Int64((Double(rate["num"].int) / Double(max(1, rate["den"].int))).rounded()))
    }
}

/// A clip's peaks: read through the model's cache once per (clip, version, zoom bucket, segment), then the culled window
/// `from..<to` (ticks) drawn across the tile, each peak at its time (`waveformBars`).
private struct VideoClipWaveform: View {
    let cache: VideoWaveformCache
    let from: Int64
    let to: Int64
    var color = SenkoColor.ember
    let requests: [VideoWaveformRequest]
    /// The segments read, each with its request (the slice maps through those until the next reads land).
    @State private var loaded: [(request: VideoWaveformRequest, peaks: [Double])] = []
    var body: some View {
        let bars = VideoTimelineMath.waveformBars(loaded, from: from, to: to)
        Canvas { context, size in
            // Each peak at its own time: segments with different peak counts keep their own widths.
            for bar in bars {
                let x = (bar.start + bar.end) / 2 * size.width
                let half = min(1, max(0, bar.peak)) * size.height / 2
                var path = Path(); path.move(to: CGPoint(x: x, y: size.height / 2 - half)); path.addLine(to: CGPoint(x: x, y: size.height / 2 + half))
                context.stroke(path, with: .color(color), lineWidth: max(1, (bar.end - bar.start) * size.width))
            }
        }.frame(height: 20).accessibilityHidden(true)
            .task(id: requests) {
                var read: [(request: VideoWaveformRequest, peaks: [Double])] = []
                for request in requests { read.append((request, await cache.peaks(request))) }
                loaded = read
            }
    }
}

/// Reads the model's fast-changing state (the playhead, playback's ready range) in its own body, so only this leaf redraws
/// when it changes: the timeline's body, and its rows, never read `model.frame` (B8). The viewer bar's timecode uses it too.
struct VideoTimelineLeaf<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// Lets ViewThatFits reject a layout whose text would otherwise be compressed.
private struct VideoFixedWidth: ViewModifier {
    let fixed: Bool
    func body(content: Content) -> some View {
        if fixed { content.fixedSize() } else { content.senkoFit(.most) }
    }
}
