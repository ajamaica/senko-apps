import Foundation
import CoreGraphics

extension ImagesEditorModel {
    var vectorPath: ImagesVectorPath {
        snapshot.document?.vectorPaths?.first(where:{$0.name == pathName}) ?? .work
    }
    var transformTarget: ImagesTransformTarget? {
        let targets = snapshot.document?.transformTargets ?? []
        return targets.first(where:{$0.key == transformKey}) ?? targets.first
    }
    func selectKnot(_ hit:ImagesVectorPath.Hit,path:ImagesVectorPath? = nil) {
        let path = path ?? vectorPath
        guard path.path.subpaths.indices.contains(hit.subpath),path.path.subpaths[hit.subpath].knots.indices.contains(hit.knot) else { return }
        selectedKnot = hit; anchorPath = path; anchorVersion = snapshot.version
        let point = path.path.subpaths[hit.subpath].knots[hit.knot].anchor
        anchorX = String(point.first ?? 0); anchorY = String(point.dropFirst().first ?? 0)
    }
    func replacePath(_ path:ImagesVectorPath,expected:ImagesVersion? = nil) async {
        do {
            var params = path.target; params["path"] = try path.path.json()
            let id = path.kind == "shape" ? "shape.edit" : path.kind == "mask" ? "layer.vectorMask.edit" : "path.set"
            await run(id,params,expected:expected)
        } catch { self.error = Self.message(error) }
    }
    func pathGesture(from:CGPoint,to:CGPoint,path:ImagesVectorPath,hit:ImagesVectorPath.Hit?,expected:ImagesVersion) async {
        if let hit {
            selectKnot(hit,path:path)
            guard hypot(to.x-from.x,to.y-from.y) > 0.01 else { return }
            var params = path.target
            if hit.handle == "anchor" {
                params["anchors"] = .array([.array([.number(Double(hit.subpath)),.number(Double(hit.knot))])])
                params["move"] = .array([.number(Double(to.x-from.x)),.number(Double(to.y-from.y))])
                await run("path.moveAnchors",params,expected:expected)
            } else {
                params["subpath"] = .number(Double(hit.subpath)); params["knot"] = .number(Double(hit.knot))
                params["handle"] = .string(hit.handle); params["to"] = .array([.number(Double(to.x)),.number(Double(to.y))])
                await run("path.moveHandle",params,expected:expected)
            }
            if error == nil { selectKnot(hit) }
        } else {
            var path = path
            if path.path.subpaths.isEmpty || path.path.subpaths.last?.closed == true {
                path.path.subpaths.append(.init(closed:false,op:"combine",knots:[]))
            }
            let s = path.path.subpaths.count-1,corner = hypot(to.x-from.x,to.y-from.y) < 1
            let anchor = [Double(from.x),Double(from.y)]
            path.path.subpaths[s].knots.append(.init(anchor:anchor,
                inside:corner ? anchor : [Double(2*from.x-to.x),Double(2*from.y-to.y)],
                outside:corner ? anchor : [Double(to.x),Double(to.y)],smooth:!corner))
            await replacePath(path,expected:expected)
            if error == nil { selectKnot(.init(subpath:s,knot:path.path.subpaths[s].knots.count-1,handle:"anchor")) }
        }
    }
    func moveAnchor() async {
        guard let path = anchorPath,let hit = selectedKnot,let version = anchorVersion,
              let x = Double(anchorX),let y = Double(anchorY),x.isFinite,y.isFinite else { error = "Enter finite pixel coordinates."; return }
        let point = ImagesVectorPath.Knot.point(path.path.subpaths[hit.subpath].knots[hit.knot].anchor)
        var params = path.target
        params["anchors"] = .array([.array([.number(Double(hit.subpath)),.number(Double(hit.knot))])])
        params["move"] = .array([.number(x-Double(point.x)),.number(y-Double(point.y))])
        await run("path.moveAnchors",params,expected:version)
        if error == nil { selectKnot(hit) }
    }
    func editAnchor(_ command:String) async {
        guard let hit = selectedKnot else { return }
        var params = vectorPath.target
        params["subpath"] = .number(Double(hit.subpath)); params["knot"] = .number(Double(hit.knot))
        if command == "smooth",vectorPath.path.subpaths.indices.contains(hit.subpath),vectorPath.path.subpaths[hit.subpath].knots.indices.contains(hit.knot) {
            let p = ImagesVectorPath.Knot.point(vectorPath.path.subpaths[hit.subpath].knots[hit.knot].anchor)
            params["out"] = .array([.number(Double(p.x)+24),.number(Double(p.y))])
        }
        await run(command == "smooth" || command == "corner" ? "path.convertPoint" : command,params)
        if error == nil { selectedKnot = nil; anchorVersion = nil }
    }
    func savePath(_ name:String) async {
        let name = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.lowercased() != "work",!["Work Path","layer"].contains(name) else { error = "Choose a saved path name other than Work Path or layer.";return }
        do {
            await run("path.set",["name":.string(name),"path":try vectorPath.path.json()])
            if error == nil { pathName = name;selectedKnot = nil;anchorVersion = nil }
        } catch { self.error = Self.message(error) }
    }
    func createPathShape() async {
        do { await run("shape.create",["kind":.string("path"),"path":try vectorPath.path.json(),"fill":.string(colorHex)]) }
        catch { self.error = Self.message(error) }
    }
    func transform(_ matrix:[Double],target:ImagesTransformTarget,expected:ImagesVersion) async {
        guard matrix.count == 6,matrix.allSatisfy({$0.isFinite}) else { error = "Enter finite transform values."; return }
        var params = target.target; params["matrix"] = .array(matrix.map(ImagesJSON.number))
        await run("edit.transform",params,expected:expected)
    }
}

/// Move: Auto-Select picks, drags that commit on release, the pending free transform, and the context bar's chips.
extension ImagesEditorModel {
    enum MoveAction: Sendable { case flipHorizontal, flipVertical, rotate90 }

    /// Auto-Select: makes the top-most visible layer with pixels at `point` (document pixels) the active one, as a
    /// Photoshop Move click. False (and the layer stays) on transparent pixels, outside every layer, or on a locked
    /// layer or the locked Background (Lock All is clicked through by the engine; the rest is refused here). A fresh
    /// photo's Background can still be moved once it is the selected layer.
    func pick(at point: CGPoint) async -> Bool {
        if pending != nil { await commitPending() }
        // A pick selects a layer: Adjust's pending values land on theirs first.
        guard await commitAdjust() else { return false }
        guard !busy else { return false }
        error = nil
        busy = true
        var edited = false
        defer { finishWork(autosave:edited) }
        do {
            // Ask first (select:false), so a locked layer under the finger is never made active.
            let (result, changed) = try await coordinator.read(.init(id:"layer.pickAt", params:["x":.number(Double(point.x)),
                "y":.number(Double(point.y)), "target":.string("layer"), "select":.bool(false)]), expected:snapshot.version)
            if let changed { receive(changed); edited = true }
            guard case .object(let answer) = result, case .number(let raw)? = answer["layer"] else { return false }
            let layer = UInt64(raw)
            if snapshot.document?.layerBounds?.first(where: { $0.id == layer })?.pickable == false { return false }
            moveHandlesHidden = false
            guard snapshot.document?.activeLayer != layer else { return true }
            receive(try await coordinator.run(.init(id:"layer.select", params:["layer":.number(raw)]), expected:snapshot.version))
            transformKey = ""
            edited = true
            return true
        } catch { self.error = Self.message(error); await refresh(); return false }
    }

    /// The Move target is the pixels of a layer `edit.transform` refuses (its own or a group's Lock All / Lock Position;
    /// not the Background, which a transform converts): Move shows no handles and offers no transforms.
    var moveLocked: Bool {
        guard let target = transformTarget, target.kind == "pixels", let layer = target.layer else { return false }
        return snapshot.document?.layerBounds?.first { $0.id == layer }?.locked == true
    }
    /// Move can transform its target: there is a selected layer and it isn't locked.
    var canTransform: Bool { snapshot.document?.active != nil && transformTarget != nil && !moveLocked }
    /// Whether Move draws its box and handles (not after a tap on no layer, and never on a locked layer).
    var moveHandlesShown: Bool { canTransform && !moveHandlesHidden }

    /// Whether transforming `target` resamples pixels (a Pixel layer, a mask, an alpha channel, the Quick Mask): those
    /// scale and rotate as a pending transform. Smart Objects, type and shapes transform losslessly and commit at once.
    func resamples(_ target: ImagesTransformTarget) -> Bool {
        guard target.kind == "pixels" else { return true }
        return snapshot.document?.flattenedLayers.first { $0.id == target.layer }?.kind == "Pixel"
    }

    /// The box `target` is shown in: the pending transform's while one is open for it, else its bounds unrotated.
    func moveBox(_ target: ImagesTransformTarget) -> (rect: CGRect, angle: Double) {
        if let pending, pending.target.key == target.key { return (pending.rect, pending.angle) }
        return (target.rect, 0)
    }

    /// A staged render of `target` with its box at `rect`/`angle` (the canvas during a drag; `final` on release).
    func previewMove(_ target: ImagesTransformTarget, to rect: CGRect, angle: Double, final: Bool) {
        guard canTransform else { return }
        let original = pending.flatMap { $0.target.key == target.key ? $0.original : nil } ?? target.rect
        var params = target.target
        params["matrix"] = .array(ImagesCanvasGeometry.matrix(from:original, to:rect, angle:angle).map(ImagesJSON.number))
        staged.request([["id":.string("edit.transform"), "params":.object(params)]], revision:snapshot.version.revision,
                       pixels:snapshot.width * snapshot.height, final:final)
    }

    /// A Move drag was released with `target`'s box at `rect`/`angle`. A move alone, and any change to a Smart Object,
    /// type or shape layer, commits now as one undo step; scaling or rotating resampled pixels opens (or updates) the
    /// pending transform instead, for ✓ or ✕.
    func finishMove(_ target: ImagesTransformTarget, to rect: CGRect, angle: Double) async {
        // A locked layer stays put: nothing is staged, pending or sent (so no error after the fact).
        guard canTransform else { staged.cancel(); return }
        moveHandlesHidden = false
        if var open = pending, open.target.key == target.key {
            open.rect = rect; open.angle = angle
            setPending(open)
            previewMove(target, to:rect, angle:angle, final:true)
            return
        }
        if pending != nil { await commitPending() }
        let original = target.rect
        let reshaped = abs(rect.width - original.width) > 0.01 || abs(rect.height - original.height) > 0.01
            || abs(angle.truncatingRemainder(dividingBy:360)) > 1e-6
        if reshaped, resamples(target) {
            setPending(.init(target:target, rect:rect, angle:angle, original:original))
            previewMove(target, to:rect, angle:angle, final:true)
            return
        }
        // A move alone lands on whole pixels, so it never resamples (blurs) the layer.
        let landed = reshaped ? rect : CGRect(x:(rect.minX - original.minX).rounded() + original.minX,
                                              y:(rect.minY - original.minY).rounded() + original.minY,
                                              width:original.width, height:original.height)
        let matrix = ImagesCanvasGeometry.matrix(from:original, to:landed, angle:angle)
        guard !Self.isIdentity(matrix) else { staged.cancel(); return }
        await transform(matrix, target:target, expected:snapshot.version)
        staged.cancel()
    }

    /// ✓ (and every exit that keeps the work): the pending transform as one `edit.transform` from the original pixels.
    func commitPending() async {
        guard let open = pending else { return }
        if busy { await waitUntilIdle() }
        // Still busy: keep the transform open rather than drop it.
        guard !busy else { return }
        setPending(nil, keepFrame:true)
        let matrix = open.matrix
        if !Self.isIdentity(matrix) { await transform(matrix, target:open.target, expected:snapshot.version) }
        staged.cancel()
    }

    /// ✕: the pending transform is dropped and the canvas shows the untouched pixels.
    func cancelPending() {
        guard pending != nil else { return }
        setPending(nil)
    }

    /// The context bar's Flip and Rotate 90° chips: the Move target about its centre, committed as one step.
    func transformLayer(_ action: MoveAction) async {
        if pending != nil { await commitPending() }
        guard canTransform, let target = transformTarget else { return }
        let centre = CGPoint(x:target.rect.midX, y:target.rect.midY)
        let matrix = switch action {
        case .flipHorizontal: ImagesTransformTarget.matrix(dx:0, dy:0, sx:-1, sy:1, angle:0, pivot:centre)
        case .flipVertical: ImagesTransformTarget.matrix(dx:0, dy:0, sx:1, sy:-1, angle:0, pivot:centre)
        case .rotate90: ImagesTransformTarget.matrix(dx:0, dy:0, sx:1, sy:1, angle:90, pivot:centre)
        }
        await transform(matrix, target:target, expected:snapshot.version)
    }

    /// Position & size's Apply: `target`'s box to `rect`/`angle` exactly, as one step (it replaces an open transform); the
    /// target becomes Move's. `opened` and `pendingOpen` are the version and whether a transform was open when the sheet
    /// appeared: its fields were filled from that box, so if it was committed or dropped since (going to the background,
    /// Senko, Undo) applying them would turn the already-turned pixels again — refused as stale. Android twin: applyPosition.
    func applyPosition(_ rect: CGRect, angle: Double, target: ImagesTransformTarget, opened: ImagesVersion, pendingOpen: Bool) async {
        guard opened == snapshot.version, pendingOpen == (pending != nil) else { error = Self.message(ImagesFailure.stale); return }
        transformKey = target.key
        if let open = pending, open.target.key != target.key { await commitPending() }
        guard canTransform else { return }
        let original = pending.flatMap { $0.target.key == target.key ? $0.original : nil } ?? target.rect
        setPending(nil, keepFrame:true)
        let matrix = ImagesCanvasGeometry.matrix(from:original, to:rect, angle:angle)
        if !Self.isIdentity(matrix) { await transform(matrix, target:target, expected:snapshot.version) }
        staged.cancel()
    }

    nonisolated static func isIdentity(_ matrix: [Double]) -> Bool {
        zip(matrix, [1, 0, 0, 1, 0, 0]).allSatisfy { abs($0 - $1) < 1e-9 }
    }
}

// MARK: Crop

extension ImagesEditorModel {
    static let cropAspects: [(key: String, ratio: Double?, symbol: String)] = [
        ("free", nil, "crop"), ("original", nil, "photo"), ("1x1", 1, "square"),
        ("4x3", 4.0 / 3, "rectangle.ratio.4.to.3"), ("3x2", 3.0 / 2, "rectangle.landscape"), ("16x9", 16.0 / 9, "rectangle.ratio.16.to.9"),
        ("3x4", 3.0 / 4, "rectangle.ratio.3.to.4"), ("2x3", 2.0 / 3, "rectangle.portrait"), ("9x16", 9.0 / 16, "rectangle.ratio.9.to.16")]

    /// The width ÷ height an aspect pick fixes on a canvas: nil for Free (and an unknown key), the canvas's own for Original.
    static func cropRatio(key: String, canvas: CGSize) -> Double? {
        key == "original" ? Double(canvas.width / max(canvas.height, 1)) : cropAspects.first { $0.key == key }?.ratio
    }

    var cropCanvas: CGSize { CGSize(width: snapshot.width, height: snapshot.height) }

    /// The frame differs from the whole canvas at 0°: there is something to apply (or cancel).
    var cropDirty: Bool {
        guard selectedTool == .crop, let crop else { return false }
        return crop.angle != 0 || abs(crop.rect.minX) > 0.5 || abs(crop.rect.minY) > 0.5
            || abs(crop.rect.width - cropCanvas.width) > 0.5 || abs(crop.rect.height - cropCanvas.height) > 0.5
    }
    /// ✓ is enabled when the frame is not empty and is not the untouched canvas.
    var cropCanApply: Bool { !busy && cropDirty && (crop?.rect.width ?? 0) >= 1 && (crop?.rect.height ?? 0) >= 1 }

    /// The frame back on the whole canvas at 0°, free aspect (opening the tool, ✕, a revision from elsewhere). After ✓
    /// the pick is kept (`keeping`), so the next crop of a set stays on the ratio. The frame is the whole canvas even
    /// when rounding left it a pixel off the ratio: nothing to apply until a handle moves.
    func resetCrop(keeping key: String = "free") {
        guard selectedTool == .crop else { crop = nil; return }
        let ratio = Self.cropRatio(key: key, canvas: cropCanvas)
        crop = ImagesCropDraft(rect: CGRect(origin: .zero, size: cropCanvas), aspect: ratio, angle: 0)
        cropBase = crop?.rect
        cropAspectKey = ratio == nil ? "free" : key
    }
    func cancelCrop() { resetCrop() }

    /// A handle drag or move produced `rect`: the geometry keeps it inside the (rotated) canvas and on the aspect.
    /// `slide`: the frame was moved, so it keeps its size and slides back inside (a resize clips instead).
    func setCropRect(_ rect: CGRect, slide: Bool = false) {
        guard var draft = crop else { return }
        draft.rect = ImagesCanvasGeometry.crop(rect, canvas: cropCanvas, aspect: draft.aspect, angle: draft.angle, slide: slide)
        crop = draft
        cropBase = draft.rect
    }
    /// A crop drag was cancelled (a second finger turned it into a pinch): the frame, and the base Straighten fits from,
    /// go back to what they were when it began. Nothing is restored when the image changed meanwhile (`version`): the new
    /// revision already reset the frame. Android twin: ImagesModel.restoreCrop.
    func restoreCrop(_ draft: ImagesCropDraft, base: CGRect?, version: ImagesVersion) {
        guard selectedTool == .crop, crop != nil, snapshot.version == version else { return }
        crop = draft
        cropBase = base
    }
    /// Straighten fits every angle from the frame the user last set (not from the already shrunk one), so going back
    /// toward 0° gives the size back.
    func setCropAngle(_ angle: Double) {
        guard var draft = crop else { return }
        draft.angle = min(45, max(-45, angle))
        draft.rect = ImagesCanvasGeometry.crop(cropBase ?? draft.rect, canvas: cropCanvas, aspect: draft.aspect, angle: draft.angle, slide: true)
        crop = draft
    }
    /// An aspect preset by key (`ratio` nil is free).
    func setCropAspect(key: String) {
        let ratio = Self.cropRatio(key: key, canvas: cropCanvas)
        cropAspectKey = key
        setCropAspect(ratio, keepKey: true)
    }
    func setCropAspect(_ ratio: Double?, keepKey: Bool = false) {
        guard var draft = crop else { return }
        if !keepKey { cropAspectKey = Self.cropAspects.first { $0.ratio == ratio && $0.key != "original" }?.key ?? "free" }
        draft.aspect = ratio
        draft.rect = ImagesCanvasGeometry.crop(draft.rect, canvas: cropCanvas, aspect: ratio, angle: draft.angle)
        crop = draft
        cropBase = draft.rect
    }

    /// A straightened frame stays this many pixels inside the canvas edge. The engine turns the canvas upright and
    /// resamples it, so a corner exactly on the edge lands on a half-covered pixel (alpha < 255 without a Background fill).
    nonisolated static let cropMargin = 1.0

    /// The `image.crop` frame for `draft` on `canvas`, in whole pixels. Both edges are rounded and the size derived, so
    /// x + width never passes the canvas; at 0° the result is clamped to the canvas. A straightened frame turns about its
    /// centre, so after rounding the centre is placed again so no rotated corner lands outside, or on the edge
    /// (`cropMargin`): either would leave a transparent band. Rounding can grow the size by a pixel; the size then shrinks
    /// along the frame's ratio until a whole-pixel position exists. Android twin: ImagesCrop.frame.
    nonisolated static func cropFrame(_ draft: ImagesCropDraft, canvas: CGSize) -> (x: Int, y: Int, width: Int, height: Int) {
        let width = Int(canvas.width), height = Int(canvas.height), r = draft.rect
        func round(_ v: CGFloat) -> Int { Int(floor(Double(v) + 0.5)) }
        let x0 = round(r.minX), x1 = round(r.maxX), y0 = round(r.minY), y1 = round(r.maxY)
        var w = max(1, x1 - x0), h = max(1, y1 - y0)
        if draft.angle == 0 {
            let x = min(max(x0, 0), width - 1), y = min(max(y0, 0), height - 1)
            return (x, y, min(max(x1, x + 1), width) - x, min(max(y1, y + 1), height) - y)
        }
        let radians = draft.angle * .pi / 180, k = abs(cos(radians)), s = abs(sin(radians)), eps = 1e-6
        while true {
            let hx = (Double(w) * k + Double(h) * s) / 2, hy = (Double(w) * s + Double(h) * k) / 2
            // The centre (x + w/2) keeps the rotated half-extents, plus the margin, inside: x in [hx + m - w/2, width - hx - m - w/2].
            let xLo = ceil(hx + cropMargin - Double(w) / 2 - eps), xHi = floor(Double(width) - hx - cropMargin - Double(w) / 2 + eps)
            let yLo = ceil(hy + cropMargin - Double(h) / 2 - eps), yHi = floor(Double(height) - hy - cropMargin - Double(h) / 2 + eps)
            if xLo <= xHi && yLo <= yHi {
                return (Int(min(max(Double(x0), xLo), xHi).rounded()), Int(min(max(Double(y0), yLo), yHi).rounded()), w, h)
            }
            if w == 1 && h == 1 { return (min(max(x0, 0), width - 1), min(max(y0, 0), height - 1), 1, 1) }
            // Shrink along the frame's ratio (the aspect when fixed), so 16:9 and 3:2 don't drift a pixel at a time.
            let ratio = draft.aspect ?? Double(w) / Double(h)
            if Double(w) >= Double(h) * ratio { w = max(1, w - 1); h = max(1, Int((Double(w) / ratio).rounded())) }
            else { h = max(1, h - 1); w = max(1, Int((Double(h) * ratio).rounded())) }
        }
    }

    /// The size ✓ will produce (the rounded frame kept inside the canvas), as the toolbar reads it out.
    var cropSize: (width: Int, height: Int)? {
        guard let crop else { return nil }
        let frame = Self.cropFrame(crop, canvas: cropCanvas)
        return (frame.width, frame.height)
    }

    /// ✓: `image.crop` with the frame, deleting the pixels outside it, as one undo step.
    func applyCrop() async {
        guard cropCanApply, let draft = crop else { return }
        let picked = cropAspectKey
        let frame = Self.cropFrame(draft, canvas: cropCanvas)
        await run("image.crop", ["x": .number(Double(frame.x)), "y": .number(Double(frame.y)), "width": .number(Double(frame.width)),
                                 "height": .number(Double(frame.height)), "angle": .number(draft.angle), "deleteCroppedPixels": .bool(true)])
        // The image is a new size: the view that framed the old one (a pan toward a corner, a zoom) would leave the
        // result partly off the canvas, so the result is fitted.
        if error == nil { resetCrop(keeping: picked); zoom = 1; pan = .zero }
    }
}
