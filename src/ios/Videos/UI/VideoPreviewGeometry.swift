import CoreGraphics
import Foundation

/// A 2-D affine transform as the adapter's `overlays` op writes it, `[a, b, c, d, tx, ty]`:
/// x' = a·x + c·y + tx, y' = b·x + d·y + ty.
struct VideoAffine: Equatable {
    var a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double

    static let identity = VideoAffine(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

    init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }

    /// Reads the 6-number array; anything shorter is the identity.
    init(json: [Double]) {
        guard json.count >= 6 else { self = .identity; return }
        self.init(a: json[0], b: json[1], c: json[2], d: json[3], tx: json[4], ty: json[5])
    }

    func apply(_ p: CGPoint) -> CGPoint {
        let x = Double(p.x), y = Double(p.y)
        return CGPoint(x: a * x + c * y + tx, y: b * x + d * y + ty)
    }

    /// The linear part only (no translation), for deltas.
    func applyVector(_ p: CGPoint) -> CGPoint {
        let x = Double(p.x), y = Double(p.y)
        return CGPoint(x: a * x + c * y, y: b * x + d * y)
    }

    /// Nil when the matrix is singular (a zero scale).
    func inverted() -> VideoAffine? {
        let det = a * d - b * c
        guard abs(det) >= 1e-12, det.isFinite else { return nil }
        let ia = d / det, ib = -b / det, ic = -c / det, id = a / det
        return VideoAffine(a: ia, b: ib, c: ic, d: id, tx: -(ia * tx + ic * ty), ty: -(ib * tx + id * ty))
    }
}

/// On-preview transform handles, in the order `VideoPreviewGeometry.handles` lists them.
enum VideoHandle: String, CaseIterable {
    case topLeft, topRight, bottomRight, bottomLeft, rotate
}

/// A snap guide line in view space.
enum VideoGuide: Equatable {
    case vertical(Double)
    case horizontal(Double)
}

/// Pure preview geometry for on-preview handles: picture fit, view ↔ sequence mapping, hit testing, handle placement,
/// move snapping and the move/scale/rotate values a drag produces. Shared with Android (VideoPreviewGeometry.kt) through
/// src/shared/videos/ui/preview-geometry-cases.json. View space is screen points, sequence space is frame pixels, y down,
/// degrees clockwise. Scale and rotation turn about the item's `pivot` (where its anchor lands), never the quad centre.
enum VideoPreviewGeometry {
    static let hitSlop = 22.0
    static let knobDistance = 24.0
    static let minHandleSpacing = 24.0
    static let snapThreshold = 6.0
    static let titleSafeInset = 0.1
    static let rightAngleSnap = 3.0
    static let scaleRange = 1.0...10000.0

    // MARK: Picture mapping

    private static func fitScale(view: CGSize, frame: CGSize) -> Double {
        // `> 0` also rejects NaN, so a size that is not laid out yet maps nothing.
        guard frame.width > 0, frame.height > 0, view.width > 0, view.height > 0 else { return 0 }
        return min(Double(view.width / frame.width), Double(view.height / frame.height))
    }

    /// The frame aspect-fit and centred in the view; `.zero` until both sizes are laid out.
    static func pictureRect(view: CGSize, frame: CGSize) -> CGRect {
        let s = fitScale(view: view, frame: frame)
        guard s > 0 else { return .zero }
        let w = Double(frame.width) * s, h = Double(frame.height) * s
        return CGRect(x: (Double(view.width) - w) / 2, y: (Double(view.height) - h) / 2, width: w, height: h)
    }

    static func toView(_ seq: CGPoint, view: CGSize, frame: CGSize) -> CGPoint {
        let s = fitScale(view: view, frame: frame), r = pictureRect(view: view, frame: frame)
        return CGPoint(x: Double(r.minX) + Double(seq.x) * s, y: Double(r.minY) + Double(seq.y) * s)
    }

    /// Nil outside the picture (in the letterbox / pillarbox bars).
    static func toSequence(_ p: CGPoint, view: CGSize, frame: CGSize) -> CGPoint? {
        let s = fitScale(view: view, frame: frame), r = pictureRect(view: view, frame: frame)
        guard s > 0, p.x >= r.minX, p.x <= r.maxX, p.y >= r.minY, p.y <= r.maxY else { return nil }
        return CGPoint(x: Double(p.x - r.minX) / s, y: Double(p.y - r.minY) / s)
    }

    // MARK: Hit testing

    private static func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        Double((a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x))
    }

    private static func contains(_ p: CGPoint, quad: [CGPoint]) -> Bool {
        guard quad.count >= 3 else { return false }
        // A collapsed quad (a zero-size item) contains nothing; it is only hit through the slop distance.
        var area = 0.0
        for i in quad.indices { let a = quad[i], b = quad[(i + 1) % quad.count]; area += Double(a.x * b.y - b.x * a.y) }
        guard abs(area) / 2 > 1e-9 else { return false }
        var pos = false, neg = false
        for i in quad.indices {
            let z = cross(quad[i], quad[(i + 1) % quad.count], p)
            if z > 1e-9 { pos = true } else if z < -1e-9 { neg = true }
        }
        return !(pos && neg)
    }

    private static func distance(_ p: CGPoint, _ q: CGPoint) -> Double { hypot(Double(p.x - q.x), Double(p.y - q.y)) }

    private static func distance(_ p: CGPoint, segment a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y), len2 = dx * dx + dy * dy
        guard len2 > 0 else { return distance(p, a) }
        let t = max(0, min(1, (Double(p.x - a.x) * dx + Double(p.y - a.y) * dy) / len2))
        return hypot(Double(p.x) - (Double(a.x) + t * dx), Double(p.y) - (Double(a.y) + t * dy))
    }

    private static func distance(_ p: CGPoint, outline quad: [CGPoint]) -> Double {
        guard let first = quad.first else { return .infinity }
        guard quad.count > 1 else { return distance(p, first) }
        return quad.indices.map { distance(p, segment: quad[$0], quad[($0 + 1) % quad.count]) }.min() ?? .infinity
    }

    /// The index of the quad under `p` (quads in view space, top-most first): the first that contains it, else the
    /// nearest within `slop`. With `picture`, a tap outside it (in the letterbox / pillarbox bars) hits nothing, since the
    /// preview clips items there.
    static func hit(_ p: CGPoint, quads: [[CGPoint]], slop: Double = hitSlop, picture: CGRect? = nil) -> Int? {
        if let picture, !(p.x >= picture.minX && p.x <= picture.maxX && p.y >= picture.minY && p.y <= picture.maxY) { return nil }
        if let inside = quads.firstIndex(where: { contains(p, quad: $0) }) { return inside }
        var best: (index: Int, distance: Double)?
        for (i, q) in quads.enumerated() {
            let d = distance(p, outline: q)
            if d <= slop, d < (best?.distance ?? .infinity) { best = (i, d) }
        }
        return best?.index
    }

    // MARK: Handles

    private static func length(_ v: CGPoint) -> Double { hypot(Double(v.x), Double(v.y)) }
    private static func scaled(_ v: CGPoint, to l: Double) -> CGPoint {
        let n = length(v); return CGPoint(x: Double(v.x) / n * l, y: Double(v.y) / n * l)
    }

    /// The four corners (spread when the box is too small to grab) and the rotate knob.
    static func handles(quad: [CGPoint]) -> [VideoHandle: CGPoint] {
        guard quad.count == 4 else { return [:] }
        let (tl, tr, br, bl) = (quad[0], quad[1], quad[2], quad[3])
        let c = CGPoint(x: (tl.x + tr.x + br.x + bl.x) / 4, y: (tl.y + tr.y + br.y + bl.y) / 4)
        var corners = quad
        let half = minHandleSpacing / 2
        var u = CGPoint(x: (tr.x - tl.x + br.x - bl.x) / 4, y: (tr.y - tl.y + br.y - bl.y) / 4)
        var v = CGPoint(x: (bl.x - tl.x + br.x - tr.x) / 4, y: (bl.y - tl.y + br.y - tr.y) / 4)
        if length(u) < half || length(v) < half {
            let lu = length(u), lv = length(v)
            if lu < 1e-9, lv < 1e-9 { u = CGPoint(x: half, y: 0); v = CGPoint(x: 0, y: half) }
            else if lu < 1e-9 { v = scaled(v, to: max(lv, half)); u = scaled(CGPoint(x: -v.y, y: v.x), to: half) }
            else if lv < 1e-9 { u = scaled(u, to: max(lu, half)); v = scaled(CGPoint(x: -u.y, y: u.x), to: half) }
            else { u = scaled(u, to: max(lu, half)); v = scaled(v, to: max(lv, half)) }
            corners = [CGPoint(x: c.x - u.x - v.x, y: c.y - u.y - v.y), CGPoint(x: c.x + u.x - v.x, y: c.y + u.y - v.y),
                       CGPoint(x: c.x + u.x + v.x, y: c.y + u.y + v.y), CGPoint(x: c.x - u.x + v.x, y: c.y - u.y + v.y)]
        }
        var closest = Double.infinity
        for i in 0..<4 { for j in (i + 1)..<4 { closest = min(closest, distance(corners[i], corners[j])) } }
        if closest < minHandleSpacing - 1e-9, closest > 1e-9 {
            let k = minHandleSpacing / closest
            corners = corners.map { CGPoint(x: Double(c.x) + Double($0.x - c.x) * k, y: Double(c.y) + Double($0.y - c.y) * k) }
        }
        let m = CGPoint(x: (corners[0].x + corners[1].x) / 2, y: (corners[0].y + corners[1].y) / 2)
        let e = CGPoint(x: corners[1].x - corners[0].x, y: corners[1].y - corners[0].y)
        var n = length(e) > 1e-9 ? scaled(CGPoint(x: e.y, y: -e.x), to: 1) : CGPoint(x: 0, y: -1)
        if Double(n.x * (m.x - c.x) + n.y * (m.y - c.y)) < 0 { n = CGPoint(x: -n.x, y: -n.y) }
        return [.topLeft: corners[0], .topRight: corners[1], .bottomRight: corners[2], .bottomLeft: corners[3],
                .rotate: CGPoint(x: Double(m.x) + Double(n.x) * knobDistance, y: Double(m.y) + Double(n.y) * knobDistance)]
    }

    /// The nearest handle within `slop`, ties in `VideoHandle.allCases` order.
    static func handle(at p: CGPoint, quad: [CGPoint], slop: Double = hitSlop) -> VideoHandle? {
        let points = handles(quad: quad)
        var best: (handle: VideoHandle, distance: Double)?
        for h in VideoHandle.allCases {
            guard let q = points[h] else { continue }
            let d = distance(p, q)
            if d <= slop, d < (best?.distance ?? .infinity) { best = (h, d) }
        }
        return best?.handle
    }

    // MARK: Drag values

    /// Snaps the moved quad's bounding box to the picture's edges and centre lines and the title-safe rect.
    static func snapMove(quad: [CGPoint], delta: CGPoint, picture: CGRect,
                         threshold: Double = snapThreshold) -> (delta: CGPoint, guides: [VideoGuide]) {
        guard !quad.isEmpty else { return (delta, []) }
        let xs = quad.map { Double($0.x) + Double(delta.x) }, ys = quad.map { Double($0.y) + Double(delta.y) }
        let safe = picture.insetBy(dx: picture.width * titleSafeInset, dy: picture.height * titleSafeInset)
        func best(_ points: [Double], _ candidates: [Double]) -> (shift: Double, line: Double)? {
            var found: (shift: Double, line: Double)?
            for p in points { for c in candidates where abs(c - p) <= threshold && abs(c - p) < abs(found?.shift ?? .infinity) {
                found = (c - p, c)
            } }
            return found
        }
        let (minX, maxX, minY, maxY) = (xs.min()!, xs.max()!, ys.min()!, ys.max()!)
        let sx = best([minX, (minX + maxX) / 2, maxX],
                      [picture.minX, picture.midX, picture.maxX, safe.minX, safe.maxX].map { Double($0) })
        let sy = best([minY, (minY + maxY) / 2, maxY],
                      [picture.minY, picture.midY, picture.maxY, safe.minY, safe.maxY].map { Double($0) })
        var guides: [VideoGuide] = []
        if let sx { guides.append(.vertical(sx.line)) }
        if let sy { guides.append(.horizontal(sy.line)) }
        return (CGPoint(x: Double(delta.x) + (sx?.shift ?? 0), y: Double(delta.y) + (sy?.shift ?? 0)), guides)
    }

    /// Uniform scale about the pivot: `startScale · |now − pivot| / |start − pivot|`, clamped to 1…10000.
    static func scale(from start: CGPoint, to now: CGPoint, pivot: CGPoint, startScale: Double) -> Double {
        let d0 = distance(start, pivot)
        let raw = d0 > 1e-9 ? startScale * distance(now, pivot) / d0 : startScale
        return min(max(raw, scaleRange.lowerBound), scaleRange.upperBound)
    }

    /// One drag sample's rotation about the pivot, in degrees clockwise, wrapped to [-180, 180) so the atan2 seam never
    /// jumps a full turn.
    ///
    /// Caller contract: at drag start keep `startRotation` and `total = 0`. On every sample add
    /// `rotationStep(previous: lastPoint, now: point, pivot:)` to `total` (unwrapped, so a drag past a half turn keeps going:
    /// 0 + 190 stays 190, never -170), then show and commit `snapRightAngle(startRotation + total)`. Never feed the snapped
    /// value back into `total`, or the angle sticks at multiples of 90.
    static func rotationStep(previous: CGPoint, now: CGPoint, pivot: CGPoint) -> Double {
        let a0 = atan2(Double(previous.y - pivot.y), Double(previous.x - pivot.x))
        let a1 = atan2(Double(now.y - pivot.y), Double(now.x - pivot.x))
        var step = ((a1 - a0) * 180 / .pi + 180).truncatingRemainder(dividingBy: 360)
        if step < 0 { step += 360 }
        return step - 180
    }

    /// Snaps an absolute rotation to the nearest multiple of 90 when within 3°; any other angle is returned unchanged.
    static func snapRightAngle(_ angle: Double) -> Double {
        let right = (angle / 90).rounded() * 90
        return abs(angle - right) <= rightAngleSnap ? right : angle
    }

    /// The item's new `position` (in its parent's space) after a view-space drag.
    static func moveValue(position: CGPoint, viewDelta: CGPoint, parent: VideoAffine, view: CGSize, frame: CGSize) -> CGPoint {
        let s = fitScale(view: view, frame: frame)
        guard s > 0, let inverse = parent.inverted() else { return position }
        let local = inverse.applyVector(CGPoint(x: Double(viewDelta.x) / s, y: Double(viewDelta.y) / s))
        return CGPoint(x: position.x + local.x, y: position.y + local.y)
    }
}

// MARK: - Masks and effect points

/// A mask's Bézier vertex: `p`, and its tangents relative to `p` (FilmCraft's `in` / `out`).
struct VideoMaskVertex: Equatable {
    var p: CGPoint
    var tIn: CGPoint
    var tOut: CGPoint

    /// `{"p":[x,y],"in":[dx,dy],"out":[dx,dy]}`; a missing tangent is zero.
    init(json: VideoJSON) {
        func point(_ v: VideoJSON) -> CGPoint { let a = v.array; return a.count >= 2 ? CGPoint(x: a[0].double, y: a[1].double) : .zero }
        self.init(p: point(json["p"]), tIn: point(json["in"]), tOut: point(json["out"]))
    }

    init(p: CGPoint, tIn: CGPoint, tOut: CGPoint) { self.p = p; self.tIn = tIn; self.tOut = tOut }

    /// The vertex through `m` (tangents through its linear part, so curves map exactly).
    func mapped(_ m: VideoAffine) -> VideoMaskVertex { VideoMaskVertex(p: m.apply(p), tIn: m.applyVector(tIn), tOut: m.applyVector(tOut)) }
}

/// What a `masks.moveVertex` drag moves (the engine's `handle`).
enum VideoMaskHandle: String, Equatable {
    case point, `in`, out
}

/// What a touch on a mask grabs.
enum VideoMaskHit: Equatable {
    case vertex(Int)
    case tangent(Int, VideoMaskHandle)
    case inside
}

extension VideoPreviewGeometry {
    /// A tangent shorter than this (view points) is not drawn or grabbed: it sits on its vertex.
    static let minTangent = 4.0

    /// Source pixels → view points: the clip's `matrix` (source → sequence px), then the picture fit. Nil before layout or
    /// for a singular matrix's inverse users.
    static func sourceToView(matrix: VideoAffine, view: CGSize, frame: CGSize) -> VideoAffine? {
        let s = fitScale(view: view, frame: frame), r = pictureRect(view: view, frame: frame)
        guard s > 0 else { return nil }
        return VideoAffine(a: matrix.a * s, b: matrix.b * s, c: matrix.c * s, d: matrix.d * s,
                           tx: Double(r.minX) + matrix.tx * s, ty: Double(r.minY) + matrix.ty * s)
    }

    /// The Bézier path through `vertices` (all in one space): segment i runs p[i] → p[i] + out[i] → p[i+1] + in[i+1] → p[i+1].
    static func maskPath(_ vertices: [VideoMaskVertex], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard let first = vertices.first else { return path }
        path.move(to: first.p)
        let count = closed ? vertices.count : vertices.count - 1
        for i in 0..<max(0, count) {
            let a = vertices[i], b = vertices[(i + 1) % vertices.count]
            path.addCurve(to: b.p, control1: CGPoint(x: a.p.x + a.tOut.x, y: a.p.y + a.tOut.y),
                          control2: CGPoint(x: b.p.x + b.tIn.x, y: b.p.y + b.tIn.y))
        }
        if closed { path.closeSubpath() }
        return path
    }

    /// Whether a tangent is long enough to show (view space).
    static func showsTangent(_ t: CGPoint) -> Bool { hypot(Double(t.x), Double(t.y)) >= minTangent }

    /// What a touch at `p` grabs on a mask (view space). The selected vertex's tangent handles come first, then the
    /// vertices, then the inside of a closed path. Overlaps go to the nearer point; a tie to the tangent.
    static func maskHit(_ p: CGPoint, vertices: [VideoMaskVertex], closed: Bool, selected: Int?, slop: Double = hitSlop) -> VideoMaskHit? {
        var tangent: (hit: VideoMaskHit, distance: Double)?
        if let selected, vertices.indices.contains(selected) {
            let v = vertices[selected]
            for (handle, t) in [(VideoMaskHandle.in, v.tIn), (.out, v.tOut)] where showsTangent(t) {
                let d = distance(p, CGPoint(x: v.p.x + t.x, y: v.p.y + t.y))
                if d <= slop, d < (tangent?.distance ?? .infinity) { tangent = (.tangent(selected, handle), d) }
            }
        }
        var vertex: (index: Int, distance: Double)?
        for (i, v) in vertices.enumerated() {
            let d = distance(p, v.p)
            if d <= slop, d < (vertex?.distance ?? .infinity) { vertex = (i, d) }
        }
        if let tangent, tangent.distance <= (vertex?.distance ?? .infinity) { return tangent.hit }
        if let vertex { return .vertex(vertex.index) }
        if closed, vertices.count >= 3, maskPath(vertices, closed: true).contains(p, using: .winding) { return .inside }
        return nil
    }

    /// The point under `p` among `points` (view space): the nearest within `slop`.
    static func nearest(_ p: CGPoint, among points: [CGPoint], slop: Double = hitSlop) -> Int? {
        var best: (index: Int, distance: Double)?
        for (i, q) in points.enumerated() {
            let d = distance(p, q)
            if d <= slop, d < (best?.distance ?? .infinity) { best = (i, d) }
        }
        return best?.index
    }
}
