import CoreGraphics
import Foundation

/// Transform-box handles; the order of cases is the order `ImagesCanvasGeometry.handles` returns them in.
enum ImagesHandle: String, CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, rotate

    fileprivate var isCorner: Bool { [.topLeft, .topRight, .bottomRight, .bottomLeft].contains(self) }
    /// Direction of the moved side(s): -1 left/top, +1 right/bottom, 0 untouched axis.
    fileprivate var axes: (x: Double, y: Double) {
        switch self {
        case .topLeft: return (-1, -1)
        case .top: return (0, -1)
        case .topRight: return (1, -1)
        case .right: return (1, 0)
        case .bottomRight: return (1, 1)
        case .bottom: return (0, 1)
        case .bottomLeft: return (-1, 1)
        case .left: return (-1, 0)
        case .rotate: return (0, 0)
        }
    }
}

/// A snap guide line in document pixels. `vertical` lines sit at x = position and run from y `from` to `to`.
struct ImagesGuide: Equatable, Sendable {
    let vertical: Bool
    let position: Double
    let from: Double
    let to: Double
}

/// Pure canvas geometry shared (by `src/shared/images/ui/canvas-geometry-cases.json`) with Android.
/// Document pixels in, y down, angles in degrees clockwise about the rect centre; `scale` = screen points per document pixel.
enum ImagesCanvasGeometry {
    static let minEdgeHandleSide = 16.0
    static let knobDistance = 24.0
    static let hitSlop = 22.0

    private static func rotate(_ p: CGPoint, by degrees: Double, about c: CGPoint) -> CGPoint {
        let r = degrees * .pi / 180, s = sin(r), k = cos(r)
        let dx = Double(p.x - c.x), dy = Double(p.y - c.y)
        return CGPoint(x: Double(c.x) + dx * k - dy * s, y: Double(c.y) + dx * s + dy * k)
    }

    /// Whether `point` is inside `rect` rotated `angle` degrees clockwise about its centre.
    static func contains(_ rect: CGRect, angle: Double, _ point: CGPoint) -> Bool {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = -angle * .pi / 180
        let dx = Double(point.x - c.x), dy = Double(point.y - c.y)
        return rect.contains(CGPoint(x: Double(c.x) + dx * cos(r) - dy * sin(r), y: Double(c.y) + dx * sin(r) + dy * cos(r)))
    }
    /// `visible`: the part of the document the pane shows (inset by a handle); a handle past it is drawn and hit at its
    /// edge instead, so a box wider than the pane keeps every handle on screen and grabbable.
    static func handles(rect: CGRect, angle: Double, scale rawScale: Double, visible: CGRect? = nil) -> [(ImagesHandle, CGPoint)] {
        let scale = rawScale > 0 ? rawScale : 1
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let showEdges = Double(min(rect.width, rect.height)) * scale >= minEdgeHandleSide
        var out: [(ImagesHandle, CGPoint)] = []
        for h in ImagesHandle.allCases {
            if !h.isCorner && h != .rotate && !showEdges { continue }
            let local: CGPoint
            if h == .rotate {
                local = CGPoint(x: rect.midX, y: rect.minY - knobDistance / scale)
            } else {
                let a = h.axes
                local = CGPoint(x: rect.midX + CGFloat(a.x) * rect.width / 2, y: rect.midY + CGFloat(a.y) * rect.height / 2)
            }
            var point = rotate(local, by: angle, about: c)
            if let visible, !visible.isNull, visible.width > 0, visible.height > 0 {
                point = CGPoint(x: min(max(point.x, visible.minX), visible.maxX), y: min(max(point.y, visible.minY), visible.maxY))
            }
            out.append((h, point))
        }
        return out
    }

    static func hit(_ p: CGPoint, rect: CGRect, angle: Double, scale rawScale: Double, visible: CGRect? = nil) -> ImagesHandle? {
        let scale = rawScale > 0 ? rawScale : 1
        let slop = hitSlop / scale
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let local = rotate(p, by: -angle, about: c)
        let inside = rect.insetBy(dx: -1e-9, dy: -1e-9).contains(local)
        let limit = inside ? min(slop / 2, Double(min(rect.width, rect.height)) / 4) : slop
        func priority(_ h: ImagesHandle) -> Int { h == .rotate ? 0 : h.isCorner ? 1 : 2 }
        var best: (ImagesHandle, Double)?
        for (h, q) in handles(rect: rect, angle: angle, scale: scale, visible: visible) {
            let d = hypot(Double(p.x - q.x), Double(p.y - q.y))
            guard d <= limit else { continue }
            if let b = best {
                if d < b.1 - 1e-9 || (abs(d - b.1) <= 1e-9 && priority(h) < priority(b.0)) { best = (h, d) }
            } else { best = (h, d) }
        }
        return best?.0
    }

    static func drag(_ handle: ImagesHandle?, from: CGPoint, to: CGPoint, rect: CGRect, angle: Double, lockAspect: Bool) -> (rect: CGRect, angle: Double) {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        guard let handle else {
            return (rect.offsetBy(dx: to.x - from.x, dy: to.y - from.y), angle)
        }
        if handle == .rotate {
            let a0 = atan2(Double(from.y - c.y), Double(from.x - c.x))
            let a1 = atan2(Double(to.y - c.y), Double(to.x - c.x))
            return (rect, angle + (a1 - a0) * 180 / .pi)
        }
        let lf = rotate(from, by: -angle, about: c), lt = rotate(to, by: -angle, about: c)
        let dx = Double(lt.x - lf.x), dy = Double(lt.y - lf.y)
        let w = max(Double(rect.width), 1e-9), h = max(Double(rect.height), 1e-9)
        let a = handle.axes
        var nw = a.x == 0 ? w : max(1, w + a.x * dx)
        var nh = a.y == 0 ? h : max(1, h + a.y * dy)
        if handle.isCorner && lockAspect {
            let sw = nw / w, sh = nh / h
            let s = max(abs(log(sw)) >= abs(log(sh)) ? sw : sh, 1 / w, 1 / h)
            nw = w * s; nh = h * s
        }
        let minX = a.x > 0 ? Double(rect.minX) : a.x < 0 ? Double(rect.maxX) - nw : Double(rect.minX)
        let minY = a.y > 0 ? Double(rect.minY) : a.y < 0 ? Double(rect.maxY) - nh : Double(rect.minY)
        let localCentre = CGPoint(x: minX + nw / 2, y: minY + nh / 2)
        let world = rotate(localCentre, by: angle, about: c)
        return (CGRect(x: Double(world.x) - nw / 2, y: Double(world.y) - nh / 2, width: nw, height: nh), angle)
    }

    static func snap(_ rect: CGRect, canvas: CGSize, others: [CGRect], scale rawScale: Double, threshold: Double = 6) -> (delta: CGVector, guides: [ImagesGuide]) {
        let scale = rawScale > 0 ? rawScale : 1
        let limit = threshold / scale
        let cw = Double(canvas.width), ch = Double(canvas.height)
        // Candidate = (position, source extent along the other axis).
        var xs: [(Double, Double, Double)] = [(0, 0, ch), (cw / 2, 0, ch), (cw, 0, ch)]
        var ys: [(Double, Double, Double)] = [(0, 0, cw), (ch / 2, 0, cw), (ch, 0, cw)]
        for o in others {
            for x in [o.minX, o.midX, o.maxX] { xs.append((Double(x), Double(o.minY), Double(o.maxY))) }
            for y in [o.minY, o.midY, o.maxY] { ys.append((Double(y), Double(o.minX), Double(o.maxX))) }
        }
        func best(_ points: [Double], _ cands: [(Double, Double, Double)]) -> (delta: Double, cand: (Double, Double, Double))? {
            var out: (Double, (Double, Double, Double))?
            var bestDiff = Double.infinity
            for p in points {
                for cand in cands {
                    let d = abs(cand.0 - p)
                    if d <= limit, d < bestDiff { bestDiff = d; out = (cand.0 - p, cand) }
                }
            }
            return out.map { (delta: $0.0, cand: $0.1) }
        }
        let bx = best([rect.minX, rect.midX, rect.maxX].map(Double.init), xs)
        let by = best([rect.minY, rect.midY, rect.maxY].map(Double.init), ys)
        let dx = bx?.delta ?? 0, dy = by?.delta ?? 0
        let moved = rect.offsetBy(dx: dx, dy: dy)
        var guides: [ImagesGuide] = []
        if let bx {
            guides.append(ImagesGuide(vertical: true, position: bx.cand.0, from: min(Double(moved.minY), bx.cand.1), to: max(Double(moved.maxY), bx.cand.2)))
        }
        if let by {
            guides.append(ImagesGuide(vertical: false, position: by.cand.0, from: min(Double(moved.minX), by.cand.1), to: max(Double(moved.maxX), by.cand.2)))
        }
        return (CGVector(dx: dx, dy: dy), guides)
    }

    static func crop(_ rect: CGRect, canvas: CGSize, aspect: Double?, angle: Double, slide: Bool = false) -> CGRect {
        let cw = Double(canvas.width), ch = Double(canvas.height)
        if aspect == nil || aspect! <= 0, angle == 0, !slide {
            // Free crop on an unrotated canvas: clip each axis to the canvas, never rescale.
            func clip(_ lo: Double, _ hi: Double, _ limit: Double) -> (Double, Double) {
                let size = max(1, min(hi, limit) - max(lo, 0))
                return (max(0, min(max(lo, 0), limit - size)), size)
            }
            let (x, w) = clip(Double(rect.minX), Double(rect.maxX), cw)
            let (y, h) = clip(Double(rect.minY), Double(rect.maxY), ch)
            return CGRect(x: x, y: y, width: w, height: h)
        }
        var w = max(1, Double(rect.width)), h = max(1, Double(rect.height))
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        if let aspect, aspect > 0 {
            if w / h > aspect { w = h * aspect } else { h = w / aspect }
            let up = max(1, 1 / w, 1 / h)
            w *= up; h *= up
        }
        let r = angle * .pi / 180
        let k = abs(cos(r)), s = abs(sin(r))
        var hx = (w * k + h * s) / 2, hy = (w * s + h * k) / 2
        let shrink = min(1, (cw / 2) / hx, (ch / 2) / hy)
        w *= shrink; h *= shrink; hx *= shrink; hy *= shrink
        let cx = min(max(Double(centre.x), hx), cw - hx), cy = min(max(Double(centre.y), hy), ch - hy)
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    /// Same 6-number order as `ImagesTransformTarget.matrix` (what `edit.transform` expects).
    static func matrix(from: CGRect, to: CGRect, angle: Double) -> [Double] {
        let sx = Double(to.width) / max(Double(from.width), 1e-9)
        let sy = Double(to.height) / max(Double(from.height), 1e-9)
        return ImagesTransformTarget.matrix(dx: Double(to.midX - from.midX), dy: Double(to.midY - from.midY), sx: sx, sy: sy,
                                            angle: angle, pivot: CGPoint(x: from.midX, y: from.midY))
    }
}
