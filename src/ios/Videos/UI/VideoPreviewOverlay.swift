import SwiftUI

/// The paused preview's on-picture tool for the selected title layer or clip: the shared transform box (outline, four
/// corner handles, rotate knob, snap guides, size chip), the keyframe diamond beside the chip, and the item's motion
/// path when its position is animated; or, while Mask controls or Effect controls is open, the mask or the effect's
/// crosshairs. It draws only; the monitor's gesture drives `VideosModel`'s preview touches.
struct VideoPreviewOverlay: View {
    let model: VideosModel
    let size: CGSize

    var body: some View {
        if let editing = model.titleEditing, editing.inline, !editing.quad.isEmpty, !model.isPlaying {
            // Typing a title: its field over the box, no handles.
            VideoTitleField(model: model, size: size)
        } else if model.previewToolActive, model.previewTarget?.isShape == true, let toView = model.previewSourceToView(size) {
            VideoPreviewShapes(model: model, size: size, toView: toView)
        } else if model.previewToolActive, let item = model.previewItem, let quad = model.previewQuad {
            let corners = model.previewViewQuad(quad, size)
            let editable = !item.locked
            let handles = Self.visibleHandles(VideoPreviewGeometry.handles(quad: corners), editable: editable, scalable: model.previewScalable(item))
            let chip = model.previewChip
            let row = chip.map { Self.chipRow(corners: corners, knob: handles[.rotate], picture: model.previewPicture(size),
                                              chip: EditorTransformBox.chipSize($0), diamond: editable) }
            ZStack(alignment: .topLeading) {
                Group {
                    if !item.path.isEmpty { motionPath(model.previewViewQuad(item.path, size)) }
                    if let drag = model.previewDrag, drag.kind != .position { turnMarks(item) }
                    EditorTransformBox(corners: corners, handles: Self.boxHandles(handles), guides: guides, chip: chip,
                                       chipID: "videos.preview.chip", showsHandles: editable, chipCenter: row?.chip)
                    accessibilityMarks(item: item, corners: corners, handles: handles)
                }
                .allowsHitTesting(false)
                menuAnchor(item: item, corners: corners)
                if let diamond = row?.diamond { keyframeButton(at: diamond) }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }

    /// Locked layers get no handles; a clip whose Motion scales width and height apart gets no corners (one `scale`
    /// command would squash it), only the knob.
    static func visibleHandles(_ handles: [VideoHandle: CGPoint], editable: Bool, scalable: Bool) -> [VideoHandle: CGPoint] {
        guard editable else { return [:] }
        return scalable ? handles : handles.filter { $0.key == .rotate }
    }

    /// The chip row: the chip, 4 pt, then the 44 pt keyframe diamond.
    struct ChipRow: Equatable {
        let frame: CGRect
        let chip: CGPoint
        let diamond: CGPoint?
    }
    static let diamondSize: CGFloat = 44
    static let rowGap: CGFloat = 4

    /// Lays the chip row out inside `picture`: centred 22 pt under the box, or 22 pt above it (above the rotate knob when
    /// that is on top) when it would leave the picture's bottom; x is clamped into the picture.
    /// The diamond is a button over the monitor's gesture, so it must never cover a handle's touch area (a circle of
    /// `slop` around each corner, spread as `VideoPreviewGeometry.handles` spreads them, and the knob): a corner drag
    /// would press it instead of scaling, and a corner tap would add a keyframe. When it would, the row moves below every
    /// handle's circle, else above it, else sideways off the handles; when nothing fits, the chip shows alone (the forms
    /// keep the keyframes).
    static func chipRow(corners: [CGPoint], knob: CGPoint?, picture: CGRect, chip: CGSize, diamond: Bool,
                        slop: CGFloat = VideoPreviewGeometry.hitSlop) -> ChipRow {
        let width = chip.width + (diamond ? rowGap + diamondSize : 0), height = max(chip.height, diamond ? diamondSize : 0)
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0, minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        func clamp(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { low > high ? (low + high) / 2 : min(max(v, low), high) }
        func row(x: CGFloat, y: CGFloat, diamond: Bool) -> ChipRow {
            let width = chip.width + (diamond ? rowGap + diamondSize : 0), height = max(chip.height, diamond ? diamondSize : 0)
            let y = clamp(y, picture.minY + height / 2, picture.maxY - height / 2)
            let x = clamp(x, picture.minX + width / 2, picture.maxX - width / 2)
            let frame = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
            return ChipRow(frame: frame, chip: CGPoint(x: frame.minX + chip.width / 2, y: y),
                           diamond: diamond ? CGPoint(x: frame.maxX - diamondSize / 2, y: y) : nil)
        }
        var y = maxY + EditorTransformBox.chipGap
        if y + height / 2 > picture.maxY {
            let knobTop = knob.map { $0.y - EditorTransformBox.handleDiameter / 2 } ?? minY
            y = min(minY, knobTop) - EditorTransformBox.chipGap
        }
        let preferred = row(x: (minX + maxX) / 2, y: y, diamond: diamond)
        guard diamond else { return preferred }
        let handles = Array(VideoPreviewGeometry.handles(quad: corners).values) + (knob.map { [$0] } ?? [])
        guard !handles.isEmpty else { return preferred }
        func clear(_ row: ChipRow) -> Bool {
            guard let centre = row.diamond else { return true }
            let square = CGRect(x: centre.x - diamondSize / 2, y: centre.y - diamondSize / 2, width: diamondSize, height: diamondSize)
            return handles.allSatisfy { h in
                let dx = max(square.minX - h.x, 0, h.x - square.maxX), dy = max(square.minY - h.y, 0, h.y - square.maxY)
                return hypot(dx, dy) >= slop
            }
        }
        if clear(preferred) { return preferred }
        let handleTop = handles.map(\.y).min() ?? minY, handleBottom = handles.map(\.y).max() ?? maxY
        // Below every handle's circle, else above it.
        let below = row(x: (minX + maxX) / 2, y: handleBottom + slop + height / 2, diamond: true)
        if clear(below) { return below }
        let above = row(x: (minX + maxX) / 2, y: handleTop - slop - height / 2, diamond: true)
        if clear(above) { return above }
        // Sideways at the preferred height: the diamond just beyond a handle's circle, nearest first.
        let wanted: CGFloat = preferred.diamond?.x ?? preferred.frame.maxX
        let reach: CGFloat = slop + diamondSize / 2
        var centres: [CGFloat] = []
        for h in handles { centres.append(h.x - reach); centres.append(h.x + reach) }
        centres.sort { abs($0 - wanted) < abs($1 - wanted) }
        for centre in centres {
            let shifted = row(x: centre + diamondSize / 2 - width / 2, y: preferred.frame.midY, diamond: true)
            if clear(shifted) { return shifted }
        }
        return row(x: (minX + maxX) / 2, y: y, diamond: false)
    }

    /// While scaling or rotating: a faint outline of where the box started and the pivot it turns about.
    private func turnMarks(_ item: VideoOverlayItem) -> some View {
        let start = model.previewViewQuad(item.quad, size)
        let pivot = VideoPreviewGeometry.toView(item.pivot, view: size, frame: model.overlayFrame)
        return Canvas { context, _ in
            var ghost = Path()
            ghost.addLines(start)
            ghost.closeSubpath()
            context.stroke(ghost, with: .color(SenkoColor.ember.opacity(0.3)), lineWidth: SenkoBorder.regular)
            let dot = Path(ellipseIn: CGRect(x: pivot.x - 3, y: pivot.y - 3, width: 6, height: 6))
            context.fill(dot, with: .color(SenkoColor.ember))
            context.stroke(dot, with: .color(EditorTransformBox.halo), lineWidth: EditorTransformBox.knobRing)
        }
        .accessibilityHidden(true)
    }

    static func boxHandles(_ handles: [VideoHandle: CGPoint]) -> [EditorBoxHandle: CGPoint] {
        var mapped: [EditorBoxHandle: CGPoint] = [:]
        for (handle, point) in handles { if let box = EditorBoxHandle(rawValue: handle.rawValue) { mapped[box] = point } }
        return mapped
    }

    /// Snap guides run across the picture only (not the black surround).
    private var guides: [EditorBoxGuide] {
        let picture = model.previewPicture(size)
        return (model.previewDrag?.guides ?? []).map {
            switch $0 {
            case let .vertical(x): .vertical(CGFloat(x), span: picture.minY...picture.maxY)
            case let .horizontal(y): .horizontal(CGFloat(y), span: picture.minX...picture.maxX)
            }
        }
    }

    /// A 1 pt ember line through the position keyframes with a 6 pt dot on each.
    private func motionPath(_ points: [CGPoint]) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                var line = Path()
                line.addLines(points)
                context.stroke(line, with: .color(EditorTransformBox.halo), lineWidth: SenkoBorder.regular + EditorTransformBox.haloWidth * 2)
                context.stroke(line, with: .color(SenkoColor.ember), lineWidth: SenkoBorder.regular)
                for p in points {
                    let dot = Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
                    context.stroke(dot, with: .color(EditorTransformBox.halo), lineWidth: EditorTransformBox.haloWidth * 2)
                    context.fill(dot, with: .color(SenkoColor.ember))
                }
            }
            .accessibilityHidden(true)
            ForEach(points.indices, id: \.self) { index in
                Color.clear.frame(width: 6, height: 6).position(points[index])
                    .accessibilityElement()
                    .accessibilityLabel(Text("Path"))
                    .accessibilityIdentifier("videos.preview.path.dot")
            }
        }
    }

    /// The box's frame, where the clip's long-press menu points (VideoContextBar.swift).
    private func menuAnchor(item: VideoOverlayItem, corners: [CGPoint]) -> some View {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let box = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
        return Color.clear.frame(width: max(1, box.width), height: max(1, box.height))
            .allowsHitTesting(false).accessibilityHidden(true)
            .videoClipMenu(model, target: VideoClipMenuTarget(clip: item.clip, preview: true))
            .position(x: box.midX, y: box.midY)
    }

    /// Invisible elements over the box and its handles, so VoiceOver and UI tests can find them.
    @ViewBuilder private func accessibilityMarks(item: VideoOverlayItem, corners: [CGPoint], handles: [VideoHandle: CGPoint]) -> some View {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let box = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
        Color.clear.frame(width: max(1, box.width), height: max(1, box.height)).position(x: box.midX, y: box.midY)
            .accessibilityElement()
            .accessibilityLabel(item.isLayer ? Text(verbatim: item.text ?? item.name ?? "") : Text("Clip"))
            .accessibilityValue(Text(verbatim: model.previewChip ?? ""))
            .videoClipMenuActions(model, ref: model.selectedCommand == nil ? model.clipRef(item.clip) : nil)
            .accessibilityIdentifier("videos.preview.box")
        ForEach(VideoHandle.allCases, id: \.self) { handle in
            if let point = handles[handle] {
                Color.clear.frame(width: 44, height: 44).position(point)
                    .accessibilityElement()
                    .accessibilityLabel(handle == .rotate ? Text("Rotation") : Text("Scale"))
                    .accessibilityIdentifier("videos.preview.handle.\(handle.rawValue)")
            }
        }
        if model.previewDrag?.guides.isEmpty == false {
            Color.clear.frame(width: 1, height: 1).accessibilityElement().accessibilityLabel(Text("Snap"))
                .accessibilityIdentifier("videos.preview.guide")
        }
    }

    /// The diamond in the chip's row, right of the chip: adds or removes a keyframe at the playhead for the property the
    /// last gesture edited (filled when it has one there).
    private func keyframeButton(at centre: CGPoint) -> some View {
        let filled = model.previewHasKeyframe
        return Button { model.togglePreviewKeyframe() } label: {
            Image(systemName: filled ? "diamond.fill" : "diamond")
                .senkoIcon(SenkoIconSize.small, weight: .bold)
                .foregroundStyle(SenkoColor.ember)
                .frame(width: 26, height: 26)
                .background(SenkoColor.paper, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(centre)
        .disabled(model.busy || model.previewDrag != nil)
        .accessibilityLabel(Text("Keyframe at playhead"))
        .accessibilityAddTraits(filled ? .isSelected : [])
        .help(Text("Keyframe at playhead"))
        .accessibilityIdentifier("videos.preview.keyframe")
    }
}

/// A mask (its path, 12 pt vertex dots, the selected vertex's 8 pt tangent handles on 1 pt lines) or an effect's point
/// parameters (24 pt crosshairs), drawn through the clip's matrix in ember with a paper halo.
private struct VideoPreviewShapes: View {
    let model: VideosModel
    let size: CGSize
    /// Source pixels → view points.
    let toView: VideoAffine

    static let vertexDiameter: CGFloat = 12
    static let tangentDiameter: CGFloat = 8
    static let tangentLine: CGFloat = 1
    static let crosshairSize: CGFloat = 24
    static let crosshairLine: CGFloat = 2
    /// The grab point: a paper dot with an ember ring (the vertices' and Photos' handle language), clear on any footage.
    static let crosshairDot: CGFloat = 12

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let mask = model.previewMask {
                maskLayer(mask.vertices.map { $0.mapped(toView) }, closed: mask.closed, selected: model.previewMaskVertex)
            }
            if case let .point(clip, effect, focused) = model.previewTarget {
                let params = model.previewPointParams(clip: clip, effect: effect)
                let points = params.map { model.previewPointValue($0).map(toView.apply) }
                crosshairs(params: params, points: points, focused: focused, labels: labels(clip: clip, effect: effect))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private static func dot(_ p: CGPoint, _ diameter: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: p.x - diameter / 2, y: p.y - diameter / 2, width: diameter, height: diameter))
    }

    @ViewBuilder private func maskLayer(_ vertices: [VideoMaskVertex], closed: Bool, selected: Int?) -> some View {
        let halo = EditorTransformBox.halo, ring = EditorTransformBox.handleRing, haloWidth = EditorTransformBox.haloWidth
        let shown = selected.flatMap { vertices.indices.contains($0) ? $0 : nil }
        Canvas { context, _ in
            let path = Path(VideoPreviewGeometry.maskPath(vertices, closed: closed))
            context.stroke(path, with: .color(halo), lineWidth: EditorTransformBox.outlineWidth + haloWidth * 2)
            context.stroke(path, with: .color(SenkoColor.ember), lineWidth: EditorTransformBox.outlineWidth)
            if let shown {
                let v = vertices[shown]
                for t in [v.tIn, v.tOut] where VideoPreviewGeometry.showsTangent(t) {
                    let end = CGPoint(x: v.p.x + t.x, y: v.p.y + t.y)
                    var line = Path()
                    line.move(to: v.p); line.addLine(to: end)
                    context.stroke(line, with: .color(halo), lineWidth: Self.tangentLine + haloWidth * 2)
                    context.stroke(line, with: .color(SenkoColor.ember), lineWidth: Self.tangentLine)
                    context.stroke(Self.dot(end, Self.tangentDiameter), with: .color(halo), lineWidth: haloWidth * 2)
                    context.fill(Self.dot(end, Self.tangentDiameter), with: .color(SenkoColor.ember))
                }
            }
            for (i, v) in vertices.enumerated() {
                let dot = Self.dot(v.p, Self.vertexDiameter)
                context.stroke(dot, with: .color(halo), lineWidth: ring + haloWidth * 2)
                // The selected vertex is filled ember; the others are paper with an ember ring (Photos' handles).
                context.fill(dot, with: .color(i == shown ? SenkoColor.ember : SenkoColor.paper))
                context.stroke(dot, with: .color(SenkoColor.ember), lineWidth: ring)
            }
        }
        .accessibilityHidden(true)
        maskMarks(vertices, selected: shown)
    }

    /// Invisible elements over the mask, its vertices and the shown tangents, for VoiceOver and UI tests.
    @ViewBuilder private func maskMarks(_ vertices: [VideoMaskVertex], selected: Int?) -> some View {
        let box = Path(VideoPreviewGeometry.maskPath(vertices, closed: true)).boundingRect
        Color.clear.frame(width: max(1, box.width), height: max(1, box.height)).position(x: box.midX, y: box.midY)
            .accessibilityElement()
            .accessibilityLabel(Text("Mask"))
            .accessibilityIdentifier("videos.preview.mask.path")
        ForEach(vertices.indices, id: \.self) { i in
            let v = vertices[i]
            Color.clear.frame(width: 44, height: 44).position(v.p)
                .accessibilityElement()
                .accessibilityLabel(Text("Vertex \(i + 1)"))
                .accessibilityAddTraits(i == selected ? .isSelected : [])
                .accessibilityIdentifier("videos.preview.mask.vertex.\(i)")
            if i == selected {
                ForEach([VideoMaskHandle.in, .out], id: \.self) { handle in
                    let t = handle == .in ? v.tIn : v.tOut
                    if VideoPreviewGeometry.showsTangent(t) {
                        Color.clear.frame(width: 44, height: 44).position(x: v.p.x + t.x, y: v.p.y + t.y)
                            .accessibilityElement()
                            .accessibilityLabel(Text("Bézier handles"))
                            .accessibilityValue(Text("Vertex \(i + 1)"))
                            .accessibilityIdentifier("videos.preview.mask.\(handle.rawValue).\(i)")
                    }
                }
            }
        }
    }

    /// Each point parameter's localized label (the crosshair's accessibility label).
    private func labels(clip: Int64, effect: Int) -> [String: String] {
        let instance = model.snapshot["sequence"]["video"].array.flatMap { $0["items"].array }.first { $0["clip"].int == clip }?["effects"].array
        guard let instance, instance.indices.contains(effect) else { return [:] }
        var labels: [String: String] = [:]
        for info in model.effectDefinition(instance[effect]["effect"].text)["paramInfo"].array {
            labels[info["id"].text] = videoEffectText(info["label"].text, .label)
        }
        return labels
    }

    /// A 24 pt ember crosshair (2 pt arms, a 12 pt paper centre dot with a 2 pt ember ring) per point parameter.
    @ViewBuilder private func crosshairs(params: [String], points: [CGPoint?], focused: String, labels: [String: String]) -> some View {
        let halo = EditorTransformBox.halo, haloWidth = EditorTransformBox.haloWidth, half = Self.crosshairSize / 2
        Canvas { context, _ in
            for point in points.compactMap({ $0 }) {
                var lines = Path()
                lines.move(to: CGPoint(x: point.x - half, y: point.y)); lines.addLine(to: CGPoint(x: point.x + half, y: point.y))
                lines.move(to: CGPoint(x: point.x, y: point.y - half)); lines.addLine(to: CGPoint(x: point.x, y: point.y + half))
                context.stroke(lines, with: .color(halo), lineWidth: Self.crosshairLine + haloWidth * 2)
                context.stroke(lines, with: .color(SenkoColor.ember), lineWidth: Self.crosshairLine)
                let dot = Self.dot(point, Self.crosshairDot), ring = EditorTransformBox.handleRing
                context.stroke(dot, with: .color(halo), lineWidth: ring + haloWidth * 2)
                context.fill(dot, with: .color(SenkoColor.paper))
                context.stroke(dot, with: .color(SenkoColor.ember), lineWidth: ring)
            }
        }
        .accessibilityHidden(true)
        ForEach(params.indices, id: \.self) { i in
            if let point = points[i] {
                Color.clear.frame(width: 44, height: 44).position(point)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: labels[params[i]] ?? params[i]))
                    .accessibilityAddTraits(params[i] == focused ? .isSelected : [])
                    .accessibilityIdentifier("videos.preview.point.\(params[i])")
            }
        }
    }
}

/// A title typed on the preview: a field over the title's box (its text at the layer's size × the picture's scale, at least
/// 12 pt) anchored at the layer's alignment point, an ember outline on an opaque dark well so the rendered text under it
/// never shows through, and Done. Return or Done ends the
/// typing; so does a tap anywhere else on the monitor (the monitor's tap).
private struct VideoTitleField: View {
    let model: VideosModel
    let size: CGSize
    @State private var text = ""
    @FocusState private var focused: Bool

    static let doneSize: CGFloat = 44
    /// SenkoColor.ember as dark mode resolves it (#FFAB7D), for the caret and the text selection on the black well.
    static let wellTint = Color(uiColor: UIColor(SenkoColor.ember).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
    static let inset: CGFloat = 8
    static let textInset: CGFloat = 8

    /// The engine's `align` choice (0 left, 1 centre, 2 right, 3 justify) as the field's alignment.
    static func alignment(_ choice: Int64) -> TextAlignment {
        switch choice {
        case 1: .center
        case 2: .trailing
        default: .leading
        }
    }

    /// The field's font size: the layer's size × its scale × the canvas-to-frame and frame-to-view scales, at least 12 pt.
    static func fontSize(layerSize: Double, scale: Double, parent: VideoAffine, fit: Double) -> CGFloat {
        let canvas = sqrt(abs(parent.a * parent.d - parent.b * parent.c))
        let points = layerSize * (scale / 100) * (canvas > 0 ? canvas : 1) * fit
        return CGFloat(max(VideosModel.titleFieldMinimumSize, points.isFinite ? points : 0))
    }

    var body: some View {
        if let editing = model.titleEditing {
            let corners = model.previewViewQuad(editing.quad, size), picture = model.previewPicture(size)
            let xs = corners.map(\.x), ys = corners.map(\.y)
            let box = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
            let item = model.overlays.first { $0.isLayer && $0.clip == editing.target.clip && $0.layer == editing.target.layer }
            let fit = model.overlayFrame.width > 0 ? Double(picture.width / model.overlayFrame.width) : 0
            let layerSize = model.titleParam(editing.target, "size")
            let fontSize = Self.fontSize(layerSize: layerSize == .null ? 100 : layerSize.double, scale: item?.scale ?? 100,
                                         parent: item?.parent ?? .identity, fit: fit)
            // style: exception (Document and canvas content: the title typed at the size the engine renders it on the picture)
            let font = UIFont.systemFont(ofSize: fontSize, weight: .regular)
            let typed = ceil(((text.isEmpty ? " " : text) as NSString).size(withAttributes: [.font: font]).width)
            let width = min(max(picture.width - Self.inset * 2, 80), max(box.width, typed + 24, 80) + Self.doneSize)
            let height = max(Self.doneSize, ceil(font.lineHeight) + 12)
            // Anchored where the engine draws the text: its alignment point on the first baseline (the layer's pivot), so
            // the typed text starts (left), centres or ends (right) where the rendered one does.
            let align = Self.alignment(model.titleParam(editing.target, "align").int)
            let pivot = item.map { VideoPreviewGeometry.toView($0.pivot, view: size, frame: model.overlayFrame) }
            let textWidth = width - Self.doneSize - Self.textInset
            let left: CGFloat = switch align {
            case .leading: (pivot?.x ?? box.minX) - Self.textInset
            case .center: (pivot?.x ?? box.midX) - Self.textInset - textWidth / 2
            default: (pivot?.x ?? box.maxX) - Self.textInset - textWidth
            }
            let x = min(max(left + width / 2, picture.minX + Self.inset + width / 2), picture.maxX - Self.inset - width / 2)
            let y = min(max(pivot.map { $0.y - font.capHeight / 2 } ?? box.midY, picture.minY + height / 2), picture.maxY - height / 2)
            HStack(spacing: 0) {
                TextField("Text", text: $text)
                    // style: exception (Document and canvas content: the title typed at the size the engine renders it on the picture)
                    .font(.system(size: fontSize))
                    // style: exception (Camera and media overlays: the typed title in white on the black well over the picture)
                    .foregroundStyle(.white)
                    // The light (dark-mode) ember: the caret and the selection read on the black well in either appearance.
                    .tint(Self.wellTint)
                    .submitLabel(.done)
                    .autocorrectionDisabled(false)
                    .focused($focused)
                    .onSubmit { model.endTitleEditing() }
                    .multilineTextAlignment(align)
                    .padding(.leading, Self.textInset)
                    .accessibilityLabel(Text("Text"))
                    .accessibilityIdentifier("videos.preview.titleField")
                Button { model.endTitleEditing() } label: {
                    // style: exception (Camera and media overlays: the title well's Done over the picture, a 17 bold glyph on a 32 disc)
                    Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(SenkoColor.paper)
                        .frame(width: 32, height: 32).background(SenkoColor.ember, in: Circle())
                        .frame(width: Self.doneSize, height: Self.doneSize).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Done")).help(Text("Done"))
                .accessibilityIdentifier("videos.preview.titleDone")
            }
            .frame(width: width, height: height)
            // Opaque: the rendered title under it never shows through as a ghost.
            // style: exception (Camera and media overlays: the title well's opaque black over the picture)
            .background(.black, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .overlay {
                RoundedRectangle(cornerRadius: SenkoRadius.sm).strokeBorder(SenkoColor.ember, lineWidth: EditorTransformBox.outlineWidth)
                    .padding(-EditorTransformBox.haloWidth).allowsHitTesting(false)
            }
            .position(x: x, y: y)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .onAppear {
                text = editing.text
                DispatchQueue.main.async { focused = true }
            }
            // A new title's placeholder is selected as the field takes the keyboard, so typing replaces it (a SwiftUI
            // selection set on appear is reset when the field begins editing).
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                guard model.titleEditing?.selectAll == true, let field = note.object as? UITextField else { return }
                DispatchQueue.main.async { field.selectAll(nil) }
            }
            .onChange(of: text) { _, next in model.typeTitle(next) }
            // The panel's Text field typed (the same session): show it here.
            .onChange(of: editing.text) { _, next in if next != text { text = next } }
            .onChange(of: focused) { _, now in if !now { model.titleFieldBlurred() } }
        }
    }
}
