import CoreGraphics
import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Videos V3 timeline (iOS): the pure scrolling / zoom / trim / snap math, the ruler label width cache, and the model's
/// timeline commands (one command per gesture, sent after a title typing session ends).
@MainActor
final class VideoTimelineTests: XCTestCase {
    /// 24 fps: one frame is 10 584 000 000 ticks.
    private let frame: Int64 = 10_584_000_000

    func testZoomKeepsPlayheadX() {
        // The playhead 100 pt into the viewport, scrolled 50 pt: its content x is 150. Doubling the zoom puts it at 300,
        // so the viewport scrolls to 200 and the playhead stays at 100.
        let doubled = VideoTimelineMath.zoom(scale: 1, by: 2, keeping: 100, offset: 50)
        XCTAssertEqual(doubled.scale, 2)
        XCTAssertEqual(doubled.offset, 200, accuracy: 0.001)
        XCTAssertEqual(150 * 2 - doubled.offset, 100, accuracy: 0.001, "same screen x")
        // Clamped to 16×: 8 × 4 zooms only 2×, and the offset follows the clamped factor.
        let clamped = VideoTimelineMath.zoom(scale: 8, by: 4, keeping: 40, offset: 360)
        XCTAssertEqual(clamped.scale, 16)
        XCTAssertEqual(clamped.offset, 400 * 2 - 40, accuracy: 0.001)
        // Zooming out never scrolls before the start; 0.25× is the floor.
        let out = VideoTimelineMath.zoom(scale: 0.5, by: 0.1, keeping: 200, offset: 10)
        XCTAssertEqual(out.scale, 0.25)
        XCTAssertEqual(out.offset, 0)
    }

    func testVisibleRangeCulls() {
        // 2 pt a frame: 300 pt scrolled 400 pt in shows frames 200…350.
        XCTAssertEqual(VideoTimelineMath.visibleRange(offset: 400, width: 300, scale: 2), 200...350)
        // A partial frame at either end counts; nothing before 0.
        XCTAssertEqual(VideoTimelineMath.visibleRange(offset: 3, width: 10, scale: 4), 0...4)
        XCTAssertEqual(VideoTimelineMath.visibleRange(offset: -20, width: 10, scale: 1), 0...0)
        XCTAssertEqual(VideoTimelineMath.contentWidth(duration: 144, scale: 2.5), 360)
        // Clips outside the range are culled; one crossing either end stays.
        let range = VideoTimelineMath.visibleRange(offset: 400, width: 300, scale: 2)
        XCTAssertFalse(VideoTimelineMath.overlaps(start: 0, end: 200, range))
        XCTAssertTrue(VideoTimelineMath.overlaps(start: 190, end: 210, range))
        XCTAssertTrue(VideoTimelineMath.overlaps(start: 340, end: 900, range))
        XCTAssertFalse(VideoTimelineMath.overlaps(start: 351, end: 400, range))
    }

    private func clip(id: Int64 = 1, start: Int64 = 0, frames: Int64, sourceIn: Int64 = 0, mediaStart: Int64 = 0, media: Int64?, speed: Double = 1) -> VideoJSON {
        .object(["clip": .integer(id), "start": .integer(start * frame), "duration": .integer(frames * frame),
                 "end": .integer((start + frames) * frame), "startFrame": .integer(start), "durationFrames": .integer(frames), "sourceIn": .integer(sourceIn * frame),
                 "sourceOut": .integer(sourceIn * frame + Int64(Double(frames * frame) * speed)), "speed": .number(speed),
                 "reverse": .bool(false), "mediaStart": .integer(mediaStart * frame), "mediaDuration": media.map { .integer($0 * frame) } ?? .null])
    }

    func testTrimClampsToMediaAndOneFrame() {
        // 48 frames of a 100-frame file starting 10 frames in: 10 frames of head, 42 of tail.
        let c = clip(frames: 48, sourceIn: 10, media: 100)
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .in, dragTicks: -30 * frame, clip: c, frameTicks: frame), -10 * frame, "the head runs out")
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .out, dragTicks: 60 * frame, clip: c, frameTicks: frame), 42 * frame, "the tail runs out")
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .in, dragTicks: 60 * frame, clip: c, frameTicks: frame), 47 * frame, "one frame stays")
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .out, dragTicks: -60 * frame, clip: c, frameTicks: frame), -47 * frame, "one frame stays")
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .out, dragTicks: -5 * frame, clip: c, frameTicks: frame), -5 * frame, "inside: unchanged")
        // A subclip's media starts later: the head is what lies after its start.
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .in, dragTicks: -30 * frame, clip: clip(frames: 48, sourceIn: 10, mediaStart: 4, media: 100),
                                                   frameTicks: frame), -6 * frame)
        // Unlimited media (a matte, a title): the tail never runs out; the head is still the source In.
        let matte = clip(frames: 48, media: nil)
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .out, dragTicks: 900 * frame, clip: matte, frameTicks: frame), 900 * frame)
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .in, dragTicks: -3 * frame, clip: matte, frameTicks: frame), 0)
        // At 2× speed a timeline frame uses two media frames: 42 media frames of tail are 21 timeline frames.
        XCTAssertEqual(VideoTimelineMath.trimDelta(edge: .out, dragTicks: 60 * frame, clip: clip(frames: 24, sourceIn: 10, media: 100, speed: 2),
                                                   frameTicks: frame), 21 * frame)
        // Regular trims also stop at the neighbours; ripple trims push them.
        let neighbours = VideoTimelineMath.trimRoom(edge: .out, clip: clip(start: 10, frames: 48, media: nil), previousEnd: 0, nextStart: 70 * frame, ripple: false)
        XCTAssertEqual(neighbours, Int64.min...(12 * frame))
        XCTAssertEqual(VideoTimelineMath.trimRoom(edge: .in, clip: clip(start: 10, frames: 48, media: nil), previousEnd: 4 * frame, nextStart: nil, ripple: false),
                       (-6 * frame)...Int64.max)
        XCTAssertEqual(VideoTimelineMath.trimRoom(edge: .out, clip: clip(start: 10, frames: 48, media: nil), previousEnd: 0, nextStart: 70 * frame, ripple: true),
                       Int64.min...Int64.max)
    }

    /// A command's trim stops where the clip or any clip linked to it does, on every track and at either edge.
    func testTrimStopsAtTheLinkedClipsLimits() {
        func linked(_ clip: VideoJSON) -> VideoJSON {
            guard case .object(var values) = clip else { return clip }
            values["link"] = .integer(9)
            return .object(values)
        }
        func track(_ clips: VideoJSON...) -> VideoJSON { .object(["items": .array(clips)]) }
        let picture = linked(clip(start: 10, frames: 48, sourceIn: 10, media: 100))
        // Six frames of media at either end; then three before the clip in front, four before the next.
        let sound = linked(clip(id: 2, start: 10, frames: 48, sourceIn: 6, media: 60))
        let other = linked(clip(id: 3, start: 10, frames: 48, sourceIn: 20, media: 200))
        let beside = track(clip(id: 4, frames: 7, media: nil), other, clip(id: 5, start: 62, frames: 10, media: nil))
        func room(_ edge: VideoEdge, _ frames: Int64, _ tracks: [VideoJSON], ripple: Bool = false) -> Int64 {
            VideoTimelineMath.trim(edge, of: picture, in: tracks, by: frames * frame, frameTicks: frame, ripple: ripple) / frame
        }
        XCTAssertEqual(room(.in, -20, [track(picture)]), -10)
        XCTAssertEqual(room(.in, -20, [track(picture), track(sound)]), -6)
        XCTAssertEqual(room(.out, 20, [track(picture), track(sound)]), 6)
        XCTAssertEqual(room(.in, -20, [track(picture), track(sound), beside]), -3)
        XCTAssertEqual(room(.out, 20, [track(picture), track(sound), beside]), 4)
        XCTAssertEqual(room(.in, -20, [track(picture), track(sound), beside], ripple: true), -6)
        XCTAssertEqual(room(.out, 20, [track(picture), track(sound), beside], ripple: true), 6)
        XCTAssertEqual(room(.in, 1, [track(picture), track(sound), beside]), 1)
    }

    func testSnapToPlayhead() {
        let playhead = 100 * frame
        let within = 4 * frame
        XCTAssertEqual(VideoTimelineMath.snap(ticks: 97 * frame, to: [playhead, 300 * frame], within: within), playhead)
        XCTAssertEqual(VideoTimelineMath.snap(ticks: 104 * frame, to: [playhead], within: within), playhead, "the edge of the threshold snaps")
        XCTAssertEqual(VideoTimelineMath.snap(ticks: 105 * frame, to: [playhead], within: within), 105 * frame, "past it: unchanged")
        // The nearest candidate wins.
        XCTAssertEqual(VideoTimelineMath.snap(ticks: 102 * frame, to: [playhead, 103 * frame], within: within), 103 * frame)
        XCTAssertEqual(VideoTimelineMath.snap(ticks: 7, to: [], within: within), 7)
        // 8 pt at 2 pt a frame is 4 frames.
        XCTAssertEqual(VideoTimelineMath.snapTicks(points: 8, scale: 2, frameTicks: frame), within)
    }

    func testRulerLabelWidthCached() {
        var measured: [String] = []
        let widths = VideoRulerLabelWidths { text in measured.append(text); return CGFloat(text.count * 7) }
        XCTAssertEqual(widths.width("0:01", locale: "en"), 28)
        XCTAssertEqual(widths.width("0:02", locale: "en"), 28, "same step, same shape: cached")
        XCTAssertEqual(widths.width("9:59", locale: "en"), 28)
        XCTAssertEqual(measured.count, 1, "\(measured)")
        _ = widths.width("0:01.12", locale: "en")
        _ = widths.width("0:01", locale: "de")
        XCTAssertEqual(measured.count, 3, "a frame-suffixed step and another locale measure once each: \(measured)")
        _ = widths.width("0:03.04", locale: "en")
        XCTAssertEqual(measured.count, 3)
    }

    /// Every catalog transition (src/shared/videos/ui/transition-icons.json, which the adapter's ui_tables test checks
    /// against FilmCraft) has its own `byID` icon, as the shared table says; no two in a folder share one; Cross
    /// Dissolve isn't the folder's icon; every symbol exists.
    func testTransitionIconsOneEachPerFolder() throws {
        let table = try SlidesSharedCases.json("shared/videos/ui/transition-icons.json")
        let transitions = table["transitions"].array
        XCTAssertEqual(transitions.count, 84)
        var seen: [String: String] = [:]
        for entry in transitions {
            let id = entry["id"].text, folder = entry["folder"].text
            XCTAssertEqual(VideoTransitionStyle.byID[id], entry["ios"].text, id)
            XCTAssertEqual(VideoTransitionStyle.symbol(id: id, folder: folder), entry["ios"].text, id)
            XCTAssertNotNil(UIImage(systemName: entry["ios"].text), "\(id): \(entry["ios"].text) is an SF Symbol")
            if let other = seen.updateValue(id, forKey: folder + "|" + entry["ios"].text) {
                XCTFail("\(id) and \(other) share \(entry["ios"].text) in \(folder)")
            }
        }
        XCTAssertEqual(VideoTransitionStyle.byID.count, transitions.count, "no ids beyond the catalog")
        XCTAssertNotEqual(VideoTransitionStyle.byID["cross_dissolve"], VideoTransitionStyle.byFolder["Dissolve"])
        for folder in table["folders"].array {
            XCTAssertEqual(VideoTransitionStyle.byFolder[folder["folder"].text], folder["ios"].text)
            XCTAssertNotNil(UIImage(systemName: folder["ios"].text), folder["ios"].text)
        }
        XCTAssertNotNil(UIImage(systemName: VideoTransitionStyle.fallback))
    }

    /// The model keeps the frame at the viewport's leading edge; the view turns it into a scroll offset and back. A width
    /// change (rotation, Split View, an unfold, a layout-mode change) restores the same frame at the new scale.
    func testLeadingFrameOffsetRoundTrip() {
        // 24 pt of lead (as Android), 2 pt a frame: 424 pt scrolled shows frame 200 first; at 3 pt a frame that is 624 pt.
        XCTAssertEqual(VideoTimelineMath.leadingFrame(offset: 424, scale: 2, lead: 24), 200)
        XCTAssertEqual(VideoTimelineMath.offset(leading: 200, scale: 2, lead: 24, contentWidth: 2000, viewport: 300), 424, accuracy: 0.001)
        XCTAssertEqual(VideoTimelineMath.offset(leading: 200, scale: 3, lead: 24, contentWidth: 3000, viewport: 300), 624, accuracy: 0.001)
        for frame: Int64 in [1, 7, 200, 849] {
            for scale in [0.37, 2, 3, 41.5] {
                let offset = VideoTimelineMath.offset(leading: frame, scale: scale, lead: 24, contentWidth: 100_000, viewport: 300)
                XCTAssertEqual(VideoTimelineMath.leadingFrame(offset: offset, scale: scale, lead: 24), frame, "\(frame) at \(scale)")
            }
        }
        // The lead before frame 0: frame 0, and frame 0 is no scroll at all.
        XCTAssertEqual(VideoTimelineMath.leadingFrame(offset: 0, scale: 2, lead: 24), 0)
        XCTAssertEqual(VideoTimelineMath.leadingFrame(offset: 24, scale: 2, lead: 24), 0)
        XCTAssertEqual(VideoTimelineMath.leadingFrame(offset: -30, scale: 2, lead: 24), 0, "an overscroll")
        XCTAssertEqual(VideoTimelineMath.offset(leading: 0, scale: 2, lead: 24, contentWidth: 2000, viewport: 300), 0)
        // Clamped to the last viewport, and to 0 when the content is narrower than the viewport.
        XCTAssertEqual(VideoTimelineMath.offset(leading: 900, scale: 2, lead: 24, contentWidth: 2000, viewport: 300), 1700)
        XCTAssertEqual(VideoTimelineMath.offset(leading: 50, scale: 2, lead: 24, contentWidth: 200, viewport: 300), 0)
    }

    /// Zoom and scroll live on the model, so a fold, unfold or rotation that changes the arrangement keeps them.
    func testZoomAndLeadingFrameSurviveModeChange() {
        let model = VideosModel()
        XCTAssertEqual(model.timelineZoom, 1, "fit")
        XCTAssertEqual(model.timelineLeadingFrame, 0)
        XCTAssertEqual(model.inspectorTab, .properties)
        model.setTimelineZoom(8, keepingFrameAt: 0)
        model.timelineLeadingFrame = 240
        for mode: VideosLayoutMode in [.compact, .wide, .compact] { model.layoutMode = mode }
        XCTAssertEqual(model.layoutMode, .compact)
        XCTAssertEqual(model.timelineZoom, 8)
        XCTAssertEqual(model.timelineLeadingFrame, 240)
    }

    /// One path for the buttons, the pinch and the viewport rescale: the zoom is clamped to 0.25…16, and the anchor frame
    /// keeps its distance from the leading edge in points (so in frames it scales by old / new).
    func testSetTimelineZoomKeepsTheAnchorFrame() {
        let model = VideosModel()
        model.timelineLeadingFrame = 100
        model.setTimelineZoom(2, keepingFrameAt: 200)
        XCTAssertEqual(model.timelineZoom, 2)
        XCTAssertEqual(model.timelineLeadingFrame, 150, "200 stays 100 frames × 1 in from the edge: 50 frames × 2")
        model.setTimelineZoom(64, keepingFrameAt: 150)
        XCTAssertEqual(model.timelineZoom, 16, "clamped")
        XCTAssertEqual(model.timelineLeadingFrame, 150)
        model.setTimelineZoom(0.01, keepingFrameAt: 1000)
        XCTAssertEqual(model.timelineZoom, 0.25)
        XCTAssertEqual(model.timelineLeadingFrame, 0, "never before the start")
        // The same zoom (a viewport rescale) keeps the leading frame.
        model.timelineLeadingFrame = 37
        model.setTimelineZoom(0.25, keepingFrameAt: 37)
        XCTAssertEqual(model.timelineLeadingFrame, 37)
    }

    // MARK: Model commands

    private var steps: [(id: String, params: [String: VideoJSON])] = []

    private func makeModel() -> VideosModel {
        steps = []
        let model = VideosModel()
        model.previewCalls = VideoPreviewCalls(overlays: { _ in .object(["items": .array([])]) }, run: { [weak self] in self?.steps += $0 })
        model.snapshot = .object([
            "revision": .integer(1),
            "sequence": .object([
                "playhead": .integer(0), "durationFrames": .integer(144), "selection": .array([.integer(1)]),
                "settings": .object(["width": .integer(1280), "height": .integer(720), "frame_rate": .object(["num": .integer(24), "den": .integer(1)])]),
                "video": .array([.object(["id": .integer(5), "items": .array([clip(frames: 72, media: nil), clip(id: 2, start: 72, frames: 72, media: nil)]),
                    "transitions": .array([.object(["id": .integer(9), "effect": .string("cross_dissolve"), "start": .integer(60 * frame),
                                                    "duration": .integer(24 * frame), "from": .integer(1), "to": .integer(2)])])])])])])
        return model
    }

    /// The "+" tile after the last clip: the playhead goes to the sequence's end (frame `durationFrames`, just past the
    /// last frame, so the import's overwrite placement covers none of the last clip), one command; Media opens after.
    func testAddMediaAtEndMovesPlayheadToLastFrame() {
        let model = makeModel()
        model.open = true
        var order: [String] = []
        model.addMediaAtEnd { order = self.steps.map(\.id) + ["media"] }
        XCTAssertEqual(steps.map(\.id), ["playhead.set"])
        XCTAssertEqual(VideoJSON.object(steps[0].params), .object(["frame": .integer(144)]))
        XCTAssertEqual(model.frame, 144)
        XCTAssertEqual(order, ["playhead.set", "media"], "Media opens after the move")
        // A title being typed ends first.
        steps = []
        model.beginTitleTyping(VideoTitleTarget(clip: 1, layer: 0), text: "Senko", inline: true)
        model.typeTitle("Senko!")
        model.addMediaAtEnd()
        XCTAssertEqual(steps.map(\.id), ["graphics.setText", "playhead.set"])
        // Busy or recording: nothing moves and Media does not open.
        steps = []
        var opened = false
        model.busy = true
        model.addMediaAtEnd { opened = true }
        model.busy = false; model.recordingSince = Date()
        model.addMediaAtEnd { opened = true }
        XCTAssertTrue(steps.isEmpty, "\(steps.map(\.id))")
        XCTAssertFalse(opened, "Media does not open")
    }

    func testMediaDestinationAndAudioRouting() {
        let model = VideosModel()
        func lane(_ id: Int64, end: Int64 = 0, locked: Bool = false) -> VideoJSON {
            .object(["id": .integer(id), "locked": .bool(locked), "items": .array(end == 0 ? [] : [.object(["end": .integer(end)])])])
        }
        model.open = true
        model.snapshot = .object(["project": .object(["root": .object(["children": .array([
            .object(["item": .integer(10), "type": .string("Audio")]), .object(["item": .integer(11), "type": .string("Movie")])
        ])])]), "sequence": .object([
            "durationFrames": .integer(144),
            "settings": .object(["frame_rate": .object(["num": .integer(24), "den": .integer(1)])]),
            "video": .array([lane(1, end: 144 * frame), lane(2, end: 20 * frame + 1), lane(3, locked: true)]),
            "audio": .array([lane(4), lane(5)])
        ])])
        model.previewCalls = VideoPreviewCalls(overlays: { _ in .null }, run: { [weak self] in self?.steps += $0 })
        model.addMediaAtEnd(track: 2)
        XCTAssertEqual(model.mediaTrackID, 2)
        XCTAssertEqual(model.frame, 21, "append after this lane, rounding fractional frames up")
        XCTAssertEqual(model.mediaPlacement(item: .integer(11))["track"], .integer(2))
        XCTAssertEqual(model.mediaPlacement(item: .integer(10))["track"], .integer(4), "audio files use an audio lane")
        model.addMediaAtEnd(track: 5)
        let audio = model.mediaPlacement(item: .integer(10))
        XCTAssertEqual(audio["track"], .integer(5))
        XCTAssertEqual(audio["video"], .bool(false))
        XCTAssertEqual(audio["audio"], .bool(true))
        XCTAssertEqual(model.frame, 0, "an empty lane starts at zero")
        XCTAssertEqual(model.mediaPlacement(item: .integer(11))["video"], .bool(false), "a movie on an audio lane adds its sound")
        let count = steps.count
        model.addMediaAtEnd(track: 3)
        model.addMediaAtEnd(track: 99)
        XCTAssertEqual(steps.count, count, "locked and removed lanes refuse the action")
        XCTAssertEqual(model.mediaTrackID, 5)
        model.open = false
        XCTAssertNil(model.mediaTrackID, "the next project cannot inherit this target")
    }

    /// A placement overwrites what it lands on: with no lane named, sound takes an audio lane that is free for its whole
    /// length, so music dropped beside a clip leaves that clip's own sound alone.
    func testSoundLandsOnAFreeAudioLane() {
        let model = VideosModel()
        func lane(_ id: Int64, _ spans: [(Int64, Int64)] = [], locked: Bool = false) -> VideoJSON {
            .object(["id": .integer(id), "locked": .bool(locked), "items": .array(spans.map { .object(["start": .integer($0.0 * frame), "end": .integer($0.1 * frame)]) })])
        }
        func load(_ audio: [VideoJSON]) {
            model.snapshot = .object(["project": .object(["root": .object(["children": .array([
                .object(["item": .integer(10), "type": .string("Audio"), "duration": .integer(48 * frame)]),
                .object(["item": .integer(11), "type": .string("Movie"), "duration": .integer(48 * frame)])
            ])])]), "sequence": .object([
                "durationFrames": .integer(144),
                "settings": .object(["frame_rate": .object(["num": .integer(24), "den": .integer(1)])]),
                "video": .array([lane(1, [(0, 144)])]), "audio": .array(audio)
            ])])
        }
        model.open = true
        load([lane(4, [(0, 144)]), lane(5)])
        let music = model.mediaPlacement(item: .integer(10), at: 10)
        XCTAssertEqual(music["track"], .integer(5), "the first lane holds the clips' sound there")
        XCTAssertEqual(music["video"], .bool(false))
        let movie = model.mediaPlacement(item: .integer(11), at: 10)
        XCTAssertNil(movie["track"], "the picture's lane stays the engine's choice")
        XCTAssertEqual(movie["audioTrack"], .integer(5), "its sound takes the free lane too")
        XCTAssertEqual(model.mediaPlacement(item: .integer(10), at: 144)["track"], .integer(4), "free after the last clip")
        XCTAssertEqual(model.mediaPlacement(item: .integer(10), at: 10, track: 4)["track"], .integer(4), "a named lane is used as asked")
        // The sound must fit whole: a lane with a clip starting inside its length is not free.
        load([lane(4, [(0, 144)]), lane(5, [(40, 60)]), lane(6, locked: true)])
        let crowded = model.mediaPlacement(item: .integer(10), at: 10)
        XCTAssertNil(crowded["track"])
        XCTAssertEqual(crowded["audioTrack"], .string("new"), "every unlocked lane is taken there: a new one")
        XCTAssertNil(model.mediaPlacement(item: .integer(11), at: 10)["audioTrack"], "a movie leaves it to the engine")
        XCTAssertEqual(model.mediaPlacement(item: .integer(10), at: 60)["track"], .integer(5), "free from 60 on")
        // An unknown length needs the lane free from there on.
        XCTAssertNil(VideosModel.freeAudioLane([lane(5, [(40, 60)])], from: 10 * frame, length: 0))
        XCTAssertEqual(VideosModel.freeAudioLane([lane(5, [(40, 60)])], from: 60 * frame, length: 0)?["id"], .integer(5))
    }

    /// Move sends only the rows that changed, so a linked partner left alone follows its clip instead of being pinned.
    func testMoveSendsOnlyChangedRows() {
        let picture = VideoJSON.object(["clip": .integer(14), "startFrame": .integer(120)])
        let sound = VideoJSON.object(["clip": .integer(15), "startFrame": .integer(120)])
        XCTAssertTrue(VideoTimelineMath.moved([picture, sound], starts: [14: 120, 15: 120]).isEmpty)
        XCTAssertEqual(VideoTimelineMath.moved([picture, sound], starts: [14: 96, 15: 120]), [picture])
        XCTAssertEqual(VideoTimelineMath.moved([picture, sound], starts: [14: 96, 15: 100]), [picture, sound])
        XCTAssertTrue(VideoTimelineMath.moved([picture], starts: [:]).isEmpty)
    }

    /// A tap on the half of a trim grip's column that lies outside the selected clip is on the clip beside it.
    func testGripTapOutsideTheClipFindsItsNeighbour() {
        func clip(_ id: Int64, _ start: Int64, _ end: Int64) -> VideoJSON {
            .object(["clip": .integer(id), "start": .integer(start * frame), "end": .integer(end * frame)])
        }
        let a = clip(1, 0, 48), b = clip(2, 48, 60), c = clip(3, 80, 100)
        let track = VideoJSON.object(["items": .array([a, b, c])])
        XCTAssertEqual(VideoTimelineMath.clipBeside(a, edge: .out, at: 50 * frame, on: track), b)
        XCTAssertEqual(VideoTimelineMath.clipBeside(a, edge: .out, at: 48 * frame, on: track), b, "the cut belongs to the next clip")
        XCTAssertNil(VideoTimelineMath.clipBeside(a, edge: .out, at: 47 * frame, on: track), "inside the clip: its own grip")
        XCTAssertEqual(VideoTimelineMath.clipBeside(b, edge: .in, at: 40 * frame, on: track), a)
        XCTAssertNil(VideoTimelineMath.clipBeside(b, edge: .in, at: 48 * frame, on: track))
        XCTAssertNil(VideoTimelineMath.clipBeside(b, edge: .out, at: 70 * frame, on: track), "a gap selects nothing")
        XCTAssertNil(VideoTimelineMath.clipBeside(c, edge: .in, at: 70 * frame, on: track))
    }

    func testAudioFileImportLandsOnSecondAudioTrack() async throws {
        let project = try VideoPlaybackFixture.make()
        let files = try await PlayerMediaFixtures.make()
        defer { try? FileManager.default.removeItem(at: project.root); try? FileManager.default.removeItem(at: files.folder) }
        let model = VideosModel()
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(10) { model.open && !model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        await model.run("sequence.addTracks", ["video": .integer(0), "audio": .integer(1)])?.value
        let audio = model.snapshot["sequence"]["audio"].array
        XCTAssertEqual(audio.count, 2)
        model.mediaTrackID = try XCTUnwrap(audio.last?["id"].int)
        model.importMedia(files.audio)
        let imported = await VideoPlaybackFixture.wait(20) { !model.busy }
        XCTAssertTrue(imported)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot["sequence"]["audio"].array.last?["items"].array.count, 1)
        XCTAssertTrue(model.snapshot["sequence"]["audio"].array.first?["items"].array.isEmpty == true)
        let videoTracks = model.snapshot["sequence"]["video"].array
        let originalCount = videoTracks.first?["items"].array.count
        let picture = try XCTUnwrap(model.media.first { $0["type"].text != "Audio" }?["item"])
        model.mediaTrackID = videoTracks.last?["id"].int
        model.placeMedia(picture)
        let placed = await VideoPlaybackFixture.wait(10) { !model.busy }
        XCTAssertTrue(placed)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot["sequence"]["video"].array.last?["items"].array.count, 1)
        XCTAssertEqual(model.snapshot["sequence"]["video"].array.first?["items"].array.count, originalCount)
        model.close()
        _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
    }

    /// The real engine: Media opens only once the playhead move has landed (the engine's work is asynchronous), with the
    /// engine's playhead already at the sequence's end; a move refused while work runs opens nothing.
    func testAddMediaAtEndOpensMediaOnceThePlayheadLands() async throws {
        let project = try VideoPlaybackFixture.make(frame: 6)
        defer { try? FileManager.default.removeItem(at: project.root) }
        let model = VideosModel()
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(10) { model.open && !model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        let end = model.snapshot["sequence"]["durationFrames"].int
        XCTAssertGreaterThan(end, 6)
        var media: Int64?
        model.addMediaAtEnd { media = model.snapshot["sequence"]["playhead"].int / max(1, model.ticksPerFrame) }
        XCTAssertNil(media, "Media waits for the move")
        XCTAssertTrue(model.busy, "the move is running")
        let landed = await VideoPlaybackFixture.wait(10) { !model.busy }
        XCTAssertTrue(landed)
        XCTAssertEqual(media, end, "Media opened with the engine's playhead at the end")
        // Work running: the move is refused, Media stays shut.
        media = nil
        let work = model.run("playhead.set", ["frame": .integer(0)])
        model.addMediaAtEnd { media = 0 }
        await work?.value
        _ = await VideoPlaybackFixture.wait(2) { !model.busy }
        XCTAssertNil(media, "a refused move opens nothing")
        model.close()
        _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
    }

    /// The zoom slider runs over `VideoTimelineMath.zoomRange` on a log scale (each step doubles), and its factor goes
    /// through the same `zoom(by:)` as the buttons.
    func testZoomSliderIsLogScaleOverTheZoomRange() {
        typealias Rules = VideoTimelineToolbarRules
        XCTAssertEqual(Rules.sliderRange, -2...4)
        XCTAssertEqual(Rules.sliderValue(zoom: 1), 0, accuracy: 1e-9)
        XCTAssertEqual(Rules.sliderValue(zoom: 0.25), -2, accuracy: 1e-9)
        XCTAssertEqual(Rules.sliderValue(zoom: 16), 4, accuracy: 1e-9)
        XCTAssertEqual(Rules.sliderValue(zoom: 100), 4, accuracy: 1e-9, "clamped")
        XCTAssertEqual(Rules.zoomFactor(slider: 1, from: 1), 2, accuracy: 1e-9)
        XCTAssertEqual(Rules.zoomFactor(slider: 3, from: 2), 4, accuracy: 1e-9)
        XCTAssertEqual(Rules.zoomFactor(slider: -2, from: 4), 1.0 / 16, accuracy: 1e-9)
        XCTAssertEqual(Rules.zoomFactor(slider: 9, from: 1), 16, accuracy: 1e-9, "clamped to the range")
    }

    /// At zoom 1 the content (lead + sequence + tail) is exactly the viewport, so the fitted timeline never scrolls; the
    /// "+" tile's 44-point hit region after a clip that ends the sequence lies inside the tail; zoom scales only the
    /// sequence's part.
    func testFitScaleLeavesTheTailForTheAddTile() {
        let lead = VideoTimeline.lead, tail = VideoTimeline.tail
        for (viewport, duration) in [(CGFloat(300), Int64(144)), (600, 1), (1024, 86_400)] {
            let scale = VideoTimelineMath.scale(viewport: viewport, lead: lead, tail: tail, duration: duration, zoom: 1)
            let content = lead + VideoTimelineMath.contentWidth(duration: duration, scale: scale) + tail
            XCTAssertEqual(content, viewport, accuracy: 1e-6, "\(viewport) \(duration)")
            let end = lead + VideoTimelineMath.contentWidth(duration: duration, scale: scale)
            XCTAssertLessThanOrEqual(end + VideoTimeline.addEndOffset + 44, content + 1e-6, "the + tile fits after the end")
            let zoomed = VideoTimelineMath.scale(viewport: viewport, lead: lead, tail: tail, duration: duration, zoom: 2)
            XCTAssertEqual(zoomed, scale * 2, accuracy: 1e-9)
        }
        XCTAssertGreaterThanOrEqual(VideoTimeline.addEndOffset, 0)
        XCTAssertEqual(tail, 72, "26 to the tile, its 44 and 2 to spare")
        XCTAssertGreaterThanOrEqual(tail, VideoTimeline.addEndOffset + 44, "the tile's region")
        XCTAssertGreaterThanOrEqual(tail, 24, "the last Out grip's 24 points")
    }

    /// The "+" tile's 44-point hit region after the first video track's last clip starts past that clip's Out grip
    /// (48 points centred on the edge, above the tile): selected, the grip covers none of it, and the grip is unchanged.
    func testAddEndTileClearsTheOutGrip() {
        XCTAssertEqual(VideoTimeline.gripReach, 24, "the grip keeps its 48-point column")
        XCTAssertEqual(VideoTimeline.addEndOffset, 26)
        for edge in [CGFloat(24), 300.5, 1000] {
            let tile = VideoTimeline.addEndHit(edge: edge), grip = VideoTimeline.outGripHit(edge: edge)
            XCTAssertEqual(tile.upperBound - tile.lowerBound, 44, accuracy: 1e-9, "the tile's whole target")
            XCTAssertEqual(grip.upperBound - grip.lowerBound, 48, accuracy: 1e-9)
            XCTAssertEqual(grip.lowerBound, edge - 24, accuracy: 1e-9); XCTAssertEqual(grip.upperBound, edge + 24, accuracy: 1e-9)
            XCTAssertGreaterThan(tile.lowerBound, grip.upperBound, "no overlap at \(edge)")
            XCTAssertLessThanOrEqual(tile.upperBound, edge + VideoTimeline.tail, "inside the tail at \(edge)")
        }
    }

    func testTrimMoveAndTransitionsAreOneCommandEach() {
        let model = makeModel()
        model.timelineTrim(clip: 1, edge: .out, delta: -20 * frame, ripple: true)
        model.timelineMove(clip: 2, track: .integer(5), start: 80 * frame)
        model.applyTransition(clip: 1, edge: .out)
        model.setTransitionFrames(9, frames: 12)
        model.removeTransition(9)
        XCTAssertEqual(steps.map(\.id), ["timeline.trim", "timeline.move", "sequence.applyVideoTransition", "sequence.setTransition", "sequence.removeTransition"])
        XCTAssertEqual(VideoJSON.object(steps[0].params), .object(["clip": .integer(1), "edge": .string("out"), "mode": .string("ripple"), "delta": .integer(-20 * frame)]))
        XCTAssertEqual(steps[1].params["moves"], .array([.object(["clip": .integer(2), "track": .integer(5), "time": .integer(80 * frame)])]))
        XCTAssertEqual(VideoJSON.object(steps[2].params), .object(["clip": .integer(1), "edge": .string("out")]))
        XCTAssertEqual(VideoJSON.object(steps[3].params), .object(["transition": .integer(9), "frames": .integer(12)]))
        XCTAssertEqual(steps[4].params["transitions"], .array([.integer(9)]))
        // A zero trim or a move to where the clip is sends nothing.
        steps = []
        model.timelineTrim(clip: 1, edge: .in, delta: 0, ripple: false)
        model.timelineMove(clip: 1, track: .integer(5), start: 0)
        XCTAssertTrue(steps.isEmpty, "\(steps.map(\.id))")
    }

    /// A type tap re-applies the edge with the new type and the transition's current length (setTransition can't change
    /// the type): one command, one step.
    func testTransitionTypeReappliesWithItsLength() {
        let model = makeModel()
        let target = VideoTransitionTarget(track: 5, from: 1, to: 2)
        XCTAssertEqual(model.transition(target)?["id"], .integer(9))
        XCTAssertEqual(model.transitionMaxFrames(target), 60, "min(60, shorter neighbour 72)")
        model.setTransitionType(target, effect: "dip_to_black")
        XCTAssertEqual(steps.map(\.id), ["sequence.applyVideoTransition"])
        XCTAssertEqual(VideoJSON.object(steps[0].params), .object(["clip": .integer(2), "edge": .string("in"), "effect": .string("dip_to_black"),
                                                                   "frames": .integer(24), "reverse": .bool(false)]))
        XCTAssertEqual(model.transitionAt(clip: 1, edge: .out)?["id"], .integer(9))
        XCTAssertEqual(model.transitionAt(clip: 2, edge: .in)?["id"], .integer(9))
        XCTAssertNil(model.transitionAt(clip: 2, edge: .out))
    }

    // MARK: Per-frame work (B8)

    private var windows: [UIWindow] = []
    override func tearDown() async throws {
        windows.forEach { $0.isHidden = true }
        windows = []
        try await super.tearDown()
    }

    /// Only the playhead's leaf views read `model.frame`: the track rows (built without a frame) rebuild 0 times while
    /// the playhead ticks 30 frames.
    func testTimelineRowsDoNotReadFrame() async throws {
        let model = makeModel()
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 600, height: 500)
        window.rootViewController = UIHostingController(rootView: VideoTimeline(model: model))
        window.makeKeyAndVisible()
        windows.append(window)
        func settle() async throws {
            for _ in 0..<3 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        }
        let deadline = Date().addingTimeInterval(10)
        while VideoTimelineProbe.rowBuilds == 0, Date() < deadline { try await settle() }
        try await settle()
        let built = VideoTimelineProbe.rowBuilds, toolbar = VideoTimelineProbe.toolbarBuilds
        XCTAssertGreaterThan(built, 0, "the rows were built")
        XCTAssertGreaterThan(toolbar, 0, "the toolbar was built")
        for frame in 1...30 {
            model.frame = Int64(frame)
            try await settle()
        }
        XCTAssertEqual(VideoTimelineProbe.rowBuilds - built, 0, "the rows rebuild on no frame tick")
        XCTAssertEqual(VideoTimelineProbe.toolbarBuilds - toolbar, 0, "nor does the toolbar")
        XCTAssertEqual(model.frame, 30)
    }

    /// A clip's peaks are read once per (clip, version, zoom bucket), whole, then sliced for the culling window: five
    /// half-viewport cull steps read them once.
    func testWaveformNotRefetchedOnScroll() async {
        var requests: [VideoWaveformRequest] = []
        let cache = VideoWaveformCache { request in requests.append(request); return (0..<request.bins).map { Double($0) / Double(request.bins) } }
        let clip = clip(frames: 144, media: 144)
        let fullWidth: CGFloat = 600
        func read(_ width: CGFloat, _ version: String, from: Int64, to: Int64) async -> [Double] {
            var loaded: [(request: VideoWaveformRequest, peaks: [Double])] = []
            for request in VideoTimelineMath.waveformRequests(clip: clip, fullWidth: width, version: version, from: from, to: to) {
                loaded.append((request, await cache.peaks(request)))
            }
            return VideoTimelineMath.waveformBars(loaded, from: from, to: to).map(\.peak)
        }
        var slices: [[Double]] = []
        for step in 0..<5 {
            // Each cull step moves the window half a viewport (30 frames) along.
            let lower = Int64(step) * 30 * frame, upper = lower + 90 * frame
            slices.append(await read(fullWidth, "v1", from: max(clip["start"].int, lower), to: min(clip["end"].int, upper)))
        }
        XCTAssertEqual(cache.fetches, 1, "\(requests)")
        XCTAssertEqual(requests.first?.start, 0, "a short clip is one segment")
        XCTAssertEqual(requests.first?.duration, 144 * frame)
        XCTAssertNotEqual(slices[0].first, slices[4].first, "each window shows its own slice")
        // Another version (an edit) or another zoom bucket reads again; the same bucket a little wider doesn't.
        _ = await read(fullWidth, "v2", from: 0, to: 90 * frame)
        XCTAssertEqual(cache.fetches, 2)
        _ = await read(fullWidth * 1.2, "v2", from: 0, to: 90 * frame)
        XCTAssertEqual(cache.fetches, 2, "same bucket")
        _ = await read(fullWidth * 4, "v2", from: 0, to: 90 * frame)
        XCTAssertEqual(cache.fetches, 3, "a zoom step past the bucket")
    }

    /// I2: a clip longer than the engine's 10-minute read gets a waveform: it is read in segments of at most 5 minutes of
    /// source (fewer timeline minutes when sped up), each once, and zoomed in it keeps about one peak per 3 points.
    func testLongClipGetsAWaveform() async {
        let tenMinutes: Int64 = 600 * 254_016_000_000
        var requests: [VideoWaveformRequest] = []
        // The engine: more than ten minutes of source is refused.
        let cache = VideoWaveformCache { request in
            requests.append(request)
            if Double(request.duration) * 2 > Double(tenMinutes) { throw VideoSession.Failure(message: "Zoom in to show waveforms for a range shorter than ten minutes.") }
            return Array(repeating: 0.5, count: request.bins)
        }
        let long = clip(frames: 24 * 60 * 30, media: nil, speed: 2)   // 30 minutes at 2×: an hour of source
        let start = long["start"].int, end = long["end"].int
        var loaded: [(request: VideoWaveformRequest, peaks: [Double])] = []
        for request in VideoTimelineMath.waveformRequests(clip: long, fullWidth: 600, version: "v1", from: start, to: end) {
            loaded.append((request, await cache.peaks(request)))
        }
        XCTAssertFalse(requests.isEmpty)
        XCTAssertTrue(requests.allSatisfy { Double($0.duration) * 2 <= Double(tenMinutes) / 2 }, "each read is 5 minutes of source at most: \(requests)")
        XCTAssertFalse(VideoTimelineMath.waveformBars(loaded, from: start, to: end).isEmpty, "the whole clip has peaks")
        XCTAssertTrue(loaded.allSatisfy { !$0.peaks.isEmpty })
        // Zoomed in 16× (9600 points for the clip): a 300-point viewport 20 minutes in shows about 100 peaks.
        let width: CGFloat = 9_600, viewport: CGFloat = 300
        let from = start + (end - start) * 2 / 3, to = from + Int64(Double(end - start) * Double(viewport / width))
        loaded = []
        for request in VideoTimelineMath.waveformRequests(clip: long, fullWidth: width, version: "v1", from: from, to: to) {
            loaded.append((request, await cache.peaks(request)))
        }
        let peaks = VideoTimelineMath.waveformBars(loaded, from: from, to: to)
        XCTAssertGreaterThanOrEqual(peaks.count, Int(viewport / 4), "about one peak per 3 points: \(peaks.count)")
        let before = cache.fetches
        for request in VideoTimelineMath.waveformRequests(clip: long, fullWidth: width, version: "v1", from: from + 1, to: to + 1) { _ = await cache.peaks(request) }
        XCTAssertEqual(cache.fetches, before, "a scroll inside the same segments reads nothing")
    }

    /// Segments are drawn by time, not by peak count: 301 seconds at a 512-point bucket read 300 seconds
    /// as 170 peaks and the last second as 16 (the floor), and that second's bars take 1/301 of the tile, not 16/186.
    func testShortTailSegmentDrawnAtItsWidth() {
        let clip = clip(frames: 24 * 301, media: nil)
        let start = clip["start"].int, end = clip["end"].int
        let requests = VideoTimelineMath.waveformRequests(clip: clip, fullWidth: 600, version: "v1", from: start, to: end)
        XCTAssertEqual(requests.map(\.bins), [170, 16])
        let loaded = requests.map { (request: $0, peaks: Array(repeating: 0.5, count: $0.bins)) }
        let bars = VideoTimelineMath.waveformBars(loaded, from: start, to: end)
        XCTAssertEqual(bars.count, 186)
        let tail = bars.suffix(16)
        XCTAssertEqual(tail.first?.start ?? 0, 300.0 / 301, accuracy: 1e-9, "the tail starts where its second does")
        XCTAssertEqual(tail.last?.end ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(tail.reduce(0) { $0 + $1.end - $1.start }, 1.0 / 301, accuracy: 1e-9, "the last second's own width")
        XCTAssertEqual(bars[169].end, 300.0 / 301, accuracy: 1e-9)
        // A culled window from half a second before the tail: the tail takes its last two thirds.
        let from = start + (end - start) * 599 / 602
        let window = VideoTimelineMath.waveformBars(loaded, from: from, to: end)
        XCTAssertEqual(window.first?.start ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(window.suffix(16).first?.start ?? 0, 1.0 / 3, accuracy: 1e-6, "the segment boundary at its time")
        XCTAssertEqual(window.last?.end ?? 0, 1, accuracy: 1e-9)
    }

    // MARK: Filmstrip

    /// Tiles are the row's height × the picture's aspect wide, at most 24 per read, and at least one for any clip that
    /// shows.
    func testFilmstripRequestBoundsCount() throws {
        let viewport: CGFloat = 1_000
        // A 2-hour clip, the whole sequence, zoomed out to 0.25×: the clip is a quarter of the viewport.
        let long = clip(frames: 24 * 7_200, media: nil)
        let zoomedOut = try XCTUnwrap(VideoTimelineMath.filmstripRequest(clip: long, fullWidth: viewport * 0.25, rowHeight: 52, aspect: 16.0 / 9,
                                                                         from: long["start"].int, to: long["end"].int))
        XCTAssertLessThanOrEqual(zoomedOut.count, 24)
        XCTAssertGreaterThanOrEqual(zoomedOut.count, 1)
        XCTAssertEqual(zoomedOut.clip, 1)
        // The same clip at 16×, a culling window three viewports wide in the middle: still at most 24.
        let fullWidth = viewport * 16
        let from = long["end"].int / 2, to = from + Int64(Double(long["end"].int) * Double(viewport * 3 / fullWidth))
        let zoomedIn = try XCTUnwrap(VideoTimelineMath.filmstripRequest(clip: long, fullWidth: fullWidth, rowHeight: 52, aspect: 16.0 / 9, from: from, to: to))
        XCTAssertLessThanOrEqual(zoomedIn.count, 24)
        XCTAssertLessThanOrEqual(zoomedIn.start, from, "the tiles cover the window")
        XCTAssertGreaterThanOrEqual(zoomedIn.start + zoomedIn.duration, to)
        // A 1-second clip at 16× of a 1-second sequence: one or more tiles.
        let short = clip(frames: 24, media: 24)
        let one = try XCTUnwrap(VideoTimelineMath.filmstripRequest(clip: short, fullWidth: viewport * 16, rowHeight: 52, aspect: 16.0 / 9,
                                                                   from: short["start"].int, to: short["end"].int))
        XCTAssertGreaterThanOrEqual(one.count, 1)
        XCTAssertLessThanOrEqual(one.count, 24)
        // Roughly one tile per 52 × 16/9 ≈ 92 points.
        let fits = try XCTUnwrap(VideoTimelineMath.filmstripRequest(clip: short, fullWidth: 920, rowHeight: 52, aspect: 16.0 / 9,
                                                                    from: short["start"].int, to: short["end"].int))
        XCTAssertEqual(fits.count, 10)
        XCTAssertEqual(fits.start, 0)
        XCTAssertEqual(fits.duration, 24 * frame)
    }

    /// A scroll keeps each tile where it was: tiles are cut from the clip's start, so two windows that both show a tile
    /// ask for it at the same time.
    func testFilmstripTilesStayOnTheClipsGrid() throws {
        let c = clip(start: 10, frames: 240, media: 240)
        let a = try XCTUnwrap(VideoTimelineMath.filmstripRequest(clip: c, fullWidth: 2_400, rowHeight: 50, aspect: 2, from: 40 * frame, to: 100 * frame))
        let b = try XCTUnwrap(VideoTimelineMath.filmstripRequest(clip: c, fullWidth: 2_400, rowHeight: 50, aspect: 2, from: 45 * frame, to: 110 * frame))
        // 100-point tiles over 2400 points: 24 tiles of 10 frames from frame 10.
        XCTAssertEqual(a.start, 40 * frame)
        XCTAssertEqual(a.duration, 60 * frame)
        XCTAssertEqual(a.count, 6)
        XCTAssertEqual(b.start, 40 * frame)
        XCTAssertEqual(b.start + b.duration, 110 * frame)
    }

    func testFilmstripRequestNilForTinyOrPicturelessClip() {
        let c = clip(frames: 48, media: 48)
        let whole = (from: c["start"].int, to: c["end"].int)
        XCTAssertNil(VideoTimelineMath.filmstripRequest(clip: c, fullWidth: 7, rowHeight: 52, aspect: 16.0 / 9, from: whole.from, to: whole.to), "under 8 points")
        XCTAssertNotNil(VideoTimelineMath.filmstripRequest(clip: c, fullWidth: 8, rowHeight: 52, aspect: 16.0 / 9, from: whole.from, to: whole.to))
        XCTAssertNil(VideoTimelineMath.filmstripRequest(clip: c, fullWidth: 600, rowHeight: 52, aspect: 0, from: whole.from, to: whole.to), "no picture: no aspect")
        XCTAssertNil(VideoTimelineMath.filmstripRequest(clip: c, fullWidth: 600, rowHeight: 52, aspect: .nan, from: whole.from, to: whole.to))
        XCTAssertNil(VideoTimelineMath.filmstripRequest(clip: c, fullWidth: 600, rowHeight: 52, aspect: 16.0 / 9, from: c["end"].int, to: c["end"].int + frame),
                     "outside the window")
        // A title (a graphic clip with a text layer) is drawn flat.
        var title = c
        if case .object(var fields) = title { fields["effects"] = .array([.object(["effect": .string("graphic_text")])]); title = .object(fields) }
        XCTAssertNil(VideoTimelineMath.filmstripRequest(clip: title, fullWidth: 600, rowHeight: 52, aspect: 16.0 / 9, from: whole.from, to: whole.to))
        XCTAssertEqual(VideoClipContent.of(title, audioTrack: false, itemType: "Graphic"), .title)
        XCTAssertEqual(VideoClipContent.of(c, audioTrack: false, itemType: "Graphic"), .title)
        XCTAssertEqual(VideoClipContent.of(c, audioTrack: false, itemType: "Movie"), .video)
        XCTAssertEqual(VideoClipContent.of(c, audioTrack: true, itemType: "Movie"), .audio)
        XCTAssertEqual(VideoClipContent.of(c, audioTrack: false, itemType: "Audio"), .audio)
    }

    func testFilmstripHeightBuckets() {
        XCTAssertEqual(VideoTimelineMath.filmstripHeight(rowHeight: 40, displayScale: 1), 48)
        XCTAssertEqual(VideoTimelineMath.filmstripHeight(rowHeight: 52, displayScale: 1), 64)
        XCTAssertEqual(VideoTimelineMath.filmstripHeight(rowHeight: 96, displayScale: 1), 96)
        XCTAssertEqual(VideoTimelineMath.filmstripHeight(rowHeight: 40, displayScale: 2), 96)
        XCTAssertEqual(VideoTimelineMath.filmstripHeight(rowHeight: 52, displayScale: 2), 128)
        XCTAssertEqual(VideoTimelineMath.filmstripHeight(rowHeight: 96, displayScale: 3), 160, "the adapter's ceiling")
        let c = clip(frames: 48, media: 48)
        XCTAssertEqual(VideoTimelineMath.filmstripRequest(clip: c, fullWidth: 600, rowHeight: 52, aspect: 1, from: 0, to: c["end"].int, displayScale: 2)?.height, 128)
    }

    /// One read asks for at most 2 tiles, so Play or an edit never waits behind more than two tile decodes on the
    /// engine's worker: a longer strip is cut into consecutive reads that cover it exactly.
    func testFilmstripRequestSplitsIntoBatchesOfTwo() {
        let size = VideoTimelineMath.filmstripBatchTiles
        XCTAssertEqual(size, 2, "two tiles a read bound the wait behind a Play press")
        let request = VideoFilmstripRequest(clip: 3, start: 100 * frame, duration: 200 * frame, count: 20, height: 64)
        let batches = VideoTimelineMath.filmstripBatches(request)
        XCTAssertEqual(batches.map(\.count), Array(repeating: size, count: 20 / size))
        XCTAssertEqual(batches.first?.start, request.start)
        XCTAssertEqual(batches.last.map { $0.start + $0.duration }, request.start + request.duration)
        for (a, b) in zip(batches, batches.dropFirst()) { XCTAssertEqual(a.start + a.duration, b.start, "consecutive") }
        XCTAssertEqual(batches[1].start, 100 * frame + Int64(size) * 10 * frame, "tile \(size) starts \(size)/20 of the way in")
        XCTAssertTrue(batches.allSatisfy { $0.clip == 3 && $0.height == 64 })
        XCTAssertEqual(VideoTimelineMath.filmstripBatches(VideoFilmstripRequest(clip: 3, start: 0, duration: frame, count: size, height: 48)).count, 1)
        XCTAssertEqual(VideoTimelineMath.filmstripBatches(VideoFilmstripRequest(clip: 3, start: 0, duration: frame, count: 24, height: 48)).map(\.count),
                       Array(repeating: size, count: 24 / size))
        XCTAssertEqual(VideoTimelineMath.filmstripBatches(VideoFilmstripRequest(clip: 3, start: 0, duration: 50 * frame, count: 2 * size + 1, height: 48))
            .map(\.count), [size, size, 1], "full reads, then the rest")
        // Each tile is drawn over its own slot of the window, whatever batch it came from.
        let c = clip(id: 3, start: 100, frames: 200, media: 200)
        let clock = VideoFilmstripClock(clip: c)
        let spans = batches.map { VideoFilmstripSpan($0, clock: clock, item: 7) }
        let tiles = VideoTimelineMath.filmstripTiles(spans.map { ($0, $0.count) }, clock: clock, from: request.start, to: request.start + request.duration)
        XCTAssertEqual(tiles.count, 20)
        XCTAssertEqual(tiles[6].start, 6.0 / 20, accuracy: 1e-9)
        XCTAssertEqual(tiles[19].end, 1, accuracy: 1e-9)
    }

    func testFilmstripGateBlocksWhilePlayingOrPreparing() {
        XCTAssertTrue(VideoFilmstripGate.allowed(playing: false, preparing: false))
        XCTAssertFalse(VideoFilmstripGate.allowed(playing: true, preparing: false))
        XCTAssertFalse(VideoFilmstripGate.allowed(playing: false, preparing: true))
        XCTAssertFalse(VideoFilmstripGate.allowed(playing: true, preparing: true))
    }

    private func strip(_ c: VideoJSON) -> (clock: VideoFilmstripClock, spans: [VideoFilmstripSpan]) {
        let clock = VideoFilmstripClock(clip: c)
        let request = VideoTimelineMath.filmstripRequest(clip: c, fullWidth: CGFloat(c["durationFrames"].int) * 10, rowHeight: 50, aspect: 2,
                                                         from: c["start"].int, to: c["end"].int)
        return (clock, request.map(VideoTimelineMath.filmstripBatches)?.map { VideoFilmstripSpan($0, clock: clock, item: 7) } ?? [])
    }
    private func images(_ n: Int) -> [UIImage] { (0..<n).map { _ in UIImage() } }

    /// Tiles are kept and placed by where they are in the media: a moved clip asks for the same spans (nothing is read
    /// again) and draws them at its new place; after a trim of the In point the earlier tiles stay under the same
    /// pictures until the new ones land.
    func testFilmstripMergeKeepsTilesThroughEdits() throws {
        // 240 frames from frame 10, 100-point tiles at 10 points a frame: 24 tiles of 10 frames, 24 / size batches.
        let size = VideoTimelineMath.filmstripBatchTiles
        let a = strip(clip(start: 10, frames: 240, media: 400))
        XCTAssertEqual(a.spans.count, 24 / size)
        let loaded = VideoTimelineMath.filmstripMerge(previous: [], wanted: a.spans,
                                                      read: Dictionary(uniqueKeysWithValues: a.spans.map { ($0, images($0.count)) }))
        XCTAssertEqual(loaded.count, 24 / size)
        // Moved 100 frames later: the same spans, drawn from the clip's new start.
        let moved = clip(start: 110, frames: 240, media: 400)
        let b = strip(moved)
        XCTAssertEqual(b.spans, a.spans, "a move reads nothing again")
        let shown = VideoTimelineMath.filmstripTiles(loaded.map { ($0.span, $0.images.count) }, clock: b.clock, from: moved["start"].int, to: moved["end"].int)
        XCTAssertEqual(shown.count, 24)
        XCTAssertEqual(shown[0].start, 0, accuracy: 1e-9)
        XCTAssertEqual(shown[23].end, 1, accuracy: 1e-9)
        // The In point trimmed 20 frames (start 30, source In 20): the tile of source 20-30 now starts the clip.
        let trimmed = clip(start: 30, frames: 220, sourceIn: 20, media: 400)
        let c = strip(trimmed)
        XCTAssertNotEqual(c.spans, a.spans)
        let kept = VideoTimelineMath.filmstripMerge(previous: loaded, wanted: c.spans, read: [:])
        XCTAssertEqual(kept.map(\.span), a.spans.filter { $0.to > 20 * frame }, "nothing read yet: every earlier tile still in the clip stays")
        let placed = VideoTimelineMath.filmstripTiles(kept.map { ($0.span, $0.images.count) }, clock: c.clock, from: trimmed["start"].int, to: trimmed["end"].int)
        // A placed tile's place in the original strip (tile 2 is source frames 20-30).
        func tile(_ t: VideoFilmstripTile) -> Int { (a.spans.firstIndex(of: kept[t.batch].span) ?? -1) * size + t.index }
        let third = try XCTUnwrap(placed.first { tile($0) == 2 })
        XCTAssertEqual(third.start, 0, accuracy: 1e-9, "source frames 20-30 at the clip's new start")
        XCTAssertEqual(third.end, 10.0 / 220, accuracy: 1e-9)
        XCTAssertFalse(placed.contains { tile($0) < 2 }, "the trimmed-off tiles are outside the clip")
        // Another media's tiles never show.
        let other = loaded.map { (span: VideoFilmstripSpan(item: 8, from: $0.span.from, to: $0.span.to, count: $0.span.count, height: $0.span.height), images: $0.images) }
        XCTAssertTrue(VideoTimelineMath.filmstripMerge(previous: other, wanted: a.spans, read: [:]).isEmpty)
    }

    /// A failed batch keeps the previous tiles there, an empty answer draws the flat colour, and a cancelled pass
    /// followed by another never doubles tiles.
    func testFilmstripMergeFailureEmptyAndCancelledPasses() {
        let a = strip(clip(start: 0, frames: 240, media: 400))
        let old = VideoTimelineMath.filmstripMerge(previous: [], wanted: a.spans, read: Dictionary(uniqueKeysWithValues: a.spans.map { ($0, images($0.count)) }))
        let fresh = images(VideoTimelineMath.filmstripBatchTiles)
        // Only batches 0 and 2 read: every other batch's previous tiles stay.
        XCTAssertGreaterThan(a.spans.count, 3)
        let partial = VideoTimelineMath.filmstripMerge(previous: old, wanted: a.spans, read: [a.spans[0]: fresh, a.spans[2]: fresh])
        XCTAssertEqual(partial.count, a.spans.count)
        XCTAssertTrue(partial.contains { $0.span == a.spans[3] && $0.images[0] === old[3].images[0] })
        XCTAssertTrue(partial.contains { $0.span == a.spans[1] && $0.images[0] === old[1].images[0] }, "the failed batch keeps its previous tiles")
        XCTAssertTrue(partial.contains { $0.span == a.spans[0] && $0.images[0] === fresh[0] })
        // The same pass again (a cancelled pass, then the next): no doubles.
        XCTAssertEqual(VideoTimelineMath.filmstripMerge(previous: partial, wanted: a.spans, read: [a.spans[0]: fresh, a.spans[2]: fresh]).count, a.spans.count)
        let all = Dictionary(uniqueKeysWithValues: a.spans.map { ($0, fresh) })
        let done = VideoTimelineMath.filmstripMerge(previous: partial, wanted: a.spans, read: all)
        XCTAssertEqual(done.map(\.span), a.spans)
        XCTAssertEqual(VideoTimelineMath.filmstripMerge(previous: done, wanted: a.spans, read: all).map(\.span), a.spans)
        // An empty answer (no picture): no tiles, the previous ones gone.
        let empty = VideoTimelineMath.filmstripMerge(previous: old, wanted: a.spans, read: Dictionary(uniqueKeysWithValues: a.spans.map { ($0, []) }))
        XCTAssertTrue(VideoTimelineMath.filmstripTiles(empty.map { ($0.span, $0.images.count) }, clock: a.clock, from: 0, to: 240 * frame).isEmpty)
        XCTAssertTrue(VideoTimelineMath.filmstripMerge(previous: old, wanted: [], read: [:]).isEmpty, "no strip: the flat colour")
    }

    /// The store reads a span once (a move asks for the same spans), keeps no failed read, and remembers each clip's last
    /// spans so a tile that scrolls back in shows them at once.
    func testFilmstripStoreReadsOnceAndKeepsLastTiles() async {
        var reads: [VideoFilmstripRequest] = []
        var fail = true
        let store = VideoFilmstripStore { request in
            reads.append(request)
            if fail { throw VideoSession.Failure(message: "busy") }
            return Array(repeating: UIImage(), count: request.count)
        }
        let request = VideoFilmstripRequest(clip: 1, start: 0, duration: 48 * frame, count: 4, height: 64)
        let span = VideoFilmstripSpan(item: 7, from: 0, to: 48 * frame, count: 4, height: 64)
        let failed = await store.frames(request, span: span)
        XCTAssertNil(failed, "a failure is not an empty answer")
        XCTAssertNil(store.cached(span), "and is not kept")
        fail = false
        let first = await store.frames(request, span: span)
        let moved = await store.frames(VideoFilmstripRequest(clip: 1, start: 96 * frame, duration: 48 * frame, count: 4, height: 64), span: span)
        XCTAssertEqual(first?.count, 4)
        XCTAssertEqual(moved?.count, 4)
        XCTAssertEqual(reads.count, 2, "the moved clip's request is the same span")
        store.remember(clip: 1, [span])
        XCTAssertEqual(store.last(clip: 1).first?.images.count, 4)
        XCTAssertTrue(store.last(clip: 2).isEmpty)
    }

    /// Decoded bitmaps are bounded by bytes, least recently used out first, and a memory warning empties the store.
    func testFilmstripStoreEvictsLeastRecentlyUsedByBytes() async {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let tile = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10), format: format).image { _ in }
        XCTAssertEqual(VideoFilmstripStore.cost([tile]), 400)
        let store = VideoFilmstripStore(budget: 1_200) { _ in [tile] }
        func span(_ k: Int64) -> VideoFilmstripSpan { VideoFilmstripSpan(item: 1, from: k * 100, to: k * 100 + 100, count: 1, height: 48) }
        func request(_ k: Int64) -> VideoFilmstripRequest { VideoFilmstripRequest(clip: 1, start: k * 100, duration: 100, count: 1, height: 48) }
        for k: Int64 in 0..<3 { _ = await store.frames(request(k), span: span(k)) }
        XCTAssertEqual(store.bytes, 1_200)
        XCTAssertNotNil(store.cached(span(0)), "0 used again: 1 is now the oldest")
        _ = await store.frames(request(3), span: span(3))
        XCTAssertEqual(store.bytes, 1_200)
        XCTAssertNil(store.cached(span(1)), "least recently used out")
        XCTAssertNotNil(store.cached(span(0)))
        XCTAssertNotNil(store.cached(span(2)))
        XCTAssertNotNil(store.cached(span(3)))
        store.remember(clip: 1, [span(0), span(1)])
        XCTAssertEqual(store.last(clip: 1).map(\.span), [span(0)], "only what is still kept")
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertEqual(store.bytes, 0)
        XCTAssertNil(store.cached(span(0)))
        XCTAssertTrue(store.last(clip: 1).isEmpty)
    }

    /// An empty project lays out ten seconds, so its ruler reads 0:00 … 0:10 (the mockup); a project with frames lays out
    /// exactly its duration.
    func testEmptyTimelineRulerShowsTenSeconds() {
        XCTAssertEqual(VideoTimelineMath.layoutSpan(durationFrames: 0, fps: 30), 300)
        XCTAssertEqual(VideoTimelineMath.layoutSpan(durationFrames: 0, fps: 24), 240)
        XCTAssertEqual(VideoTimelineMath.layoutSpan(durationFrames: 96, fps: 24), 96, "a non-empty project is unchanged")
        func labels(durationFrames: Int64, fps: Int64, viewport: CGFloat) -> [String] {
            let span = VideoTimelineMath.layoutSpan(durationFrames: durationFrames, fps: fps)
            let scale = VideoTimelineMath.scale(viewport: viewport, lead: VideoTimeline.lead, tail: VideoTimeline.tail, duration: span, zoom: 1)
            let step = VideoTimelineMath.rulerStep(span: span, fps: fps, scale: scale)
            return VideoTimelineMath.rulerMarks(window: 0...span, span: span, step: step).map { VideoTimelineMath.rulerLabel($0, step: step, fps: fps) }
        }
        for viewport: CGFloat in [300, 358, 700] {
            let empty = labels(durationFrames: 0, fps: 30, viewport: viewport)
            XCTAssertEqual(empty.first, "0:00", "\(viewport): \(empty)")
            XCTAssertTrue(empty.contains("0:10"), "\(viewport): \(empty)")
            XCTAssertFalse(empty.contains { $0.contains(".") }, "whole seconds, no frames: \(empty)")
        }
        // Four seconds at 24 fps on a phone: the same labels the duration gave before.
        let four = labels(durationFrames: 96, fps: 24, viewport: 358)
        XCTAssertEqual(four.first, "0:00")
        XCTAssertEqual(four.last, "0:04", "\(four)")
    }

    /// Polls the main actor until `done` (at most about a second).
    private func settle(_ done: () -> Bool = { false }) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// One tile read in flight store-wide; the gate is asked as each read is sent, so after Play only the read already
    /// sent runs; a strip that left the screen never sends its queued read; the queue goes on when the gate reopens.
    func testFilmstripStoreSendsOneReadAtATimeBehindTheGate() async {
        var open = true
        var inFlight = 0, most = 0
        var sent: [Int64] = []
        var release: [CheckedContinuation<Void, Never>] = []
        let store = VideoFilmstripStore(gate: { open }) { request in
            inFlight += 1; most = max(most, inFlight); sent.append(request.clip)
            await withCheckedContinuation { release.append($0) }
            inFlight -= 1
            return [UIImage()]
        }
        func request(_ clip: Int64) -> VideoFilmstripRequest { VideoFilmstripRequest(clip: clip, start: 0, duration: 100, count: 1, height: 48) }
        func span(_ clip: Int64) -> VideoFilmstripSpan { VideoFilmstripSpan(item: clip, from: 0, to: 100, count: 1, height: 48) }
        // Four strips on screen ask at once.
        let strips = (1...4).map { clip in Task { await store.frames(request(Int64(clip)), span: span(Int64(clip))) } }
        await settle { sent.count == 1 && store.queued == 3 }
        XCTAssertEqual(sent, [1], "one read sent")
        XCTAssertEqual(store.queued, 3, "the others wait in the store")
        // Strip 3 scrolls away: its queued read goes.
        strips[2].cancel()
        await settle { store.queued == 2 }
        XCTAssertEqual(store.queued, 2)
        // Play is pressed while strip 1's read runs.
        open = false
        release.removeFirst().resume()
        let first = await strips[0].value
        XCTAssertEqual(first?.count, 1, "the read already sent finishes")
        await settle()
        XCTAssertEqual(sent, [1], "nothing sent once the gate is closed")
        XCTAssertEqual(store.queued, 2)
        // Playback stops: the queue goes on, still one at a time.
        open = true
        store.resume()
        await settle { sent.count == 2 }
        XCTAssertEqual(sent, [1, 2])
        release.removeFirst().resume()
        await settle { sent.count == 3 }
        release.removeFirst().resume()
        let second = await strips[1].value, fourth = await strips[3].value
        XCTAssertEqual(second?.count, 1)
        XCTAssertEqual(fourth?.count, 1)
        let third = await strips[2].value
        XCTAssertNil(third, "the strip that left was answered without a read")
        XCTAssertEqual(sent, [1, 2, 4], "the dropped strip's read was never sent")
        XCTAssertEqual(most, 1, "never more than one read in flight")
        XCTAssertEqual(store.fetches, 3)
    }

    /// A strip's newer request replaces its queued one (the latest wins).
    func testFilmstripStoreKeepsTheLatestRequestPerStrip() async {
        var sent: [Int64] = []
        var release: [CheckedContinuation<Void, Never>] = []
        let store = VideoFilmstripStore { request in
            sent.append(request.start)
            await withCheckedContinuation { release.append($0) }
            return [UIImage()]
        }
        func ask(clip: Int64, start: Int64) -> Task<[UIImage]?, Never> {
            Task {
                await store.frames(VideoFilmstripRequest(clip: clip, start: start, duration: 100, count: 1, height: 48),
                                   span: VideoFilmstripSpan(item: clip, from: start, to: start + 100, count: 1, height: 48))
            }
        }
        let busy = ask(clip: 1, start: 0)
        await settle { sent.count == 1 }
        let older = ask(clip: 2, start: 0)
        await settle { store.queued == 1 }
        let newer = ask(clip: 2, start: 500)
        await settle { store.queued == 1 && sent.count == 1 }
        let replaced = await older.value
        XCTAssertNil(replaced, "replaced by the strip's newer request")
        release.removeFirst().resume()
        _ = await busy.value
        await settle { sent.count == 2 }
        release.removeFirst().resume()
        let latest = await newer.value
        XCTAssertEqual(latest?.count, 1)
        XCTAssertEqual(sent, [0, 500])
    }

    /// A clear forgets every tile and remembered clip and moves the generation on; a strip with another generation is a
    /// different strip to SwiftUI (`.equatable()`), so it reads again.
    func testFilmstripStoreClearMovesTheGeneration() async {
        let store = VideoFilmstripStore { request in Array(repeating: UIImage(), count: request.count) }
        let span = VideoFilmstripSpan(item: 1, from: 0, to: 100, count: 2, height: 48)
        _ = await store.frames(VideoFilmstripRequest(clip: 1, start: 0, duration: 100, count: 2, height: 48), span: span)
        store.remember(clip: 1, [span])
        XCTAssertEqual(store.last(clip: 1).count, 1)
        let before = store.generation
        store.removeAll()
        XCTAssertEqual(store.generation, before + 1)
        XCTAssertTrue(store.last(clip: 1).isEmpty, "no earlier picture for clip 1")
        XCTAssertNil(store.cached(span))
        let clock = VideoFilmstripClock(clip: VideoJSON.object(["start": .integer(0), "duration": .integer(100)]))
        func strip(_ generation: Int) -> VideoClipFilmstrip {
            VideoClipFilmstrip(store: store, clip: 1, item: 1, clock: clock, request: nil, from: 0, to: 100, allowed: true, generation: generation)
        }
        XCTAssertEqual(strip(before), strip(before))
        XCTAssertNotEqual(strip(before), strip(store.generation), "a new generation re-keys the read")
    }

    /// The ripple preview looks up the edited clip's end once per row, not once per clip.
    func testRippleEndLookupOncePerRow() {
        let items = (0..<40).map { clip(id: Int64($0 + 1), start: Int64($0) * 10, frames: 10, media: nil) }
        let edit = VideoTimelineEdit(clip: 5, track: 1, kind: .trim(.out), delta: 3 * frame, revision: .integer(1))
        let before = VideoTimelineProbe.rippleLookups
        let shown = VideoTimelineMath.shownSpans(items, edit: edit, ripple: true)
        XCTAssertEqual(VideoTimelineProbe.rippleLookups - before, 1, "one lookup for the row")
        XCTAssertEqual(shown[4].end, 53 * frame, "the trimmed clip")
        XCTAssertEqual(shown[5].start, 53 * frame, "a later clip follows its end")
        XCTAssertEqual(shown[39].end, 403 * frame)
        XCTAssertEqual(shown[3].start, 30 * frame, "an earlier clip stays")
        // No ripple: only the edited clip moves.
        let still = VideoTimelineMath.shownSpans(items, edit: edit, ripple: false)
        XCTAssertEqual(still[5].start, 50 * frame)
    }

    /// A typing session ends before a timeline command goes out (its text is sent first).
    func testTimelineCommandEndsTitleTyping() {
        let model = makeModel()
        model.beginTitleTyping(VideoTitleTarget(clip: 1, layer: 0), text: "Senko", inline: true)
        model.typeTitle("Senko!")
        model.timelineTrim(clip: 1, edge: .out, delta: -frame, ripple: false)
        XCTAssertNil(model.titleEditing, "the session ended")
        XCTAssertEqual(steps.map(\.id), ["graphics.setText", "timeline.trim"])
    }
}
