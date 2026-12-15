import SwiftUI

/// Move's box as the canvas draws it: document pixels, degrees clockwise about the centre, and the snap guides it met.
struct ImagesMoveFrame: Equatable {
    var rect: CGRect
    var angle: Double
    var guides: [ImagesGuide] = []
}

/// What the canvas draws over the image while you work, before the engine answers: the in-flight brush stroke (brush colour
/// × opacity at the brush's on-screen width; Erase draws a 50% paper stroke), the marquee being dragged, and the selection's
/// marching ants (black and white dashes moving at 15 fps; still with Reduce Motion or while a gesture is in flight) traced
/// from `selectionOutline`, else the `selectionBounds` rectangle. The live stroke is clipped to the selection, as the engine
/// clips the committed one. Coordinates are document pixels mapped by `origin + p × scale`. Never hit-tested.
struct ImagesCanvasOverlay: View {
    let model: ImagesEditorModel
    let scale: CGFloat
    let origin: CGPoint
    /// The gesture in progress (or finished and waiting for the engine), in document pixels.
    let points: [CGPoint]
    /// A stroke or drag is in flight: the ants hold still meanwhile.
    var inFlight = false
    /// Move's selected box (Slides-style handles, snap guides, the size chip); nil draws none.
    var move: ImagesMoveFrame? = nil
    /// The document area the pane shows, inset by a handle: Move's handles past it are drawn at its edge.
    var visible: CGRect? = nil
    /// Crop's frame (dimmed outside, handles) and whether a drag holds it (rule-of-thirds lines show); nil draws none.
    var crop: ImagesCropDraft? = nil
    var cropDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cache = SelectionCache()

    var body: some View {
        let selection = cache.path(model.snapshot.version, document: model.snapshot.document, scale: scale, origin: origin)
        let marquee = liveMarquee
        ZStack {
            if let stroke = liveStroke {
                Canvas { context, _ in
                    // Even-odd: an inverted or holed selection's inner ring is a hole, not more selection.
                    if let selection { context.clip(to: selection, style: FillStyle(eoFill: true)) }
                    let width = max(1, model.brushSize * scale)
                    let color = model.erasing ? SenkoColor.paper.opacity(0.5) : model.brushColor.opacity(model.brushOpacity)
                    if points.count == 1, let point = points.first.map(screen) {
                        context.fill(Path(ellipseIn: CGRect(x: point.x - width / 2, y: point.y - width / 2, width: width, height: width)),
                                     with: .color(color))
                    } else {
                        context.stroke(stroke, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                    }
                }
                .accessibilityHidden(true)
            }
            if let move { moveBox(move) }
            if let crop { cropFrame(crop) }
            if selection != nil || marquee != nil {
                TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduceMotion || inFlight)) { timeline in
                    let phase = reduceMotion ? 0 : CGFloat(timeline.date.timeIntervalSinceReferenceDate * 24).truncatingRemainder(dividingBy: 8)
                    Canvas { context, _ in
                        for path in [selection, marquee].compactMap({ $0 }) { Self.ants(path, phase: phase, in: &context) }
                    }
                    .drawingGroup()
                }
                .accessibilityElement()
                .accessibilityLabel("Selection")
                .accessibilityIdentifier("images.canvas.ants")
            }
        }
        .allowsHitTesting(false)
    }

    private func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }

    /// The box (`EditorTransformBox`): a 2-pt ember outline, 8 paper handles with an ember ring (edge handles drop on a tiny
    /// box), the ember rotate knob on its stem, ember snap guides, and a chip under the box reading its size.
    private func moveBox(_ move: ImagesMoveFrame) -> some View {
        let handles = ImagesCanvasGeometry.handles(rect: move.rect, angle: move.angle, scale: Double(scale), visible: visible)
        return EditorTransformBox(
            corners: Self.corners(move.rect, angle: move.angle).map(screen),
            handles: Dictionary(handles.compactMap { handle, point in EditorBoxHandle(rawValue: handle.rawValue).map { ($0, screen(point)) } },
                                uniquingKeysWith: { first, _ in first }),
            guides: move.guides.map(editorGuide),
            chip: "\(Int(move.rect.width.rounded())) × \(Int(move.rect.height.rounded())) px",
            chipID: "images.move.chip")
    }

    /// A snap guide (document pixels) on screen.
    private func editorGuide(_ guide: ImagesGuide) -> EditorBoxGuide {
        let position = CGFloat(guide.position), from = CGFloat(min(guide.from, guide.to)), to = CGFloat(max(guide.from, guide.to))
        if guide.vertical {
            return .vertical(origin.x + position * scale, span: (origin.y + from * scale)...(origin.y + to * scale))
        }
        return .horizontal(origin.y + position * scale, span: (origin.x + from * scale)...(origin.x + to * scale))
    }

    /// The crop frame: the image outside it dimmed 50%, a 2-pt ember outline, rule-of-thirds lines while dragging, and the
    /// 8 handles (no rotate knob: Straighten is the slider).
    @ViewBuilder private func cropFrame(_ crop: ImagesCropDraft) -> some View {
        let corners = Self.corners(crop.rect, angle: crop.angle).map(screen)
        let canvas = CGRect(x: origin.x, y: origin.y, width: CGFloat(model.snapshot.width) * scale, height: CGFloat(model.snapshot.height) * scale)
        let handles = ImagesCanvasGeometry.handles(rect: crop.rect, angle: crop.angle, scale: Double(scale)).filter { $0.0 != .rotate }
        Canvas { context, _ in
            var frame = Path()
            frame.addLines(corners)
            frame.closeSubpath()
            var dim = Path(canvas)
            dim.addPath(frame)
            // style: exception (Document and canvas content: the image outside the crop frame dimmed by half)
            context.fill(dim, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
            if cropDragging {
                func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
                var thirds = Path()
                for t in [CGFloat(1) / 3, CGFloat(2) / 3] {
                    thirds.move(to: lerp(corners[0], corners[1], t)); thirds.addLine(to: lerp(corners[3], corners[2], t))
                    thirds.move(to: lerp(corners[0], corners[3], t)); thirds.addLine(to: lerp(corners[1], corners[2], t))
                }
                // style: exception (Document and canvas content: the rule-of-thirds lines drawn over the image)
                context.stroke(thirds, with: .color(.white.opacity(0.7)), lineWidth: 1)
            }
            // style: exception (Document and canvas content: the crop frame drawn over the image)
            context.stroke(frame, with: .color(SenkoColor.ember), lineWidth: 2)
            for (_, point) in handles {
                let p = screen(point), dot = Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
                context.fill(dot, with: .color(SenkoColor.paper))
                // style: exception (Document and canvas content: a crop handle drawn over the image)
                context.stroke(dot, with: .color(SenkoColor.ember), lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }

    /// `rect`'s corners clockwise from top-left, rotated `angle` degrees about its centre.
    static func corners(_ rect: CGRect, angle: Double) -> [CGPoint] {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = angle * .pi / 180
        return [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)].map { p in
            let dx = Double(p.x - c.x), dy = Double(p.y - c.y)
            return CGPoint(x: Double(c.x) + dx * cos(r) - dy * sin(r), y: Double(c.y) + dx * sin(r) + dy * cos(r))
        }
    }

    private var liveStroke: Path? {
        guard model.selectedTool == .paint || model.selectedTool == .erase, model.sampling == nil, let first = points.first else { return nil }
        var path = Path()
        path.move(to: screen(first))
        for point in points.dropFirst() { path.addLine(to: screen(point)) }
        return path
    }

    private var liveMarquee: Path? {
        guard model.selectedTool == .selection, model.sampling == nil, points.count > 1, let first = points.first, let last = points.last
        else { return nil }
        let a = screen(first), b = screen(last)
        let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        return model.selectEllipse ? Path(ellipseIn: rect) : Path(rect)
    }

    /// The current selection's edge on screen: the traced outline (closed polylines whose last point repeats the first),
    /// else the bounds rectangle; nil with no selection.
    static func selectionPath(_ document: ImagesDocument?, scale: CGFloat, origin: CGPoint) -> Path? {
        guard let document, document.hasSelection else { return nil }
        func screen(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }
        if let outline = document.selectionOutline, !outline.isEmpty {
            var path = Path()
            for ring in outline where ring.count >= 4 {
                path.move(to: screen(ring[0], ring[1]))
                for index in stride(from: 2, to: ring.count - 1, by: 2) { path.addLine(to: screen(ring[index], ring[index + 1])) }
            }
            return path.isEmpty ? nil : path
        }
        guard let bounds = document.selectionBounds, bounds.count == 4 else { return nil }
        let origin = screen(Double(bounds[0]), Double(bounds[1]))
        return Path(CGRect(origin: origin, size: CGSize(width: CGFloat(bounds[2]) * scale, height: CGFloat(bounds[3]) * scale)))
    }

    /// The selection's screen path, rebuilt only when the document version, scale or origin changes (not on every
    /// touch move while a stroke redraws the overlay).
    @MainActor final class SelectionCache {
        private var key: (ImagesVersion, CGFloat, CGPoint)?
        private var value: Path?
        func path(_ version: ImagesVersion, document: ImagesDocument?, scale: CGFloat, origin: CGPoint) -> Path? {
            if let key, key.0 == version, key.1 == scale, key.2 == origin { return value }
            value = ImagesCanvasOverlay.selectionPath(document, scale: scale, origin: origin)
            key = (version, scale, origin)
            return value
        }
    }

    /// Marching ants: a white line under black dashes, so the edge reads on any image.
    static func ants(_ path: Path, phase: CGFloat, in context: inout GraphicsContext) {
        // style: exception (Document and canvas content: the marching ants' white under-stroke, drawn over the image)
        context.stroke(path, with: .color(.white), lineWidth: 1)
        // style: exception (Document and canvas content: the marching ants' black dashes, drawn over the image)
        context.stroke(path, with: .color(.black), style: StrokeStyle(lineWidth: 1, dash: [4, 4], dashPhase: phase))
    }
}
