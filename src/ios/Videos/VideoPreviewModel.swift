import CoreGraphics
import Foundation

/// One item the adapter's `overlays` host op lists (top-most first): a graphic layer (`kind` "layer") or a clip box
/// (`kind` "clip"). Points are sequence pixels; `position` is in the `parent` space (canvas px for a layer, sequence px
/// for a clip) and `pivot = parent · position`, where scale and rotation turn. See src/shared/core/videos/src/overlays.rs.
struct VideoOverlayItem: Decodable, Equatable {
    struct Animated: Decodable, Equatable {
        var position = false, scale = false, rotation = false
    }
    let kind: String
    let clip: Int64
    let track: String
    let quad: [CGPoint]
    let matrix: VideoAffine
    let parent: VideoAffine
    let pivot: CGPoint
    let position: CGPoint
    let anchor: CGPoint
    let scale: Double
    let scaleWidth: Double
    let rotation: Double
    let animated: Animated
    let path: [CGPoint]
    // Layers only.
    let layer: Int?
    let effectIndex: Int?
    let name: String?
    let text: String?
    /// A pinned or rolling layer: the box shows, but it takes no move, scale or rotate.
    let locked: Bool
    // Clips only.
    let sourceSize: [Double]?
    /// An adjustment layer: left out of hit testing (its box covers what is under it).
    let adjustment: Bool

    var isLayer: Bool { kind == "layer" }
    var target: VideoPreviewTarget { isLayer ? .layer(clip: clip, layer: layer ?? 0) : .clip(clip) }

    private enum Keys: String, CodingKey {
        case kind, clip, track, quad, matrix, parent, pivot, position, anchor, scale, scaleWidth, rotation, animated, path
        case layer, effectIndex, name, text, locked, sourceSize, adjustment
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func point(_ v: [Double]) -> CGPoint { v.count >= 2 ? CGPoint(x: v[0], y: v[1]) : .zero }
        kind = try c.decode(String.self, forKey: .kind)
        clip = try c.decode(Int64.self, forKey: .clip)
        track = try c.decodeIfPresent(String.self, forKey: .track) ?? ""
        quad = try c.decode([[Double]].self, forKey: .quad).map(point)
        matrix = VideoAffine(json: try c.decodeIfPresent([Double].self, forKey: .matrix) ?? [])
        parent = VideoAffine(json: try c.decodeIfPresent([Double].self, forKey: .parent) ?? [])
        pivot = point(try c.decode([Double].self, forKey: .pivot))
        position = point(try c.decode([Double].self, forKey: .position))
        anchor = point(try c.decodeIfPresent([Double].self, forKey: .anchor) ?? [])
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 100
        scaleWidth = try c.decodeIfPresent(Double.self, forKey: .scaleWidth) ?? scale
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        animated = try c.decodeIfPresent(Animated.self, forKey: .animated) ?? Animated()
        path = (try c.decodeIfPresent([[Double]].self, forKey: .path) ?? []).map(point)
        layer = try c.decodeIfPresent(Int.self, forKey: .layer)
        effectIndex = try c.decodeIfPresent(Int.self, forKey: .effectIndex)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        sourceSize = try c.decodeIfPresent([Double].self, forKey: .sourceSize)
        adjustment = try c.decodeIfPresent(Bool.self, forKey: .adjustment) ?? false
    }
}

/// What the on-preview tool edits: a graphic layer, a clip's Motion, and (later tasks) a mask or an effect point.
enum VideoPreviewTarget: Equatable {
    case layer(clip: Int64, layer: Int)
    case clip(Int64)
    case mask(clip: Int64, effect: Int, mask: Int)
    case point(clip: Int64, effect: Int, param: String)

    /// A mask or an effect point: drawn and edited through its clip's matrix, in source pixels.
    var isShape: Bool {
        switch self {
        case .mask, .point: true
        case .layer, .clip: false
        }
    }

    var clip: Int64 {
        switch self {
        case let .layer(clip, _), let .clip(clip), let .mask(clip, _, _), let .point(clip, _, _): clip
        }
    }

    func matches(_ item: VideoOverlayItem) -> Bool {
        switch self {
        case let .layer(clip, layer): item.isLayer && item.clip == clip && item.layer == layer
        case let .clip(clip): !item.isLayer && item.clip == clip
        case .mask, .point: false
        }
    }
}

/// The property a preview gesture edits (also the engine parameter name).
enum VideoTransformKind: String, Equatable {
    case position, scale, rotation
}

enum VideoTransformValue: Equatable {
    case point(CGPoint)
    case number(Double)
}

/// A preview gesture in progress: only the outline moves (`quad`, sequence px); release commits `value` once.
struct VideoPreviewDrag: Equatable {
    let item: VideoOverlayItem
    let kind: VideoTransformKind
    /// The revision the overlays were read at: any other revision on release cancels the gesture.
    let revision: VideoJSON
    let start: CGPoint
    var last: CGPoint
    /// The unwrapped running rotation (VideoPreviewGeometry.rotationStep's contract).
    var rotationTotal = 0.0
    var quad: [CGPoint]
    var value: VideoTransformValue
    var guides: [VideoGuide] = []
}

/// One touch on the monitor: a tap until it moves past `VideosModel.previewTapSlop`, then (maybe) a drag.
struct VideoPreviewTouch: Equatable {
    let start: CGPoint
    var moved = false
    /// Playback started or the project changed under the gesture: the rest of this touch does nothing.
    var cancelled = false
}

/// The outline a committed gesture left, kept until the overlays of the next revision arrive.
struct VideoPreviewHeld: Equatable {
    let target: VideoPreviewTarget
    let quad: [CGPoint]
    let revision: VideoJSON
}

/// Engine calls the preview tools make; a unit test swaps in a recorder.
struct VideoPreviewCalls {
    var overlays: @MainActor (_ time: Int64) async throws -> VideoJSON
    var run: @MainActor (_ steps: [(id: String, params: [String: VideoJSON])]) -> Void
}

// MARK: - On-preview handles (V3): overlays, selection, move / scale / rotate, keyframe diamond

extension VideosModel {
    /// Movement below this (points) is a tap.
    static let previewTapSlop = 6.0
    /// A second tap this soon (and near) toggles play / pause.
    static let previewDoubleTap = 0.3
    static let previewDoubleTapDistance = 44.0

    /// The selected item as the overlays list it now (nil while it is not on the picture).
    var previewItem: VideoOverlayItem? {
        guard let previewTarget else { return nil }
        return overlays.first { previewTarget.matches($0) }
    }

    /// Handles show: an item is selected on the picture and the player is paused.
    /// Not while a scrub frame shows, nor until the overlays are read at the new playhead: the box never lags behind a
    /// scrub (it would sit where the item was at the old frame).
    var previewToolActive: Bool {
        previewTarget != nil && !isPlaying && samplingID == nil && scrubImage == nil && overlayKey?.time == snapshot["sequence"]["playhead"].int
            && (previewItem != nil || previewClipItem != nil)
    }

    /// The overlays at the paused playhead (host op `overlays`), cached by (revision, playhead). Never while playing.
    func refreshOverlays() async {
        guard !isPlaying else { return }
        let revision = snapshot["revision"], time = snapshot["sequence"]["playhead"].int
        let key = VideoOverlayKey(revision: revision, time: time)
        guard key != overlayKey, key != overlayFetching else { return }
        overlayFetching = key
        defer { if overlayFetching == key { overlayFetching = nil } }
        let reply: VideoJSON?
        if let calls = previewCalls { reply = try? await calls.overlays(time) }
        else { reply = try? await worker.host(["op": .string("overlays"), "time": .integer(time)]) }
        // Decoded off the main actor: a big project lists many items.
        let decoded: [VideoOverlayItem]? = if let reply {
            await Task.detached { () -> [VideoOverlayItem]? in
                guard let data = try? reply["items"].data() else { return nil }
                return try? JSONDecoder().decode([VideoOverlayItem].self, from: data)
            }.value
        } else { nil }
        // A newer state arrived meanwhile (or playback started): its own refresh follows.
        guard let reply, let items = decoded, !isPlaying, snapshot["revision"] == revision, snapshot["sequence"]["playhead"].int == time
        else { return }
        let frame = reply["frame"].array
        overlayFrame = frame.count == 2 ? CGSize(width: frame[0].double, height: frame[1].double)
            : CGSize(width: snapshot["sequence"]["settings"]["width"].double, height: snapshot["sequence"]["settings"]["height"].double)
        overlays = items
        overlayKey = key
        if previewHeld?.revision != revision { previewHeld = nil }
        syncPreviewTargetToSelection()
        // The field being typed follows its title's new box (the text grows as it is sent).
        if let target = titleEditing?.target, let item = items.first(where: { $0.isLayer && $0.clip == target.clip && $0.layer == target.layer }) {
            titleEditing?.quad = item.quad
        }
    }

    /// Spec §4.3: a clip selected on the timeline shows its handles. When the timeline's selection changes to one clip, the
    /// preview selects it too (its first title layer for a title clip), so the handles, the diamond and the context bar
    /// act on the same clip; when it is cleared, so is the preview's. Only a change counts: a tap on empty picture still
    /// clears the preview's target while the timeline keeps its clip, and the selection a project opens with is the
    /// starting point (nothing shows until the person picks something). A mask or point target, or a title being typed,
    /// is left alone.
    func syncPreviewTargetToSelection() {
        let current = selection
        guard current != previewSeenSelection else { return }
        let first = previewSeenSelection == nil
        previewSeenSelection = current
        guard !first, previewTarget?.isShape != true, titleEditing == nil else { return }
        if current.count == 1, let id = current.first {
            guard previewTarget?.clip != id else { return }
            if let title = firstTitle(in: snapshotClip(id)) { previewTarget = .layer(clip: id, layer: title.layer) } else { previewTarget = .clip(id) }
            previewProperty = .position
        } else if current.isEmpty, previewTarget != nil {
            previewTarget = nil
        }
    }

    /// A clip tile tapped (or activated with VoiceOver): an explicit pick, so the preview follows it even when it already
    /// was the selection (the one a project opens with, or one whose handles a tap on empty picture put away). The next
    /// sync is forced by a seen selection that matches nothing; the opening baseline (nil) is never used for this.
    func selectFromTimeline(_ clip: VideoJSON) {
        afterSettlingTitle { [weak self] in
            guard let self else { return }
            self.previewSeenSelection = []
            let steps = [(id: "timeline.select", params: ["clips": VideoJSON.array([clip])])]
            if let calls = self.previewCalls { calls.run(steps); return }
            self.run(steps[0].id, steps[0].params)
        }
    }

    /// After every refresh: a revision change cancels a gesture in progress (no commit), then the overlays follow.
    func previewSnapshotChanged() async {
        cancelPreviewGestureIfStale()
        await refreshOverlays()
    }

    /// `update()`'s hook: the same check, with the overlay read started after it, so it never holds the edit's `busy`.
    func previewSnapshotChangedLater() {
        cancelPreviewGestureIfStale()
        Task { [weak self] in await self?.refreshOverlays() }
    }

    private func cancelPreviewGestureIfStale() {
        // The title being typed is gone (an undo, the agent): there is nothing left to write the text to.
        if let target = titleEditing?.target, snapshot["sequence"] != .null, titleEffectIndex(target) == nil {
            titleDebounceTask?.cancel(); titleDebounceTask = nil; titleEditing = nil
        }
        // The model's own commit or select landing does not count (N3): only another edit cancels a live gesture.
        if let drag = previewDrag, !previewStands(drag.revision) { cancelPreviewGesture() }
        if let shape = previewShape, !previewStands(shape.revision) { cancelPreviewGesture() }
        if let held = previewShapeHeld, held.revision != snapshot["revision"] { previewShapeHeld = nil }
    }

    /// Drops the gesture in progress without committing; the rest of the touch does nothing.
    func cancelPreviewGesture() {
        previewDrag = nil
        previewShape = nil
        if previewTouch != nil { previewTouch?.cancelled = true }
    }

    func resetPreview() {
        cancelPreviewGesture(); previewTouch = nil; previewSelectTask?.cancel(); previewSelectTask = nil
        overlays = []; overlayKey = nil; previewTarget = nil; previewHeld = nil; previewSeenSelection = nil; previewProperty = .position; previewLastTap = nil
        previewShapeHeld = nil; previewMaskVertex = nil; previewPointValues = [:]
        previewEditTask?.cancel(); previewEditTask = nil; titleDebounceTask?.cancel(); titleDebounceTask = nil
        titleEditing = nil; titlePanelTarget = nil; titleStep = nil; titleSeeds = [:]; transitionPanelTarget = nil; timelineRipple = false
        clipMenu = nil; trimRow = nil; clipboardFilled = false; previewHolding = false; previewHoldDragged = false; clipActionPending = false
        titlePendingWrite?.task.cancel(); titlePendingWrite = nil
        // Every open, create and close starts the engine's revisions at 1 again: an earlier project's run means nothing.
        ownRevisions = VideoOwnRevisions(); previewCommitsPending = 0
    }

    // MARK: Mapping

    func previewPicture(_ size: CGSize) -> CGRect { VideoPreviewGeometry.pictureRect(view: size, frame: overlayFrame) }
    func previewViewQuad(_ quad: [CGPoint], _ size: CGSize) -> [CGPoint] {
        quad.map { VideoPreviewGeometry.toView($0, view: size, frame: overlayFrame) }
    }
    /// The outline to draw for the selected item: the live drag, else a just-committed one, else the overlays'.
    var previewQuad: [CGPoint]? {
        if let previewDrag { return previewDrag.quad }
        guard let item = previewItem else { return nil }
        if let previewHeld, previewHeld.target == previewTarget { return previewHeld.quad }
        return item.quad
    }
    private var overlaysFresh: Bool {
        overlayKey == VideoOverlayKey(revision: snapshot["revision"], time: snapshot["sequence"]["playhead"].int)
    }

    // MARK: Touches

    func previewTouchBegan(at point: CGPoint, in size: CGSize) {
        previewTouch = VideoPreviewTouch(start: point)
        previewDrag = nil; previewShape = nil
        // Not while a commit is on its way (M1): its outline holds, so no drag can start from the overlays it is about to
        // replace (a second drag of the same item would write over the first one's value).
        if previewHeld != nil, !busy, previewCommitsPending == 0 { previewHeld = nil }
        if previewShapeHeld != nil, !busy, previewCommitsPending == 0 { previewShapeHeld = nil }
    }

    func previewTouchMoved(to point: CGPoint, in size: CGSize) {
        guard var touch = previewTouch, !touch.cancelled else { return }
        if previewDrag == nil, previewShape == nil {
            guard !touch.moved, hypot(point.x - touch.start.x, point.y - touch.start.y) >= Self.previewTapSlop else { return }
            touch.moved = true; previewTouch = touch
            previewHoldDragged = true
            // A drag outside the title being typed ends the typing; the rest of this touch does nothing.
            if titleEditing?.inline == true { endTitleEditing(); previewTouch?.cancelled = true; return }
            guard !isPlaying, samplingID == nil, previewHeld == nil, previewShapeHeld == nil, overlaysFresh else { return }
            // A mask or point target edits only that (layers and clips are not hit while it shows).
            if previewTarget?.isShape == true {
                guard let shape = beginShapeDrag(at: touch.start, in: size) else { return }
                previewShape = shape
            } else {
                guard let drag = beginPreviewDrag(at: touch.start, in: size) else { return }
                previewSelectTask?.cancel(); previewSelectTask = nil
                previewDrag = drag
            }
        }
        if previewShape != nil { updateShapeDrag(to: point) } else { updatePreviewDrag(to: point, in: size) }
    }

    func previewTouchEnded(at point: CGPoint, in size: CGSize) {
        guard let touch = previewTouch else { return }
        previewTouch = nil
        guard !touch.cancelled else { previewDrag = nil; previewShape = nil; return }
        if previewShape != nil { finishShapeDrag(); return }
        if previewDrag != nil { finishPreviewDrag(); return }
        if !touch.moved { previewTap(at: touch.start, in: size) }
    }

    /// A single tap selects at once (the timeline selection follows a moment later); a second tap within 0.3 s toggles
    /// play / pause and puts the first tap's selection back. A tap on a title that is already selected starts typing it
    /// once the double-tap window passes with no second tap (so the first tap of a double tap never opens the field).
    /// While a title is typed on the preview, a tap outside its field ends the typing and does nothing else.
    func previewTap(at point: CGPoint, in size: CGSize) {
        // The lift of a hold (its menu) is not a tap.
        if previewHolding { return }
        if titleEditing?.inline == true { endTitleEditing(); previewLastTap = nil; return }
        previewEditTask?.cancel(); previewEditTask = nil
        let now = Date()
        if let last = previewLastTap, now.timeIntervalSince(last.date) <= Self.previewDoubleTap,
           hypot(point.x - last.point.x, point.y - last.point.y) <= Self.previewDoubleTapDistance {
            previewLastTap = nil
            previewSelectTask?.cancel(); previewSelectTask = nil
            if !isPlaying { previewTarget = last.target }
            togglePlay()
            return
        }
        previewLastTap = (now, point, previewTarget)
        guard !isPlaying, samplingID == nil else { return }
        if previewTarget?.isShape == true { shapeTap(at: point, in: size); return }
        // The overlays are still the last frame's (a frame step, an edit): selecting from them could pick an item that is no
        // longer there. The tap only counts toward a double tap.
        guard overlaysFresh else { return }
        let items = previewItems
        guard let index = VideoPreviewGeometry.hit(point, quads: items.map { previewViewQuad($0.quad, size) }, picture: previewPicture(size)) else {
            previewTarget = nil
            return
        }
        let item = items[index]
        let reselected = previewTarget == item.target
        previewTarget = item.target
        previewProperty = .position
        if Self.isTitle(item), let layer = item.layer {
            let target = VideoTitleTarget(clip: item.clip, layer: layer)
            // The open Title panel follows the title chosen on the preview.
            if titlePanelOpen { titlePanelTarget = target }
            if reselected { scheduleTitleTyping(target, text: item.text ?? "") }
        }
        guard !selection.contains(item.clip) else { return }
        previewSelectTask?.cancel()
        let steps = [(id: "timeline.select", params: ["clips": VideoJSON.array([.integer(item.clip)])])]
        previewSelectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.previewDoubleTap))
            guard let self, !Task.isCancelled else { return }
            self.previewSelectTask = nil
            self.runPreviewSteps(steps)
        }
    }

    /// Typing starts when the double-tap window closes with the title still selected, paused and fresh.
    private func scheduleTitleTyping(_ target: VideoTitleTarget, text: String) {
        previewEditTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.previewDoubleTap))
            guard let self, !Task.isCancelled else { return }
            self.previewEditTask = nil
            guard self.previewTarget == .layer(clip: target.clip, layer: target.layer), !self.isPlaying, self.samplingID == nil,
                  self.titleEditing == nil else { return }
            self.beginTitleTyping(target, text: text, inline: true)
        }
    }

    /// What a touch can take: beside an open form its own clip alone, but for a title's or a transition's settings, which
    /// follow what is chosen on the picture.
    private var previewItems: [VideoOverlayItem] {
        let own = formOpen && !titlePanelOpen && !transitionPanelOpen
        return overlays.filter { !$0.adjustment && (!own || selection.contains($0.clip)) }
    }

    private var selection: [Int64] { snapshot["sequence"]["selection"].array.map(\.int) }

    /// The drag a touch at `start` grabs: the selected item's corner (scale), knob (rotate) or inside (move), else the
    /// item under it (selected and moved). Locked layers and adjustment clips are never transformed.
    private func beginPreviewDrag(at start: CGPoint, in size: CGSize) -> VideoPreviewDrag? {
        var grabbed: (VideoOverlayItem, VideoTransformKind)?
        if let item = previewItem, !item.locked {
            let quad = previewViewQuad(item.quad, size)
            if let handle = VideoPreviewGeometry.handle(at: start, quad: quad), handle == .rotate || previewScalable(item) {
                grabbed = (item, handle == .rotate ? .rotation : .scale)
            } else if VideoPreviewGeometry.hit(start, quads: [quad], picture: previewPicture(size)) == 0 {
                grabbed = (item, .position)
            }
        }
        if grabbed == nil {
            let items = previewItems
            guard let index = VideoPreviewGeometry.hit(start, quads: items.map { previewViewQuad($0.quad, size) }, picture: previewPicture(size)),
                  !items[index].locked else { return nil }
            grabbed = (items[index], .position)
            previewTarget = items[index].target
        }
        guard let (item, kind) = grabbed else { return nil }
        let value: VideoTransformValue = switch kind {
        case .position: .point(item.position)
        case .scale: .number(item.scale)
        case .rotation: .number(item.rotation)
        }
        return VideoPreviewDrag(item: item, kind: kind, revision: snapshot["revision"], start: start, last: start, quad: item.quad, value: value)
    }

    private func updatePreviewDrag(to point: CGPoint, in size: CGSize) {
        guard var drag = previewDrag else { return }
        let item = drag.item, picture = previewPicture(size)
        let fit = overlayFrame.width > 0 ? Double(picture.width / overlayFrame.width) : 0
        guard fit > 0 else { return }
        let pivot = VideoPreviewGeometry.toView(item.pivot, view: size, frame: overlayFrame)
        switch drag.kind {
        case .position:
            let raw = CGPoint(x: point.x - drag.start.x, y: point.y - drag.start.y)
            let (delta, guides) = VideoPreviewGeometry.snapMove(quad: previewViewQuad(item.quad, size), delta: raw, picture: picture)
            drag.value = .point(VideoPreviewGeometry.moveValue(position: item.position, viewDelta: delta, parent: item.parent, view: size, frame: overlayFrame))
            drag.quad = item.quad.map { CGPoint(x: Double($0.x) + Double(delta.x) / fit, y: Double($0.y) + Double(delta.y) / fit) }
            drag.guides = guides
        case .scale:
            let scale = VideoPreviewGeometry.scale(from: drag.start, to: point, pivot: pivot, startScale: item.scale)
            let k = item.scale > 0 ? scale / item.scale : 1
            drag.value = .number(scale)
            drag.quad = item.quad.map { CGPoint(x: Double(item.pivot.x) + Double($0.x - item.pivot.x) * k, y: Double(item.pivot.y) + Double($0.y - item.pivot.y) * k) }
        case .rotation:
            drag.rotationTotal += VideoPreviewGeometry.rotationStep(previous: drag.last, now: point, pivot: pivot)
            let angle = VideoPreviewGeometry.snapRightAngle(item.rotation + drag.rotationTotal)
            drag.value = .number(angle)
            drag.quad = Self.rotated(item.quad, by: angle - item.rotation, about: item.pivot, parent: item.parent)
        }
        drag.last = point
        previewDrag = drag
    }

    /// `quad` turned by `degrees` (clockwise, y down) about `pivot`, in the item's parent space (so a squashed graphic
    /// canvas turns its layer as the engine will).
    static func rotated(_ quad: [CGPoint], by degrees: Double, about pivot: CGPoint, parent: VideoAffine) -> [CGPoint] {
        guard let inverse = parent.inverted() else { return quad }
        let c = inverse.apply(pivot), r = degrees * .pi / 180, cosR = cos(r), sinR = sin(r)
        return quad.map { p in
            let l = inverse.apply(p), dx = Double(l.x - c.x), dy = Double(l.y - c.y)
            return parent.apply(CGPoint(x: Double(c.x) + cosR * dx - sinR * dy, y: Double(c.y) + sinR * dx + cosR * dy))
        }
    }

    private func finishPreviewDrag() {
        guard let drag = previewDrag else { return }
        previewDrag = nil
        // The project changed under the gesture, or playback started: nothing is written.
        guard previewStands(drag.revision), !isPlaying else { return }
        let unchanged: Bool = switch (drag.kind, drag.value) {
        case let (.position, .point(p)): abs(p.x - drag.item.position.x) < 1e-6 && abs(p.y - drag.item.position.y) < 1e-6
        case let (.scale, .number(s)): abs(s - drag.item.scale) < 1e-6
        case let (.rotation, .number(r)): abs(r - drag.item.rotation) < 1e-6
        default: true
        }
        guard !unchanged else { return }
        previewHeld = VideoPreviewHeld(target: drag.item.target, quad: drag.quad, revision: drag.revision)
        commitTransform(drag.item, kind: drag.kind, value: drag.value, revision: drag.revision)
    }

    /// One engine command for one gesture (one undo step); the clip is selected after it when it was not yet.
    /// Not written (dropped, refused or failed): the moved outline is put back.
    func commitTransform(_ item: VideoOverlayItem, kind: VideoTransformKind, value: VideoTransformValue, revision: VideoJSON? = nil) {
        guard let command = Self.transformCommand(item, kind: kind, value: value) else { return }
        previewProperty = kind
        var steps = [command]
        if !selection.contains(item.clip) { steps.append((id: "timeline.select", params: ["clips": .array([.integer(item.clip)])])) }
        let held = previewHeld
        runPreviewSteps(steps, revision: revision) { [weak self] landed in
            guard let self, !landed, self.previewHeld == held else { return }
            self.previewHeld = nil
        }
    }

    /// The command a gesture's value commits. Layers: `graphics.set` (a non-uniform layer keeps its width-to-height
    /// ratio: both scales take the same factor). Clips: `effects.setParam` on Motion. The engine writes a keyframe at the
    /// playhead when the property is animated, a static value otherwise.
    static func transformCommand(_ item: VideoOverlayItem, kind: VideoTransformKind, value: VideoTransformValue) -> (id: String, params: [String: VideoJSON])? {
        let json: VideoJSON
        switch (kind, value) {
        case let (.position, .point(p)): json = .array([.number(Double(p.x)), .number(Double(p.y))])
        case let (.scale, .number(s)), let (.rotation, .number(s)): json = .number(s)
        default: return nil
        }
        guard item.isLayer else {
            return ("effects.setParam", ["clip": .integer(item.clip), "effect": .string("motion"), "param": .string(kind.rawValue), "value": json])
        }
        var props: [String: VideoJSON] = [kind.rawValue: json]
        if kind == .scale, case let .number(s) = value, abs(item.scale - item.scaleWidth) > 1e-9, item.scale > 0 {
            let k = s / item.scale
            // FilmCraft's layer parameter is `scale_width` (graphics.set maps no camel-case name for it).
            props = ["scale": .number(item.scale * k), "scale_width": .number(item.scaleWidth * k)]
        }
        return ("graphics.set", ["clip": .integer(item.clip), "layer": .integer(Int64(item.layer ?? 0)), "props": .object(props)])
    }

    /// A gesture's value computed at `revision` still stands: the project moved on since only by the model's own commands
    /// (its commits, its deferred `timeline.select`, a title's settle), never by another edit (N2, N3).
    func previewStands(_ revision: VideoJSON) -> Bool { ownRevisions.stands(revision, current: snapshot["revision"]) }

    /// Runs the preview's commands once a title being typed is written and the model is free.
    /// `revision`: the revision a gesture's value was computed at. Its absolute value would overwrite whatever another edit
    /// (the agent) did meanwhile, so the steps are dropped when the revision moved while they waited, unless only the
    /// model's own commands moved it (`previewStands`: the title's own text, its own last commit or select). The base is
    /// that own revision, never the snapshot's read after the queue drains. `done(false)`: nothing was written (dropped,
    /// refused or failed).
    func runPreviewSteps(_ steps: [(id: String, params: [String: VideoJSON])], revision: VideoJSON? = nil, done: (@MainActor (Bool) -> Void)? = nil) {
        guard !steps.isEmpty else { done?(false); return }
        // A gesture's commit is pending until `done` (the outline it left holds meanwhile: `previewTouchBegan`).
        let gesture = revision != nil
        if gesture { previewCommitsPending += 1 }
        let finish: @MainActor (Bool) -> Void = { [weak self] landed in
            if gesture, let self { self.previewCommitsPending = max(0, self.previewCommitsPending - 1) }
            done?(landed)
        }
        let settled = settleTitle()
        let go: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            if let calls = self.previewCalls {
                if let revision, !self.previewStands(revision) { finish(false); return }
                calls.run(steps); finish(true); return
            }
            Task { [weak self] in
                // A refresh may still be running (the tap's selection, the last commit): wait for it, never drop the edit.
                while let self, self.busy, self.open { try? await Task.sleep(for: .milliseconds(30)) }
                guard let self, self.open else { finish(false); return }
                if let revision, !self.previewStands(revision) { finish(false); return }
                let before = self.snapshot["revision"]
                let work = steps.count == 1 ? self.run(steps[0].id, steps[0].params) : self.runAll(steps)
                await work?.value
                finish(self.snapshot["revision"] != before)
            }
        }
        if settled { afterTitleCommands(go) } else { go() }
    }

    /// Corners scale the item: always for a layer (both scales take one factor); for a clip only while its Motion has
    /// Uniform Scale on, since one `scale` command cannot keep a separate width.
    func previewScalable(_ item: VideoOverlayItem) -> Bool {
        if item.isLayer { return true }
        guard abs(item.scale - item.scaleWidth) < 1e-9 else { return false }
        let clip = snapshotClip(item.clip)
        let motion = clip["effects"].array.first { $0["effect"].text == "motion" }
        return motion?["params"]["uniform_scale"]["value"] != .bool(false)
    }

    // MARK: Chip and keyframe diamond

    /// `W × H px` (the outline's bounding size in sequence px), `50%` while scaling, `45°` while rotating.
    var previewChip: String? {
        guard let quad = previewQuad, !quad.isEmpty else { return nil }
        if let drag = previewDrag, case let .number(n) = drag.value {
            switch drag.kind {
            case .scale: return (n / 100).formatted(.percent.precision(.fractionLength(0)))
            case .rotation: return Measurement(value: n.rounded(), unit: UnitAngle.degrees)
                    .formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0))))
            case .position: break
            }
        }
        let xs = quad.map(\.x), ys = quad.map(\.y)
        let w = Int(((xs.max() ?? 0) - (xs.min() ?? 0)).rounded()), h = Int(((ys.max() ?? 0) - (ys.min() ?? 0)).rounded())
        return EditorTransformBox.sizeChip(width: w, height: h)
    }

    /// The property the diamond toggles: the one the current (or last) gesture edits, position by default.
    var previewKeyframeProperty: VideoTransformKind { previewDrag?.kind ?? previewProperty }

    /// The selected item's clip in the snapshot.
    func snapshotClip(_ clip: Int64) -> VideoJSON {
        snapshot["sequence"]["video"].array.flatMap { $0["items"].array }.first { $0["clip"].int == clip } ?? .null
    }

    private func keyframeEffect(_ item: VideoOverlayItem, clip: VideoJSON) -> Int? {
        if let index = item.effectIndex { return index }
        return clip["effects"].array.firstIndex { $0["effect"].text == "motion" }
    }

    /// The clip's media time at the playhead (keyframes are stored in media ticks).
    static func mediaTime(clip: VideoJSON, playhead: Int64) -> Int64 {
        let speed = abs(clip["speed"] == .null ? 1 : clip["speed"].double)
        let scaled = Int64((Double(playhead - clip["start"].int) * speed).rounded())
        if clip["reverse"].flag { return clip["sourceIn"].int + Int64((Double(clip["duration"].int) * speed).rounded()) - scaled - 1 }
        return clip["sourceIn"].int + scaled
    }

    /// The diamond is filled: the property has a keyframe at the playhead.
    var previewHasKeyframe: Bool {
        guard let item = previewItem else { return false }
        let clip = snapshotClip(item.clip)
        guard let effect = keyframeEffect(item, clip: clip), clip["effects"].array.indices.contains(effect) else { return false }
        let points = clip["effects"].array[effect]["params"][previewKeyframeProperty.rawValue]["points"].array
        let time = Self.mediaTime(clip: clip, playhead: snapshot["sequence"]["playhead"].int)
        let tolerance = max(1, ticksPerFrame / 2)
        return points.contains { abs($0["time"].int - time) < tolerance }
    }

    /// Adds (or removes) a keyframe at the playhead for the property the last gesture edited.
    func togglePreviewKeyframe() {
        guard let item = previewItem, !item.locked else { return }
        let effect: VideoJSON = item.effectIndex.map { .integer(Int64($0)) } ?? .string("motion")
        var params = [previewKeyframeProperty.rawValue]
        // A layer scaled apart in width keys its width too, so the pair keeps animating together (two commands: a
        // tap, not a gesture).
        if previewKeyframeProperty == .scale, item.isLayer, abs(item.scale - item.scaleWidth) > 1e-9 { params.append("scale_width") }
        runPreviewSteps(params.map { (id: "effects.addKeyframe", params: ["clip": .integer(item.clip), "effect": effect, "param": .string($0)]) })
    }
}

/// The revisions the model's own commands produced, as one unbroken run `from...to`: the engine counts one revision
/// per command, so a command that moved the revision by exactly one was the model's alone. A gesture computed at any
/// revision of the run still stands at its end (N2, N3); anything else (the agent's edit) breaks the run.
///
/// The engine contract this rests on (`src/shared/core/videos/src/workspace.rs`): `Workspace::execute` moves the revision
/// by exactly one per command, `Workspace::open` starts it at 1 (so the run is cleared on every open, create and close:
/// `resetPreview`), and a job finishing (`poll_jobs`) or a History jump bumps it without a noted command, which breaks
/// the run: a gesture across one drops (the safe direction).
struct VideoOwnRevisions: Equatable {
    private(set) var from: Int64?
    private(set) var to: Int64?

    /// The model's own command took the project from `before` to `after`.
    mutating func note(before: VideoJSON, after: VideoJSON) {
        guard case .integer(let b) = before, case .integer(let a) = after, a == b + 1 else { return }
        if to == b, from != nil { to = a } else { from = b; to = a }
    }

    /// A value computed at `revision` still stands at `current`: the same revision, or one inside the run when the run
    /// ends at `current` (only the model's own commands moved it since).
    func stands(_ revision: VideoJSON, current: VideoJSON) -> Bool {
        if revision == current { return true }
        guard case .integer(let r) = revision, case .integer(let c) = current, let from, let to else { return false }
        return (from...to).contains(r) && to == c
    }
}

struct VideoOverlayKey: Equatable {
    let revision: VideoJSON
    let time: Int64
}
