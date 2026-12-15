import CoreGraphics
import Foundation

/// A mask or effect-point gesture in progress, in the clip's source pixels: only the drawing moves; release commits one
/// command (`masks.moveVertex`, `masks.translate` or `effects.setParam`).
struct VideoShapeDrag: Equatable {
    enum Grab: Equatable {
        /// A mask vertex (`.point`) or one of its tangent handles (`.in` / `.out`).
        case vertex(Int, VideoMaskHandle)
        /// The whole mask (a drag inside its closed path).
        case path
        /// An effect point parameter.
        case point(String)
    }
    let target: VideoPreviewTarget
    let grab: Grab
    /// The revision the gesture began at: any other revision on release cancels it.
    let revision: VideoJSON
    /// The touch's start (view points).
    let start: CGPoint
    /// View points → source pixels (the inverse of the clip matrix and the picture fit).
    let fromView: VideoAffine
    /// Where the grabbed point started (source px): the vertex, the tangent's end, the parameter's value; zero for `.path`.
    let origin: CGPoint
    var delta = CGPoint.zero

    var value: CGPoint { CGPoint(x: origin.x + delta.x, y: origin.y + delta.y) }
}

// MARK: - Masks and effect points on the preview (V3)

extension VideosModel {
    /// The clip a mask or point target belongs to, as the overlays list it now (nil while it is not on the picture).
    var previewClipItem: VideoOverlayItem? {
        guard let target = previewTarget, target.isShape else { return nil }
        return overlays.first { !$0.isLayer && $0.clip == target.clip }
    }

    /// Source pixels → view points for the target's clip (its matrix, then the picture fit).
    func previewSourceToView(_ size: CGSize) -> VideoAffine? {
        guard let item = previewClipItem else { return nil }
        return VideoPreviewGeometry.sourceToView(matrix: item.matrix, view: size, frame: overlayFrame)
    }

    /// Mask controls shows its mask on the preview: the path and its vertices (no vertex selected for a new mask).
    func showMaskOnPreview(clip: Int64, effect: Int, mask: Int) {
        previewShapeOwner = formGeneration
        let target = VideoPreviewTarget.mask(clip: clip, effect: effect, mask: mask)
        guard previewTarget != target else { return }
        cancelPreviewGesture(); previewMaskVertex = nil; previewShapeHeld = nil
        previewTarget = target
    }

    /// Effect controls shows the effect's point parameters as crosshairs; an effect with none shows nothing.
    func showPointsOnPreview(clip: Int64, effect: Int) {
        previewShapeOwner = formGeneration
        let params = previewPointParams(clip: clip, effect: effect)
        guard let first = params.first else { endPreviewShape(); return }
        if case let .point(c, e, p) = previewTarget, c == clip, e == effect, params.contains(p) { return }
        cancelPreviewGesture(); previewShapeHeld = nil
        previewTarget = .point(clip: clip, effect: effect, param: first)
    }

    /// The form of generation `owner` closed: its mask or points go. A shape another form showed since stays.
    func endPreviewShape(owner: Int) {
        guard previewShapeOwner == owner else { return }
        endPreviewShape()
    }

    /// The form that showed a mask or points closed: the preview puts them away.
    func endPreviewShape() {
        previewShapeOwner = nil
        previewPointValues = [:]
        guard previewTarget?.isShape == true else { return }
        cancelPreviewGesture(); previewTarget = nil; previewMaskVertex = nil; previewShapeHeld = nil
    }

    /// The gesture whose drawing shows: the one in progress, else the commit in flight (until the next revision).
    private var previewShapeShown: VideoShapeDrag? {
        if let previewShape { return previewShape }
        if let held = previewShapeHeld, held.revision == snapshot["revision"] { return held }
        return nil
    }

    /// The target mask (source px): `snapshot.masks` at the playhead, with the gesture applied.
    var previewMask: (vertices: [VideoMaskVertex], closed: Bool)? {
        guard case let .mask(clip, effect, mask) = previewTarget,
              let entry = snapshot["masks"]["masks"].array.first(where: { $0["clip"].int == clip && $0["effect"].int == Int64(effect) && $0["mask"].int == Int64(mask) })
        else { return nil }
        let path = entry["path"]
        var vertices = path["vertices"].array.map(VideoMaskVertex.init(json:))
        if let drag = previewShapeShown, drag.target == previewTarget { vertices = Self.applying(drag, to: vertices) }
        return (vertices, path["closed"] == .null || path["closed"].flag)
    }

    /// The vertices after `drag`, as the engine will write them: a tangent drag keeps the opposite tangent mirrored
    /// (`masks.moveVertex` without `breakHandles`).
    static func applying(_ drag: VideoShapeDrag, to vertices: [VideoMaskVertex]) -> [VideoMaskVertex] {
        var vertices = vertices
        switch drag.grab {
        case let .vertex(i, handle) where vertices.indices.contains(i):
            let p = vertices[i].p, to = drag.value
            let t = CGPoint(x: to.x - p.x, y: to.y - p.y), mirror = CGPoint(x: p.x - to.x, y: p.y - to.y)
            switch handle {
            case .point: vertices[i].p = to
            case .in: vertices[i].tIn = t; vertices[i].tOut = mirror
            case .out: vertices[i].tOut = t; vertices[i].tIn = mirror
            }
        case .path:
            for i in vertices.indices { vertices[i].p = CGPoint(x: vertices[i].p.x + drag.delta.x, y: vertices[i].p.y + drag.delta.y) }
        default: break
        }
        return vertices
    }

    /// The effect's point parameters that get a crosshair. Motion's Position is the clip box's; an offset (a point whose
    /// default has no automatic coordinate, such as Move's Offset From) is a distance, not a place on the picture.
    func previewPointParams(clip: Int64, effect: Int) -> [String] {
        let instances = snapshotClip(clip)["effects"].array
        guard instances.indices.contains(effect) else { return [] }
        let id = instances[effect]["effect"].text
        return effectDefinition(id)["paramInfo"].array.filter { Self.isPreviewPoint($0, effect: id) }.map { $0["id"].text }
    }

    static func isPreviewPoint(_ info: VideoJSON, effect: String) -> Bool {
        guard info["type"].text == "point", !(effect == "motion" && info["id"].text == "position") else { return false }
        return !isOffsetPoint(info)
    }

    /// A point parameter that is an offset: FilmCraft gives positions an automatic (NaN, here null) default coordinate.
    static func isOffsetPoint(_ info: VideoJSON) -> Bool {
        let fallback = info["default"].array
        return fallback.count == 2 && !fallback.contains(.null)
    }

    /// A point parameter's value (source px): the gesture's, else the effect form's unsaved edit, else the snapshot's; an
    /// automatic (null) coordinate is the source centre.
    func previewPointValue(_ param: String) -> CGPoint? {
        guard case let .point(clip, effect, _) = previewTarget, let item = previewClipItem else { return nil }
        if let drag = previewShapeShown, drag.target.clip == clip, drag.grab == .point(param) { return drag.value }
        let instances = snapshotClip(clip)["effects"].array
        let stored = previewPointValues[param] ?? (instances.indices.contains(effect) ? instances[effect]["params"][param]["value"] : .null)
        let source = item.sourceSize ?? [Double(overlayFrame.width), Double(overlayFrame.height)]
        let a = stored.array
        func axis(_ i: Int) -> Double { a.indices.contains(i) && a[i] != .null ? a[i].double : (source.indices.contains(i) ? source[i] / 2 : 0) }
        return CGPoint(x: axis(0), y: axis(1))
    }

    /// What a drag that starts at `start` grabs: the selected vertex's tangent, a vertex, the inside of the mask; or the
    /// nearest crosshair (which becomes the point target's parameter).
    func beginShapeDrag(at start: CGPoint, in size: CGSize) -> VideoShapeDrag? {
        guard let target = previewTarget, let toView = previewSourceToView(size), let fromView = toView.inverted() else { return nil }
        let revision = snapshot["revision"]
        func drag(_ target: VideoPreviewTarget, _ grab: VideoShapeDrag.Grab, _ origin: CGPoint) -> VideoShapeDrag {
            VideoShapeDrag(target: target, grab: grab, revision: revision, start: start, fromView: fromView, origin: origin)
        }
        switch target {
        case .mask:
            guard let mask = previewMask,
                  let hit = VideoPreviewGeometry.maskHit(start, vertices: mask.vertices.map { $0.mapped(toView) }, closed: mask.closed, selected: previewMaskVertex)
            else { return nil }
            switch hit {
            case let .vertex(i):
                previewMaskVertex = i
                return drag(target, .vertex(i, .point), mask.vertices[i].p)
            case let .tangent(i, handle):
                let v = mask.vertices[i], t = handle == .in ? v.tIn : v.tOut
                return drag(target, .vertex(i, handle), CGPoint(x: v.p.x + t.x, y: v.p.y + t.y))
            case .inside:
                return drag(target, .path, .zero)
            }
        case let .point(clip, effect, _):
            let params = previewPointParams(clip: clip, effect: effect)
            let values = params.compactMap { previewPointValue($0) }
            guard values.count == params.count, let index = VideoPreviewGeometry.nearest(start, among: values.map(toView.apply)) else { return nil }
            let focused = VideoPreviewTarget.point(clip: clip, effect: effect, param: params[index])
            previewTarget = focused
            return drag(focused, .point(params[index]), values[index])
        case .layer, .clip:
            return nil
        }
    }

    func updateShapeDrag(to point: CGPoint) {
        guard var drag = previewShape else { return }
        drag.delta = drag.fromView.applyVector(CGPoint(x: point.x - drag.start.x, y: point.y - drag.start.y))
        previewShape = drag
    }

    func finishShapeDrag() {
        guard let drag = previewShape else { return }
        previewShape = nil
        // The project changed under the gesture, or playback started: nothing is written.
        guard previewStands(drag.revision), !isPlaying, abs(drag.delta.x) > 1e-6 || abs(drag.delta.y) > 1e-6,
              let command = Self.shapeCommand(drag) else { return }
        previewShapeHeld = drag
        // Not written (dropped, refused or failed): the moved shape is put back.
        runPreviewSteps([command], revision: drag.revision) { [weak self] landed in
            guard let self, !landed, self.previewShapeHeld == drag else { return }
            self.previewShapeHeld = nil
        }
    }

    /// The one command a mask or point gesture commits (source px).
    static func shapeCommand(_ drag: VideoShapeDrag) -> (id: String, params: [String: VideoJSON])? {
        func pair(_ p: CGPoint) -> VideoJSON { .array([.number(Double(p.x)), .number(Double(p.y))]) }
        switch (drag.target, drag.grab) {
        case let (.mask(clip, effect, mask), .vertex(vertex, handle)):
            return ("masks.moveVertex", ["clip": .integer(clip), "effect": .integer(Int64(effect)), "mask": .integer(Int64(mask)),
                                         "vertex": .integer(Int64(vertex)), "handle": .string(handle.rawValue), "to": pair(drag.value)])
        case let (.mask(clip, effect, mask), .path):
            return ("masks.translate", ["clip": .integer(clip), "effect": .integer(Int64(effect)), "mask": .integer(Int64(mask)), "delta": pair(drag.delta)])
        case let (.point(clip, effect, _), .point(param)):
            return ("effects.setParam", ["clip": .integer(clip), "effect": .integer(Int64(effect)), "param": .string(param), "value": pair(drag.value)])
        default:
            return nil
        }
    }

    /// A tap with a mask showing selects the vertex under it (its tangents show) or, elsewhere, none; a tap on a crosshair
    /// focuses its parameter. Layers and clips are not hit.
    func shapeTap(at point: CGPoint, in size: CGSize) {
        guard let toView = previewSourceToView(size) else { return }
        switch previewTarget {
        case .mask:
            guard let mask = previewMask else { return }
            switch VideoPreviewGeometry.maskHit(point, vertices: mask.vertices.map { $0.mapped(toView) }, closed: mask.closed, selected: previewMaskVertex) {
            case let .vertex(i): previewMaskVertex = i
            case .tangent: break
            case .inside, nil: previewMaskVertex = nil
            }
        case let .point(clip, effect, _):
            let params = previewPointParams(clip: clip, effect: effect)
            let values = params.compactMap { previewPointValue($0) }
            if values.count == params.count, let index = VideoPreviewGeometry.nearest(point, among: values.map(toView.apply)) {
                previewTarget = .point(clip: clip, effect: effect, param: params[index])
            }
        default: break
        }
    }
}
