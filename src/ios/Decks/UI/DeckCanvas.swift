import SwiftUI

struct DeckCanvas: View {
    @Bindable var model: DeckModel
    @Environment(\.slidesRouter) private var router
    @Environment(\.slidesReclaimKeys) private var reclaimKeys
    @State private var points: [CGPoint] = []
    /// The Pencil's pressure at each of `points` (nil from a finger).
    @State private var pressures: [Double?] = []
    @State private var panStart: CGSize = .zero
    @State private var zoomStart: CGFloat = 1
    /// A pinch's focal shift while it runs (it joins `pan` when the fingers lift), and the fingers' point from the slide
    /// box's centre when it began.
    @State private var pinchShift: CGSize = .zero
    @State private var pinchOffset: CGSize = .zero
    @State private var gestureRevision: Double = 0
    /// This canvas's menu presses: a newer press or the menu ending makes an earlier press's waiting work stale.
    @State private var menuPresses = SlidesCanvasMenu.Presses()
    @State private var hover = CanvasHover()
    var body: some View {
        GeometryReader { geometry in
            if let png = model.gesturePreview?.png ?? model.snapshot?.png, let image = UIImage(data: png) {
                let aspect = image.size.width / image.size.height
                let fitted = Self.slideFrame(area: geometry.size, aspect: aspect)
                let width = fitted.width * model.zoom
                let height = width / aspect
                let slideSize = model.state["document"]["slideSize"].array
                let scale = width / max(1, CGFloat(slideSize.first?.number ?? 960))
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image).resizable().saturation(model.grayscale ? 0 : 1).frame(width: width, height: height).shadow(color: SenkoColor.ink.opacity(0.12), radius: 6, y: 2)
                    DeckCanvasGuides(model: model, size: CGSize(width: width, height: height), scale: scale)
                    DeckToolOverlay(state: (model.gesturePreview?.state ?? model.state)["canvas"], scale: scale)
                    ForEach((model.gesturePreview?.state ?? model.state)["slide"]["shapes"].array, id: \.self) { object in
                        let box = object["box"].array
                        let handles = object["handles"].array.compactMap { $0.array.count >= 2 ? CGPoint(x: CGFloat($0.array[0].number) * scale, y: CGFloat($0.array[1].number) * scale) : nil }
                        // A near-zero object (a picture on its way in) draws no handles: they'd clump (S4 critique #5).
                        if box.count == 4 && (model.gesturePreview?.state ?? model.state)["document"]["selection"]["shapes"].array.contains(object["id"]) && SlideCanvas.drawsHandles(handles) {
                            Path { path in if handles.count == 8 { path.move(to: handles[0]); for i in [2,4,6] { path.addLine(to: handles[i]) }; path.closeSubpath() } }
                                // style: exception (Document and canvas content: the selection outline around the shape)
                                .stroke(SenkoColor.ember, lineWidth: 2)
                            ForEach(Array(handles.enumerated()), id: \.offset) { _, point in
                                // style: exception (Document and canvas content: a selection handle)
                                Circle().fill(SenkoColor.paper).overlay(Circle().stroke(SenkoColor.ember, lineWidth: 2)).frame(width: 12, height: 12).position(point)
                            }
                            let rotation = object["rotationHandle"].array
                            if rotation.count == 2 { Circle().fill(SenkoColor.ember).frame(width: 12, height: 12).position(x: CGFloat(rotation[0].number) * scale, y: CGFloat(rotation[1].number) * scale) }
                            ForEach(object["adjustments"].array, id: \.self) { adjustment in
                                let point = adjustment["point"].array
                                // style: exception (Document and canvas content: the shape's yellow adjustment handle)
                                if point.count == 2 { RoundedRectangle(cornerRadius: 2).fill(.yellow).frame(width: 12, height: 12).rotationEffect(.degrees(45)).position(x: CGFloat(point[0].number) * scale, y: CGFloat(point[1].number) * scale) }
                            }
                        }
                    }
                    // The finger trail is drawn only for the ink tools; a Select drag shows the engine preview.
                    if DeckModel.drawsTrail(model.touchTool) {
                        Path { path in if let first = points.first { path.move(to: first); for p in points.dropFirst() { path.addLine(to: p) } } }
                            .stroke(SenkoColor.ember.opacity(model.touchTool == "Highlighter" ? 0.4 : 0.8), style: StrokeStyle(lineWidth: model.touchTool == "Highlighter" ? 12 : 2, lineCap: .round))
                        CanvasHoverRing(hover: hover, diameter: model.touchTool == "Highlighter" ? 12 : 8)
                    }
                }.frame(width: width, height: height)
                    .overlay(SlidesCanvasInput(
                        onStroke: { phase, location, stylus in stroke(phase, location, stylus, scale: scale) },
                        onPan: panned,
                        onPinch: pinched,
                        onMenu: { location in
                            SlidesCanvasMenu.configuration(model: model, router: router, at: CGPoint(x: location.x / scale, y: location.y / scale),
                                                           tolerance: min(200, max(4, 22 / Double(scale))), presses: menuPresses)
                        },
                        onTouch: { view in Self.touched(from: view, reclaim: reclaimKeys) },
                        canPaste: { model.enabled("edit.paste") },
                        onPaste: { Task { await model.command("edit.paste") } },
                        onMenuEnd: { menuPresses.invalidate() },
                        menuEnabled: SlideCanvas.tool(touchTool: model.touchTool) == .select,
                        drawing: SlideCanvas.tool(touchTool: model.touchTool).isDraw,
                        onPencil: { model.pencil($0) },
                        onHover: { hover.location = $0 }))
                    .accessibilityElement(children: .ignore).accessibilityLabel("Slide canvas")
                    .accessibilityRepresentation {
                        VStack { ForEach((model.gesturePreview?.state ?? model.state)["slide"]["shapes"].array, id: \.self) { object in
                            Button(object["text"].text.isEmpty ? object["name"].text : object["text"].text) { Task { await model.command("edit.select", ["ids": .array([object["id"]]), "toggle": .bool(model.multiselect)]) } }
                                .accessibilityIdentifier("slides.canvas.object.\(Int(object["id"].number))")
                        } }
                    }
                    // The slide box (spec §6), as a container around the representation (an id on the representation
                    // would rename every object in it), before `.position`, which fills the area.
                    .accessibilityElement(children: .contain).accessibilityIdentifier("slides.canvas.slide")
                    .position(x: fitted.midX + model.pan.width + pinchShift.width, y: fitted.midY + model.pan.height + pinchShift.height)
            } else { SenkoSectionEmpty("Add a slide", systemImage: "rectangle.badge.plus").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.clipped()
        // The slide is content: its `.position`ed handles and pan follow the engine's (physical) geometry; the tools mirror.
        .keepsLeftToRight()
        .overlay(alignment: .topTrailing) {
            if model.snapshot != nil {
                VStack(alignment: .trailing, spacing: SenkoSpace.s8) {
                    SlidesCanvasTools(model: model)
                    if model.state["canvas"]["drawingFreeform"].flag { SlidesPathRow(model: model) }
                }
                .padding(SenkoSpace.s12)
            }
        }
    }

    /// The slide's frame in the canvas area at zoom 1, unpanned: 16 pt clear on every side, at the slide's aspect.
    static func slideFrame(area: CGSize, aspect: CGFloat) -> CGRect {
        let width = min(max(1, area.width - 2 * SenkoSpace.s16), max(1, area.height - 2 * SenkoSpace.s16) * aspect)
        let height = width / aspect
        return CGRect(x: (area.width - width) / 2, y: (area.height - height) / 2, width: width, height: height)
    }

    /// One finger on the slide: the same select / draw gesture as before (the engine's ops are unchanged).
    private func stroke(_ phase: SlidesCanvasInputView.Phase, _ location: CGPoint, _ stylus: CanvasStylus?, scale: CGFloat) {
        let tolerance = min(200, max(4, 22 / Double(scale)))
        switch phase {
        case .began:
            guard !model.busy else { return }
            points = [location]
            pressures = [stylus?.pressure]
            gestureRevision = model.state["revision"].number
        case .moved:
            guard !points.isEmpty, !model.busy else { return }
            guard Self.add(location, to: &points) else { return }
            pressures.append(stylus?.pressure)
            // The ink tools get no engine preview: their trail is `points`.
            if !DeckModel.drawsTrail(model.touchTool) { model.previewGesture(points.map { CGPoint(x: $0.x / scale, y: $0.y / scale) }, tolerance: tolerance, expected: gestureRevision) }
        case .ended:
            guard !points.isEmpty, !model.busy else { points = []; return }
            var path = points
            path.append(location)
            let pressed = pressures + [stylus?.pressure]
            points = []
            pressures = []
            let mapped = path.map { CGPoint(x: $0.x / scale, y: $0.y / scale) }
            let revision = gestureRevision
            Task { await model.gesture(mapped, pressures: pressed, tolerance: tolerance, expected: revision == 0 ? model.state["revision"].number : revision) }
        case .cancelled:
            points = []
            pressures = []
            model.clearGesturePreview()
        }
    }

    /// A stroke holds this many points, the lift's among them (the bridge's `ink` op takes as many).
    static let maxStrokePoints = 8000

    /// A sample joins the stroke unless it is under a point from the last one (the Pencil reports 240 a second).
    static func add(_ sample: CGPoint, to points: inout [CGPoint]) -> Bool {
        guard points.count < maxStrokePoints - 1 else { return false }
        if let last = points.last, hypot(sample.x - last.x, sample.y - last.y) < 1 { return false }
        points.append(sample)
        return true
    }

    /// Two fingers, a trackpad or a mouse wheel move the slide (ruling 9).
    private func panned(_ translation: CGSize, _ state: UIGestureRecognizer.State) {
        switch state {
        case .began: panStart = model.pan
        case .changed, .ended:
            model.pan = CGSize(width: panStart.width + translation.width, height: panStart.height + translation.height)
            if state == .ended { model.settleZoom() }
        default: break
        }
    }

    /// A pinch zooms about the fingers' point (S4 carry; ruling 16): the shift shows while it runs and joins the pan when
    /// the fingers lift.
    private func pinched(_ scale: CGFloat, _ state: UIGestureRecognizer.State, _ point: CGPoint) {
        switch state {
        case .began:
            zoomStart = model.zoom
            pinchOffset = CGSize(width: point.x, height: point.y)
        case .changed, .ended:
            model.zoom = CGFloat(SlideCanvas.pinch(Double(zoomStart), scale: Double(scale)))
            let shift = SlideCanvas.focalShift(Double(pinchOffset.width), Double(pinchOffset.height), from: Double(zoomStart), to: Double(model.zoom))
            pinchShift = CGSize(width: shift.dx, height: shift.dy)
            if state == .ended { commitPinchShift() }
        case .cancelled, .failed:
            commitPinchShift()
        default:
            break
        }
    }

    /// The pinch's shift joins the pan, and a two-finger pan still in progress continues from it.
    private func commitPinchShift() {
        model.pan = CGSize(width: model.pan.width + pinchShift.width, height: model.pan.height + pinchShift.height)
        panStart = CGSize(width: panStart.width + pinchShift.width, height: panStart.height + pinchShift.height)
        pinchShift = .zero
        model.settleZoom()
    }

    /// What a canvas touch does about the keys.
    enum TouchReclaim: Equatable {
        /// Nothing: the key host has them, or something outside the editor does (a chat composer elsewhere keeps them).
        case none
        /// Nothing in the editor holds them (nothing at all, or an input off screen): the key host
        /// takes them.
        case reclaim
        /// A text input of the editor's own (the speaker notes, a sheet's field) gives them up, then the key host takes them.
        case resignAndReclaim
    }

    /// A touch on the slide (any touch, the fingers that start a pan or pinch included): when something in the editor or
    /// nothing holds the keys, the key host takes them back through its own reclaim (S2 carry, ruling 14; Android: the
    /// root's focus requester). When the host already has them nothing happens, so an ordinary touch doesn't bump
    /// DeckScreen's `keyReclaim` and re-run its body (pre-flight D11).
    static func touched(from view: SlidesCanvasInputView, reclaim: () -> Void) {
        let responder = SlidesFirstResponder.current
        switch touchReclaim(firstResponder: responder, editor: view.editorController) {
        case .none: return
        case .reclaim: reclaim()
        case .resignAndReclaim:
            _ = responder?.resignFirstResponder()
            reclaim()
        }
    }

    /// The rule (task 8 review I2): only a first responder inside the Slides editor — the controller DeckScreen is
    /// presented in, or anything it presents — is resigned; one elsewhere on screen keeps the keys. One off screen is free.
    static func touchReclaim(firstResponder: UIResponder?, editor: UIViewController?) -> TouchReclaim {
        guard let responder = firstResponder else { return .reclaim }
        if responder is SlidesKeyCommandHost.HostView { return .none }
        guard let view = (responder as? UIView) ?? (responder as? UIViewController)?.viewIfLoaded else { return .none }
        var controller = editor
        while let current = controller {
            if view.isDescendant(of: current.view) { return responder is UIKeyInput ? .resignAndReclaim : .reclaim }
            controller = current.presentedViewController
        }
        guard let window = view.window, !view.isHidden, view.alpha > 0.01,
              view.convert(view.bounds, to: window).intersects(window.bounds) else { return .reclaim }
        return .none
    }
}
