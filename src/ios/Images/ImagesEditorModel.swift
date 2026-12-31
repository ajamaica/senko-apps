import SwiftUI
import Observation

/// Which colour the eyedropper fills.
enum ImagesSampleTarget: Sendable { case brush, text }

/// Move's pending free transform (Photoshop's): a raster target scaled or rotated on the canvas, shown as a staged
/// preview re-rendered from the original pixels until ✓ commits it as one `edit.transform` or ✕ drops it. `original`
/// is the target's box when it opened; `rect` and `angle` (degrees clockwise) are where the box is now.
struct ImagesPendingTransform {
    let target: ImagesTransformTarget
    var rect: CGRect
    var angle: Double
    let original: CGRect
    var matrix: [Double] { ImagesCanvasGeometry.matrix(from: original, to: rect, angle: angle) }
}

/// Crop's open frame: `rect` in document pixels (unrotated, about which `angle` degrees clockwise turns it), the fixed
/// width ÷ height or nil for free, and the straighten angle. It is a draft: no history until ✓.
struct ImagesCropDraft: Equatable {
    var rect: CGRect
    var aspect: Double?
    var angle: Double
}

@MainActor @Observable
final class ImagesEditorModel: Identifiable {
    let id: ImagesProjectID
    let owner: UUID
    let coordinator: ImagesCoordinator
    private(set) var snapshot: ImagesSnapshot
    private(set) var image: CGImage?
    /// A blank image (see `ImagesBlankRule`): the canvas shows its Add slot. Worked out once per snapshot in `receive`.
    private(set) var isBlank = false
    var busy = false
    private var saveAfterWork = false
    var error: String?
    var selectedTool: ImagesTool.Inspector?
    var pathName = "work"
    var selectedKnot: ImagesVectorPath.Hit?
    var anchorX = ""
    var anchorY = ""
    var anchorVersion: ImagesVersion?
    var anchorPath: ImagesVectorPath?
    var transformKey = ""
    /// Move: a tap picks the top-most layer under it (Auto-Select), and drags snap to the canvas and other layers.
    var autoSelect = true
    var snapEnabled = true
    /// Move's open free transform; see `ImagesPendingTransform`. Undo and an edit from elsewhere cancel it; leaving
    /// the tool, saving, sharing and Done commit it.
    private(set) var pending: ImagesPendingTransform?
    /// A tap on no layer at all put Move's handles away; the next pick or drag brings them back.
    var moveHandlesHidden = false
    /// Adjust's pending dial values and look (ImagesEditorModel+Adjust.swift), shown through `staged` until one "Adjust"
    /// commit. Only `changeAdjust` writes it.
    private(set) var adjust = ImagesAdjustSession()
    /// The layer the pending values belong to (the active one when they became pending); nil while nothing is pending.
    @ObservationIgnored private(set) var adjustLayer: UInt64?
    /// The Adjust commit in flight: a second Done, or a tool switch racing it, waits for it instead of committing again.
    @ObservationIgnored var adjustCommit: Task<Bool, Never>?
    /// Crop's open frame (nil outside the tool); `cropAspectKey` is the aspect menu's pick (free, original, 1x1, 4x3, 3x2, 16x9, 3x4, 2x3, 9x16).
    var crop: ImagesCropDraft?
    var cropAspectKey = "free"
    @ObservationIgnored private var cropRevisionChanged = false
    /// The frame as the user last set it (drag, aspect), before Straighten shrank it to fit.
    @ObservationIgnored var cropBase: CGRect?
    /// Live (staged) renders of a Move drag or pending transform, off the main actor through the coordinator.
    @ObservationIgnored let staged: ImagesStagedPreview
    /// The Layers panel's thumbnails (observable themselves), rendered through the coordinator.
    @ObservationIgnored let thumbnails: ImagesThumbnails
    /// Adjust's look tiles (observable themselves): the selected layer with each look, at the committed revision.
    @ObservationIgnored let adjustTiles: ImagesAdjustTiles
    /// Adjust's panel shows "All adjustments" (today's list and forms) instead of its dials. Kept here, not in the
    /// panel, so a fold, unfold or turn keeps the page; another tool goes back to the dials.
    var adjustListOpen = false
    /// The phone panel shows its Looks page instead of its Dials page (the header's Looks toggle); on a tabletop, the
    /// looks row opened above the dials when the flat half is too short for both. Kept here so a fold or turn keeps it.
    var adjustLooksOpen = false
    /// The Layers panel's collapsed groups: panel state (not the file's `expanded`), here so it outlives the panel
    /// when the layout switches (phone ↔ wide).
    var collapsedLayers: Set<UInt64> = []
    /// The Layers panel's inline rename in progress: the layer, the typed name, and the panel showing its field. Kept here
    /// (not in the panel) so the other layout's panel resumes it when the editor folds, unfolds or turns.
    var layerRename: ImagesLayerRename?
    /// The owning panel's live text: the field's text stays in the panel while typing (a model write per keystroke
    /// re-renders mid-typing and drops keys), so a commit from outside the field (a canvas touch, another tool, Done)
    /// reads it here.
    @ObservationIgnored var layerRenameSource: (owner: UUID, text: () -> String)?
    /// How long a rename a panel let go of waits for another panel to take it before it commits.
    @ObservationIgnored var layerRenameGrace: Duration = .milliseconds(150)
    /// Bumped whenever the rename changes hands or ends, so a grace timer started for an earlier hand-over never commits
    /// a later one.
    @ObservationIgnored private var layerRenameGeneration = 0
    /// Move's Position & size sheet is open. Presented from the editor root, so a layout switch keeps it (and its fields).
    var positioning = false
    /// A text field of the editor has focus (a layer's inline rename): single-key canvas shortcuts stand down.
    var textEditing = false
    var toolVersion: ImagesVersion?
    var textLayer: UInt64?
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
    var brushSize = 24.0
    var brushHardness = 1.0
    var brushOpacity = 1.0
    var brushFlow = 1.0
    var brushSpacing = 0.1
    var brushSmoothing = 0.0
    var brushBlend = "normal"
    // style: exception (Document and canvas content: the brush's starting paint colour, put on the canvas)
    var brushColor = Color(red: 0.69, green: 0.27, blue: 0.12)
    /// The wide layout's background colour (the foreground is `brushColor`); swap trades them, as Photoshop's X.
    var secondaryColor = defaultSecondaryColor
    // style: exception (Document and canvas content: the background paint colour, white)
    static let defaultSecondaryColor = Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1)
    /// The arrangement the editor shows (`ImagesLayout.mode` of its area). The view sets it; nothing else depends on
    /// it changing, so a fold, unfold or rotation keeps the tool, zoom, pan, an open transform and every sheet.
    var layoutMode: ImagesLayoutMode = .compact
    /// The canvas's fit scale (image pixels to points at zoom 1), for the zoom as a percentage of actual pixels.
    var fitScale: CGFloat = 1
    var erasing = false
    /// The tool the Pencil's eraser switch left, to go back to.
    private var pencilEraserReturn: ImagesTool.Inspector?
    /// The tool before this one, for the Pencil's Switch Previous.
    private(set) var previousTool: ImagesTool.Inspector?
    /// The marquee's shape and how it combines with the current selection (`select.rect`'s `ellipse` and `mode`).
    var selectEllipse = false
    var selectMode = "replace"
    /// The eyedropper is armed for this colour: the canvas's next tap samples it.
    var sampling: ImagesSampleTarget?
    var text = ""
    var textSize = 48.0
    // style: exception (Document and canvas content: the text layer's starting colour)
    var textColor = Color.black { didSet { textColorEdited = true } }
    var textColorEdited = false
    var commands: [ImagesRegisteredCommand] = []
    var commandSearch = ""
    /// The open command's settings (Effects, More, a layer's adjustment); nil with none open. Only `openCommand` and
    /// `closeCommand` change it.
    private(set) var commandSettings: ImagesCommandSettings?
    var selectedCommand: ImagesRegisteredCommand? { commandSettings?.command }
    /// The command that closed last under the open tool: its list comes back at that row, not at the top.
    @ObservationIgnored var commandToReveal: String?
    var agentNotice = false
    /// The last save failed; the title says "Not saved" until a save succeeds.
    var saveFailed = false
    static let agentNoticeSeconds: Duration = .seconds(6)
    /// How long after the last finished edit the editor saves by itself, as Android and Office do.
    var autosaveDelay: Duration = .seconds(2)
    /// The wait before an autosave; injectable so tests need not sleep.
    @ObservationIgnored var autosaveSleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    /// Closed or deleted: nothing is left to save.
    @ObservationIgnored private var ended = false {
        didSet { if ended { exported.forEach { $0.remove() }; exported = [] } }
    }
    /// A canvas gesture (stroke, selection, path or transform drag) is in progress. An autosave never starts
    /// then: its busy period would cancel the gesture and drop the stroke.
    @ObservationIgnored private(set) var gestureActive = false
    /// Moves when a canvas gesture or an Adjust dial drag starts or ends (the holds themselves are not observed):
    /// Adjust's look tiles hold their reads over either and ask again after it.
    private(set) var gestureTick = 0
    /// An Adjust dial is being dragged: a hold of its own, like `layerDragActive` (a save mid-drag would disable the
    /// panel and cancel the drag; ending it never releases a canvas gesture's hold).
    @ObservationIgnored private(set) var adjustDragActive = false
    /// Adjust's look tiles wait while a canvas gesture or a dial drag is on (ruling 2).
    var adjustTilesBlocked: Bool { ImagesAdjustTiles.blocked(gesture: gestureActive, dragging: adjustDragActive) }
    /// A Layers row is being dragged: a hold of its own (it never releases a canvas gesture's hold, nor the reverse).
    @ObservationIgnored private(set) var layerDragActive = false
    /// Ask Senko on the open image (phase 4): the chat engine's host for it, made when the panel first opens and dropped
    /// by `close()` and the editor going away (ImagesAskTeardown). The host holds this model strongly.
    private(set) var askHost: ImagesEditorHost?
    /// The panel's hold on the image's chat: open while the panel shows; closing it stops a running message.
    private(set) var askSession: EditorChatSession?
    /// Tests: where the panel's chat comes from (nil: the image's own chat, or the `-imagesAskFake` scripted chat).
    @ObservationIgnored var askLoadVM: ((DocumentRef) async -> AIChatViewModel)?
    /// Tests: where senko_picture's pictures come from (nil: ImagesAskLaunch.pictures()).
    @ObservationIgnored var askPictures: ImagesPictureGenerator?
    /// Ask Senko's panel is open.
    var askOpen = false
    /// The panel's Minimize: the panel is hidden (`askOpen` false) and its chat stays attached, so a running message goes
    /// on; Ask Senko brings it back (`openAsk`). Every other way the panel opens or goes clears it.
    private(set) var askMinimized = false
    /// The panel's chat is running a message (EditorAskWatch): the Ask button's ring while the panel is minimized.
    private(set) var askWorking = false
    @ObservationIgnored private var askWatch: EditorAskWatch?
    /// A document chat's tap opened this image: the editor opens the panel as it appears (`open(_:current:coordinator:)`).
    @ObservationIgnored var askOnAppear = false
    /// An Ask Senko host holds the image, from Senko's first change in a message until the message ends: `busy` stays
    /// set, so no stroke, key or menu command starts, and the autosave waits; the host's steps go through `askStep`. The
    /// save runs after `releaseAsk`.
    private(set) var askHolding = false
    /// Ask Senko's temporary selection channel (chip off) left on the marked canvas because Smart Object contents Senko
    /// opened couldn't close: the selection is put back from it and it is deleted as soon as that canvas is active again.
    @ObservationIgnored var askLeftChannel: (canvas: UInt64, channel: String)?
    /// The Ask Senko host holding the image now (`holdForAsk(_:)`): only it may step or let go, so a host whose message
    /// ends late can never act on a newer holder's image.
    @ObservationIgnored private var askHolder: ObjectIdentifier?
    /// Finished exports, each until its share sheet has gone: one after the other. What was never offered goes with the editor.
    private var exported: [ImagesExportFile] = [] { didSet { stayedToShare = false } }
    /// The finished export waiting to be shared, or being shared.
    var sharing: ImagesExportFile? { exported.first }
    /// `leave` kept the image open for `sharing` once: the next one closes.
    @ObservationIgnored private var stayedToShare = false
    /// How many exports were asked for and aren't over: one may still wait for other work (ImagesShell.swift).
    @ObservationIgnored var exports = 0
    /// Close was tapped: a second tap waits for the first.
    @ObservationIgnored private var leaving = false
    /// `close()` is running: no Ask Senko host may take the image now (it waits for a host's squash instead).
    private(set) var closing = false
    /// How long `close()` waits for an Ask Senko host to squash and let go of the image (tests shorten it).
    @ObservationIgnored var askStopBound: Duration = .seconds(10)
    /// How long `waitUntilIdle` waits for running work (tests shorten it).
    @ObservationIgnored var idleWaitBound: Duration = .seconds(10)

    init(snapshot: ImagesSnapshot, owner: UUID, coordinator: ImagesCoordinator) {
        id = snapshot.version.project
        self.owner = owner
        self.coordinator = coordinator
        self.snapshot = snapshot
        brushSize = ImagesStartSizes.brushSize(width: snapshot.width, height: snapshot.height)
        let worker = coordinator, project = snapshot.version.project, session = snapshot.version.session
        staged = ImagesStagedPreview { steps, revision in
            let frame = try await worker.stagePreview(steps, expected: .init(project: project, session: session, revision: revision))
            guard let image = ImagesRaster.cgImage(bytes: frame.rgba, width: frame.width, height: frame.height) else { throw ImagesFailure.corrupt }
            return image
        }
        thumbnails = ImagesThumbnails { layer, revision in
            let frame = try await worker.layerThumbnail(layer, size: ImagesThumbnails.pixelSize,
                                                        expected: .init(project: project, session: session, revision: revision))
            guard let image = ImagesRaster.cgImage(bytes: frame.rgba, width: frame.width, height: frame.height) else { throw ImagesFailure.corrupt }
            return image
        }
        adjustTiles = ImagesAdjustTiles { layer, look, revision in
            // Only the look's steps, never the dials: a tile is the look on the committed layer.
            let frame = try await worker.layerPreview(layer, size: ImagesAdjustTiles.pixelSize, steps: ImagesAdjustRules.lookSteps(look),
                                                      expected: .init(project: project, session: session, revision: revision))
            guard let image = ImagesRaster.cgImage(bytes: frame.rgba, width: frame.width, height: frame.height) else { throw ImagesFailure.corrupt }
            return image
        }
        receive(snapshot)
    }
    deinit {
        let worker = coordinator
        let project = id
        let lease = owner
        Task { await worker.detach(project, owner: lease) }
    }
    func receive(_ value: ImagesSnapshot) {
        guard value.version.project == id, value.version.session == snapshot.version.session,
              value.version.revision >= snapshot.version.revision else { return }
        // A delayed pre-save snapshot of the same revision cannot undo a
        // confirmed save indication. Later revisions are always accepted.
        if value.version == snapshot.version && snapshot.isSaved && !value.isSaved { return }
        let canvasChanged = snapshot.document?.canvasId != value.document?.canvasId
        if canvasChanged {
            zoom = 1; pan = .zero;pathName = "work";selectedKnot = nil;anchorVersion = nil;transformKey = ""
            // Another canvas's layer ids are other layers.
            collapsedLayers = []; thumbnails.reset(); adjustTiles.reset()
        } else if let document = value.document {
            // Deleted or merged layers drop out of the thumbnail cache.
            thumbnails.retain(Set(document.flattenedLayers.map(\.id)))
        }
        // A rename whose layer went away (undo, an agent edit, another canvas) has nothing left to name.
        if let rename = layerRename, canvasChanged || value.document?.flattenedLayers.contains(where: { $0.id == rename.id }) != true {
            cancelLayerRename()
        }
        // "Updated by Senko" is for the chat's write from outside. While Ask Senko holds the image, a chat write came
        // through its host (ImagesOffloadBridge refuses any other while held): Senko's own change in the message, which the
        // panel's row reports with its one Undo.
        if value.agentRevision != snapshot.agentRevision, value.agentRevision == value.version.revision, !askHolding {
            agentNotice = true
        }
        // Our own edits commit (and clear) a pending transform before they run, so a new revision arriving while one
        // is open came from elsewhere (an agent, another window): the pending box no longer matches the pixels.
        if value.version.revision != snapshot.version.revision {
            if pending != nil { cancelPending() }
            if crop != nil { cropRevisionChanged = true }
            // A staged frame was drawn from the old pixels; the new snapshot replaces it.
            staged.cancel()
        }
        let revisionMoved = value.version.revision != snapshot.version.revision || canvasChanged
        snapshot = value
        // Pending Adjust values over a revision they were not committed into: kept, committed on top, or dropped.
        if revisionMoved { adjustRevisionMoved() }
        if cropRevisionChanged { cropRevisionChanged = false; resetCrop() }
        image = ImagesRaster.cgImage(bytes: value.rgba, width: value.width, height: value.height)
        let layerCount = value.document?.flattenedLayers.count ?? 0
        isBlank = ImagesBlankRule.isBlank(layerCount: layerCount, canUndo: value.canUndo, canRedo: value.canRedo,
                                          uniform: layerCount == 1 && !value.canUndo && !value.canRedo
                                              && ImagesBlankRule.isUniform(rgba: value.rgba, width: value.width, height: value.height))
        if value.isSaved { saveFailed = false }
    }
    func observe() async {
        commands = (try? await coordinator.commands(id)) ?? []
        for await value in await coordinator.updates(id) {
            guard !Task.isCancelled else { break }
            receive(value)
        }
    }
    func apply(_ operation: ImagesOperation) async {
        // Undo and Redo drop a layer name being typed: applied after them it would be a new step that wipes the redo.
        // Any other image command (rotate, flip, resize, invert) applies it first, as Android keeps it.
        switch operation {
        case .undo, .redo: endLayerRename(commit: false)
        default: if let rename = commitLayerRename() { _ = await rename.value }
        }
        // Undo (and Redo) drop an unapplied crop frame: Undo steps back out of it, not past it.
        if cropDirty {
            resetCrop()
            if case .undo = operation { return }
        }
        // Undo (and Redo) drop an open free transform: Undo steps back out of it, not past it.
        if pending != nil {
            cancelPending()
            if case .undo = operation { return }
        }
        // Adjust's pending values: Undo clears them (Reset, History untouched), Redo waits, anything else commits them first.
        // A commit already started (values taken, not landed yet) lands before Undo or Redo, which then act on it.
        if adjustCommit != nil, operation.isHistoryStep { _ = await commitAdjust() }
        switch operation {
        case .undo: if undoAdjust() { return }
        case .redo: if adjust.isPending { return }
        default: guard await commitAdjust() else { return }
        }
        guard !busy else { return }
        busy = true
        defer { finishWork() }
        do { receive(try await coordinator.apply(operation, expected: snapshot.version)) }
        catch { self.error = Self.message(error); await refresh() }
    }
    /// `then` and `label`: more steps after the command, all landing as one History step named `label`.
    func run(_ id: String, _ params: [String: ImagesJSON] = [:], expected: ImagesVersion? = nil,
             then: [ImagesCommandRequest] = [], as label: String? = nil) async {
        // Any other edit lands on the transformed pixels: commit the open transform first.
        if pending != nil { await commitPending() }
        // Adjust's pending values too (a layer selection, a stroke, any command), as one "Adjust" step before it. A
        // caller's `expected` that was current moves past that commit with it; a failed commit runs nothing.
        var expected = expected
        if adjustUnsettled {
            let current = expected == snapshot.version
            guard await commitAdjust() else { return }
            if current { expected = snapshot.version }
        }
        guard !busy else { return }
        error = nil
        agentNotice = false
        busy = true
        defer { finishWork() }
        do {
            let at = expected ?? snapshot.version
            if let label { receive(try await coordinator.commit([.init(id:id, params:params)] + then, label:label, expected:at)) }
            else { receive(try await coordinator.run(.init(id:id, params:params), expected:at)) }
            commands = try await coordinator.commands(self.id)
        } catch { self.error = Self.message(error); await refresh() }
    }
    func addImage(_ image: ImagesImportedImage) async {
        // Adjust's pending values land on the layer they were set on, before the new one goes above it.
        guard await commitAdjust() else { return }
        guard !busy else { return }
        busy = true
        defer { finishWork() }
        do {
            receive(try await coordinator.placeImage(image, expected:snapshot.version))
            openLayersAfterAdding()
            commands = try await coordinator.commands(id)
        } catch { self.error = Self.message(error); await refresh() }
    }
    func addImage(from url: URL) async {
        guard await commitAdjust() else { return }
        guard !busy else { return }
        busy = true
        defer { finishWork() }
        do {
            receive(try await coordinator.placePickedFile(from:url, expected:snapshot.version))
            openLayersAfterAdding()
            commands = try await coordinator.commands(id)
        } catch { self.error = Self.message(error); await refresh() }
    }
    /// The new layer's place: Layers, instead of the tool that was open and its command's settings.
    private func openLayersAfterAdding() {
        closeCommand()
        selectedTool = .layers
    }
    var colorHex: String { Self.hex(brushColor) }
    /// Foreground ↔ background: the brush paints with what was the background.
    func swapColors() { (brushColor, secondaryColor) = (secondaryColor, brushColor) }
    static func hex(_ value: Color) -> String {
        let color = UIColor(value).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green:&g, blue:&b, alpha:&a)
        return String(format:"#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
    }
    /// `paint.stroke`'s points: `[x, y]`, or with the Pencil `[x, y, pressure, tiltX, tiltY]`.
    nonisolated static func strokePoints(_ points: [CGPoint], stylus: [CanvasStylus?]) -> [ImagesJSON] {
        points.enumerated().map { index, point in
            let sample = index < stylus.count ? stylus[index] : nil
            return .array([.number(Double(point.x)), .number(Double(point.y))]
                + (sample.map { [.number($0.pressure), .number($0.tiltX), .number($0.tiltY)] } ?? []))
        }
    }
    /// Pressure sizes the stroke by the brush's own default; the tilt needs Brush Projection, which leans the tip's footprint.
    func stroke(_ points: [CGPoint], stylus: [CanvasStylus?] = [], expected: ImagesVersion? = nil) async {
        guard !points.isEmpty else { return }
        var params: [String: ImagesJSON] = ["points":.array(Self.strokePoints(points, stylus: stylus)),
            "size":.number(brushSize), "color":.string(colorHex), "erase":.bool(erasing),
            "hardness":.number(brushHardness),"opacity":.number(brushOpacity),"flow":.number(brushFlow),
            "spacing":.number(brushSpacing),"smoothing":.number(brushSmoothing),"mode":.string(brushBlend)]
        if stylus.contains(where: { $0 != nil }) {
            params["brush"] = .object(["shapeDynamics": .object(["enabled": .bool(true), "brushProjection": .bool(true)])])
        }
        // A photo that was added, text, a shape and a group hold no pixels to paint: the stroke gets a layer of its own
        // above, as one step. The eraser has nothing to bring or to erase there, and says which layer it wants.
        let document = snapshot.document
        if ImagesPaintRules.needsOwnLayer(kind: document?.active?.kind, hasMask: document?.active?.hasMask ?? false,
                editsChannel: ImagesPaintRules.editsChannel(quickMask: document?.quickMask, target: document?.channels?.target.kind)) {
            if erasing { error = String(localized: "Select a pixel layer to erase."); return }
            await run("layer.new.layer", expected: expected, then: [.init(id: "paint.stroke", params: params)],
                      as: ImagesPaintRules.historyLabel) // l10n-ok: an engine History label; History translates it
            return
        }
        await run("paint.stroke", params, expected:expected)
    }
    func select(from start: CGPoint, to end: CGPoint, expected: ImagesVersion? = nil) async {
        let x = min(start.x, end.x), y = min(start.y, end.y)
        await run("select.rect", ["x":.number(Double(Int(x))), "y":.number(Double(Int(y))),
            "width":.number(Double(max(1, Int(abs(end.x-start.x))))), "height":.number(Double(max(1, Int(abs(end.y-start.y))))),
            "mode":.string(selectMode), "ellipse":.bool(selectEllipse)], expected:expected)
    }
    /// The colour under `point` (document pixels): the 3×3 average of every layer, as the eyedropper picks it.
    /// Nil while other work runs or when the engine refuses. A read: the document, its revision (so open tool
    /// drafts such as Text's) and its saved state are unchanged, and no autosave is scheduled.
    func sampleColor(at point: CGPoint) async -> Color? {
        guard !busy else { return nil }
        error = nil
        busy = true
        var edited = false
        defer { finishWork(autosave:edited) }
        do {
            let (result, changed) = try await coordinator.read(.init(id:"document.sampleColor", params:["x":.number(Double(point.x)),
                "y":.number(Double(point.y)), "size":.number(3), "sampleLayer":.string("all")]), expected:snapshot.version)
            // A floating selection was dropped first: that edit is in the snapshot and saves as usual.
            if let changed { receive(changed); edited = true }
            guard case .array(let parts) = result, parts.count == 4 else { return nil }
            let rgba = parts.compactMap { if case .number(let v) = $0 { v } else { nil } }
            guard rgba.count == 4 else { return nil }
            // style: exception (Document and canvas content: the colour sampled from the image)
            return Color(.sRGB, red:rgba[0], green:rgba[1], blue:rgba[2], opacity:rgba[3])
        } catch { self.error = Self.message(error); await refresh(); return nil }
    }
    /// The eyedropper's tap: samples `point` into the armed colour and disarms it.
    func pickSample(at point: CGPoint) async {
        guard let target = sampling else { return }
        sampling = nil
        guard let color = await sampleColor(at:point) else { return }
        switch target {
        case .brush: brushColor = Self.opaque(color)
        case .text: textColor = color
        }
    }
    /// Whether the eyedropper is armed for `target`, as the swatch row's toggle.
    func samplingBinding(_ target: ImagesSampleTarget) -> Binding<Bool> {
        Binding(get: { [weak self] in self?.sampling == target }, set: { [weak self] on in self?.sampling = on ? target : nil })
    }
    private static func opaque(_ color: Color) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green:&g, blue:&b, alpha:&a)
        // style: exception (Document and canvas content: a paint colour made opaque)
        return Color(.sRGB, red:r, green:g, blue:b, opacity:1)
    }
    /// The Pencil's double tap or squeeze. The eraser switch goes back to the tool it left; on compact layouts it is
    /// Brush's Paint/Erase, as the E key.
    func pencil(_ action: CanvasPencilAction) {
        guard !busy, !formChangeWaits else { return }
        let brush = selectedTool == .paint || selectedTool == .erase
        switch action {
        case .eraser:
            if brush, erasing {
                let back = pencilEraserReturn ?? .paint
                erasing = false
                pencilEraserReturn = nil
                if back != selectedTool { openTool(back) }
            } else {
                pencilEraserReturn = selectedTool
                performShortcut(.toolErase)
            }
        case .previousTool:
            if let previousTool, previousTool != selectedTool { openTool(previousTool) }
        case .palette:
            if !brush { openTool(.paint) }
        }
    }
    func openTool(_ tool: ImagesTool.Inspector?) {
        // An open command is cancelled first; a tool opened from the strip starts its list at the top.
        closeCommand()
        commandToReveal = nil
        // Erase is Brush in erase mode (its own tool on wide layouts); Brush picked after it paints again.
        if tool == .erase { erasing = true } else if tool == .paint, selectedTool == .erase { erasing = false }
        // Another tool finishes a layer name being typed (applied, as a tap elsewhere).
        if tool != selectedTool {
            commitLayerRename(); if selectedTool != nil { previousTool = selectedTool }
            // Adjust opens on its dials again.
            adjustListOpen = false
        }
        selectedTool = tool; toolVersion = snapshot.version
        // Crop opens on the whole canvas; leaving it with an unapplied frame cancels (asks nothing).
        if tool == .crop { resetCrop() } else { crop = nil; cropAspectKey = "free" }
        if tool == .text { loadTextFields() }
        // Leaving Move commits its open transform, and leaving Adjust its pending values (or a Done still in flight lands).
        // That commit is a new revision: the tool opened meanwhile records its version again once it lands (and Text
        // reloads its fields unless they were edited), so it isn't stale from the start.
        let commitsTransform = pending != nil && tool != .move
        let commitsAdjust = adjustUnsettled && tool != .adjustments
        if commitsTransform || commitsAdjust {
            let loaded = (text, textSize)
            Task {
                if commitsTransform { await commitPending() }
                if commitsAdjust { await commitAdjust() }
                guard selectedTool == tool else { return }
                toolVersion = snapshot.version
                if tool == .text, text == loaded.0, textSize == loaded.1, !textColorEdited { loadTextFields() }
            }
        }
    }
    /// Text's fields from the active layer (a type layer edits; anything else starts a new one).
    private func loadTextFields() {
        textLayer = snapshot.document?.active?.text == nil ? nil : snapshot.document?.activeLayer
        text = snapshot.document?.active?.text?.text ?? ""
        textSize = snapshot.document?.active?.text?.sizePt
            ?? ImagesStartSizes.textSize(width: snapshot.width, height: snapshot.height, resolution: snapshot.document?.resolution)
        if let rgba = snapshot.document?.active?.text?.colorRGBA,rgba.count == 4 {
            // style: exception (Document and canvas content: the text layer's own colour)
            textColor = Color(red:rgba[0]/255,green:rgba[1]/255,blue:rgba[2]/255,opacity:rgba[3]/255)
        }
        textColorEdited = false
    }
    /// The top of Text's size slider, which follows the image.
    var textSizeLimit: Double {
        ImagesStartSizes.textSizeLimit(width: snapshot.width, height: snapshot.height, resolution: snapshot.document?.resolution)
    }
    func commitText() async {
        guard !text.isEmpty else { return }
        var params: [String:ImagesJSON] = ["text":.string(text),"size":.number(textSize)]
        if textLayer == nil || textColorEdited {
            var r:CGFloat = 0,g:CGFloat = 0,b:CGFloat = 0,a:CGFloat = 0
            UIColor(textColor).getRed(&r,green:&g,blue:&b,alpha:&a)
            params["color"] = .array([r,g,b,a].map{.number(Double($0))})
        }
        if let textLayer { params["layer"] = .number(Double(textLayer)) }
        else {
            // New text starts centred on the image, where it is seen and Move can take it.
            let anchor = ImagesStartSizes.textAnchor(width: snapshot.width, height: snapshot.height, size: textSize,
                                                     resolution: snapshot.document?.resolution)
            params["x"] = .number(anchor.x); params["y"] = .number(anchor.y); params["align"] = .string("center")
        }
        await run(textLayer == nil ? "type.create" : "type.edit",params,expected:toolVersion)
        if error == nil { openTool(.text) }
    }
    /// Image Size's Apply. The sheet owns the typed values; this validates and runs the command.
    func resize(width w: Int, height h: Int) async {
        guard ImagesTool.resizeRange.contains(w), ImagesTool.resizeRange.contains(h) else {
            error = "Enter whole pixel dimensions from 1 to 16384. The canvas can contain up to 24 million pixels."
            return
        }
        await run("image.imageSize", ["width":.number(Double(w)), "height":.number(Double(h)), "resample":.string("lanczos")])
    }
    func rename(to title: String) async {
        guard let title = ImagesChrome.validTitle(title) else { return }
        do { try await coordinator.rename(id, title: title) }
        catch { self.error = Self.message(error) }
    }
    /// The app left the foreground: Ask Senko's panel closes and its running message stops, squashing what it did into
    /// one step (and letting go of the image, for a while: `stopAsk`), a name being typed is applied, then the image saves
    /// (after the squash, when the message is still ending).
    func enteredBackground() async {
        closeAsk()
        // Past the bound (a picture that ignores Stop), the host squashes what landed and lets go now, so the image
        // saves before the app suspends; that host is replaced when the panel opens again.
        if !(await stopAsk(bound: askStopBound)) { await askHost?.abandonHold() }
        // Work in flight (an autosave, an edit) would refuse the rename: it waits its turn instead.
        if layerRename != nil { await waitUntilIdle() }
        if let rename = commitLayerRename() { _ = await rename.value }
        await save()
    }
    /// Deletes the project. Closes the live session first (without saving what is about to go).
    func delete() async -> Bool {
        // A confirmed delete must not be dropped because an (auto)save is running: wait for it.
        autosaveTask?.cancel()
        await waitUntilIdle()
        guard !busy else { error = String(localized: "Photos is still working. Try deleting again in a moment."); return false }
        busy = true
        defer { finishWork() }
        do {
            try await coordinator.close(id, owner: owner, saving: false)
            saveAfterWork = false
            try await coordinator.delete(id)
            ended = true
            return true
        } catch { self.error = Self.message(error); return false }
    }
    func save() async {
        if pending != nil { await commitPending() }
        guard !busy else { saveAfterWork = true; return }
        busy = true
        autosaveTask?.cancel()
        defer { finishWork(autosave: false) }
        do {
            let receipt = try await coordinator.save(expected: snapshot.version)
            // Never mark a later edit (or a reopened session) saved on an old receipt.
            if receipt.matches(snapshot.version) { await refresh() }
            saveFailed = false
        } catch { self.error = Self.message(error); saveFailed = true }
    }
    /// Exports the image as `format` for the share sheet.
    func share(_ format: String) async {
        // What the canvas shows goes out: an open free transform and Adjust's pending values are committed first.
        guard !busy, await prepareForExport(), !busy else { return }
        busy = true
        defer { finishWork() }
        do {
            let result = try await coordinator.export(id, format: format)
            exported.append(try ImagesExportFile(ImagesExport(bytes: result.bytes, format: format, title: snapshot.title, warnings: result.warnings)))
        } catch { self.error = Self.message(error) }
    }
    /// The share sheet of `sharing` has gone: what that export couldn't keep is said, and the next one's turn comes.
    func shared() {
        guard !exported.isEmpty else { return }
        let warnings = exported.removeFirst().warnings
        if !warnings.isEmpty { error = warnings.joined(separator: "\n") }
    }
    /// Close as the shell's ✕ and "Open in new window" ask for it: after the work running now and an export asked for, but
    /// not after Ask Senko's, which `close()` stops. False: the image is still open, and `error` says why, or there is a file
    /// to share first.
    @discardableResult func leave() async -> Bool {
        guard !leaving else { return false }
        leaving = true
        defer { leaving = false }
        let exporting = exports > 0, end = ContinuousClock.now + idleWaitBound
        while !askHolding, busy || exports > 0, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(50)) }
        guard askHolding || !busy && exports == 0 else { sayStillWorking(); return false }
        if sharing != nil, !stayedToShare {
            stayedToShare = true
            return false
        }
        // The export it waited for failed: the editor is where that is said.
        if exporting, sharing == nil, error != nil { return false }
        return await close()
    }
    func close() async -> Bool {
        closeCommand()
        closing = true
        defer { closing = false }
        // Ask Senko's message stops (closing the panel's chat ends it `.stopped`), squashes and lets go first, for a while
        // (`askStopBound`). Past it, a host still holding the image (a picture generation that outlives Stop) squashes
        // what landed and lets go now (`abandonHold`), so the close goes ahead. The host goes with the editor.
        if askHost != nil || askHolding {
            if !(await stopAsk(bound: askStopBound)) { await askHost?.abandonHold() }
        }
        dropAsk()
        // A name being typed is applied first, as a tap elsewhere would.
        if let rename = commitLayerRename() { _ = await rename.value }
        if pending != nil { await commitPending() }
        // Adjust's pending values are kept as one step; a failed commit keeps the editor open with its error.
        guard await commitAdjust() else { return false }
        guard !busy else { sayStillWorking(); return false }
        busy = true
        defer { finishWork() }
        autosaveTask?.cancel()
        do { try await coordinator.close(id, owner: owner); saveAfterWork = false; ended = true; return true }
        catch { self.error = Self.message(error); return false }
    }
    /// Ends a unit of work. A finished edit (re)starts the autosave countdown: a new edit restarts it,
    /// and a save, close or delete cancels it.
    func finishWork(autosave: Bool = true) {
        busy = false
        if dropAskLeftChannel() { return }
        if saveAfterWork {
            saveAfterWork = false
            Task { await save() }
        } else if autosave {
            scheduleAutosave()
        }
    }
    /// The canvas started a gesture: hold the autosave until it ends.
    func gestureBegan() {
        if !gestureActive { gestureTick &+= 1 }
        gestureActive = true
        autosaveTask?.cancel()
    }
    /// A Layers row drag started: hold the autosave (a save mid-drag would disable the panel and cancel the drag).
    func layerDragBegan() {
        layerDragActive = true
        autosaveTask?.cancel()
    }
    /// An Adjust dial drag started: hold the autosave and the look tiles' reads.
    func adjustDragBegan() {
        if !adjustDragActive { gestureTick &+= 1 }
        adjustDragActive = true
        autosaveTask?.cancel()
    }
    /// The dial drag ended, was cancelled, or its panel went away: release its hold (only its own).
    func adjustDragEnded() {
        guard adjustDragActive else { return }
        adjustDragActive = false
        gestureTick &+= 1
        scheduleAutosave()
    }
    /// Asks for the active layer's look tiles at the committed revision; while a gesture or dial drag holds them the
    /// request waits (nothing reads) and the next one after it catches up.
    func requestAdjustTiles() {
        guard adjustEligible, let layer = snapshot.document?.activeLayer else { return }
        let revision = snapshot.version.revision, blocked = adjustTilesBlocked
        // None's tile is the plain thumbnail (the Layers panel's cache).
        if !blocked { thumbnails.include(layer, revision: revision) }
        adjustTiles.request(layer: layer, revision: revision, blocked: blocked)
    }
    /// The row drag ended, was cancelled, or its panel went away: release its hold.
    func layerDragEnded() {
        guard layerDragActive else { return }
        layerDragActive = false
        scheduleAutosave()
    }
    /// The canvas gesture ended or was cancelled: restart the countdown (an edit it commits restarts it again).
    func gestureEnded() {
        guard gestureActive else { return }
        gestureActive = false
        gestureTick &+= 1
        scheduleAutosave()
    }
    private func scheduleAutosave() {
        autosaveTask?.cancel()
        // An open free transform holds the countdown like a gesture: an autosave never commits it under the person
        // (a save they ask for, going to the background, Share and Done do).
        guard !ended, !gestureActive, !layerDragActive, !adjustDragActive, !askHolding, pending == nil, !snapshot.isSaved else { return }
        let delay = autosaveDelay, sleep = autosaveSleep
        autosaveTask = Task { [weak self] in
            do { try await sleep(delay) } catch { return }
            guard !Task.isCancelled, let self, !self.ended, !self.busy, !self.gestureActive, !self.layerDragActive,
                  !self.adjustDragActive, !self.askHolding,
                  self.pending == nil,
                  !self.snapshot.isSaved else { return }
            await self.save()
        }
    }
    /// Waits (briefly) for running work such as an autosave to finish.
    func waitUntilIdle() async {
        let end = ContinuousClock.now + idleWaitBound
        while busy, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(50)) }
    }
    /// The work outlasted `waitUntilIdle`: what waited on it says so rather than vanish.
    func sayStillWorking() { error = String(localized: "Photos is still working. Try again in a moment.") }
    /// Opens or updates the pending transform (nil closes it; `cancelPending`/`commitPending` say how).
    /// `keepFrame` leaves the staged frame up until the committed snapshot replaces it (no flash of the old pixels).
    func setPending(_ value: ImagesPendingTransform?, keepFrame: Bool = false) {
        pending = value
        if value == nil {
            if !keepFrame { staged.cancel() }
            scheduleAutosave()
        } else { autosaveTask?.cancel() }
    }
    func refresh() async {
        if let value = try? await coordinator.current(id) { receive(value) }
    }
    /// The only writer of `adjust` (ImagesEditorModel+Adjust.swift calls it; views use the Adjust methods). Values
    /// becoming pending belong to `layer` (default: the active one); back to neutral, they belong to none.
    @discardableResult
    func changeAdjust<T>(layer: UInt64? = nil, _ change: (inout ImagesAdjustSession) -> T) -> T {
        let wasPending = adjust.isPending
        let result = change(&adjust)
        if !adjust.isPending { adjustLayer = nil }
        else if !wasPending { adjustLayer = layer ?? snapshot.document?.activeLayer }
        return result
    }
    static func message(_ error: Error) -> String {
        if let bridge = error as? PhotoCraftSession.BridgeError { return bridge.message }
        return error.localizedDescription
    }
}

// MARK: Ask Senko

extension ImagesEditorModel {
    /// The image was closed or deleted (the editor is going away).
    var isEnded: Bool { ended }

    /// Whether an Ask Senko host could take the image now (`holdForAsk` would succeed).
    var askCanHold: Bool { !busy && !ended }

    /// `owner` (the Ask Senko host) holds the image from Senko's first change in a message: false while other work runs,
    /// while the image closes or after it closed.
    func holdForAsk(_ owner: AnyObject) -> Bool {
        guard !closing, askCanHold else { return false }
        busy = true
        askHolding = true
        askHolder = ObjectIdentifier(owner)
        autosaveTask?.cancel()
        return true
    }

    /// `owner`'s hold is over (after its squash). Nothing when another holder has the image.
    /// User edits go on, and the image saves (now, if a save was asked for meanwhile, else after the autosave countdown).
    func releaseAsk(_ owner: AnyObject) {
        guard askHolding, askHolder == ObjectIdentifier(owner) else { return }
        askHolding = false
        askHolder = nil
        finishWork()
    }

    /// One Ask Senko step while `owner` holds the image: `work` runs on the coordinator, and the snapshot it returns is
    /// shown. Errors go back to the host, never to the editor's banner.
    func askStep<T>(_ owner: AnyObject, _ work: (ImagesCoordinator) async throws -> (T, ImagesSnapshot?)) async throws -> T {
        guard askHolding, askHolder == ObjectIdentifier(owner) else { throw ImagesFailure.busy }
        let (value, next) = try await work(coordinator)
        if let next { receive(next) }
        return value
    }

    /// Puts the user's selection back from Ask's left-over channel and deletes it (the channel alone when that is refused),
    /// once the canvas it lives on is active and nothing else runs; the work's own finish saves as usual. True when it started.
    @discardableResult
    func dropAskLeftChannel() -> Bool {
        guard let left = askLeftChannel, !busy, !ended, !askHolding, snapshot.document?.canvasId == left.canvas else { return false }
        askLeftChannel = nil
        busy = true
        Task { [weak self] in
            guard let self else { return }
            defer { finishWork() }
            let delete = ImagesCommandRequest(id: "channel.delete", params: ["channel": .string(left.channel)])
            let load = ImagesCommandRequest(id: "select.loadSelection", params: ["channel": .string(left.channel)])
            if let next = try? await coordinator.edit([load, delete], expected: snapshot.version) { receive(next); return }
            if let next = try? await coordinator.edit([delete], expected: snapshot.version) { receive(next) }
        }
        return true
    }

    /// What Ask commits or drops before it runs, as Undo and going to the background do: a name being typed is applied,
    /// an unapplied crop frame is dropped (applying it would delete pixels), and Move's open transform is committed.
    func prepareForAsk() async {
        if layerRename != nil { await waitUntilIdle() }
        if let rename = commitLayerRename() { _ = await rename.value }
        if cropDirty { resetCrop() }
        if pending != nil { await commitPending() }
        // Adjust's pending values commit first, so Senko works on (and Undo steps back past) them as one step.
        await commitAdjust()
    }

    /// Opens Ask Senko's panel on the open image. `withSelection` puts the image's selection on its chip when there is one:
    /// the canvas menu, the Move bar and (P4 Task 5 ruling) the bar all pass true, so a selection is what Senko works
    /// on unless the chip is removed. The chip is for the next message: a message still running keeps the one it was sent
    /// with. A layer name being typed is applied first, so the keyboard moves cleanly to the panel's field; a pending
    /// transform or crop frame is left to Senko's first change (`prepareForAsk`). One host and one chat per open image.
    func openAsk(withSelection: Bool) {
        commitLayerRename()
        // Senko's changes would leave a command's settings behind; its panel is where they were.
        closeCommand()
        // A host that abandoned its hold (close or background past the bound) never holds again: a fresh one replaces it.
        if askHost?.detached == true { dropAsk() }
        if askHost == nil {
            guard let host = ImagesEditorHost(editor: self, pictures: askPictures ?? ImagesAskLaunch.pictures()) else { return }
            let session: EditorChatSession
            if let load = askLoadVM ?? ImagesAskLaunch.loadVM() {
                session = EditorChatSession(ref: host.documentRef, host: host, loadVM: load)
            } else {
                session = EditorChatSession(ref: host.documentRef, host: host)
            }
            // senko-images from the panel's own chat joins its message (ImagesEditorHost.messageHost(for:session:)).
            host.chatSessionID = { [weak session] in session?.vm?.sessionId }
            askHost = host
            askSession = session
            askWatch = EditorAskWatch(session: session, working: { [weak self] in self?.askWorking = $0 },
                                      closed: { [weak self] in self?.askMinimized = false })
        }
        if askSession?.vm?.isProcessing != true { askHost?.setChip(withSelection: withSelection) }
        askMinimized = false
        askOpen = true
    }

    /// The panel's Minimize: the panel goes and its chat stays attached (a running message goes on, Senko keeps holding
    /// the image); `openAsk` brings it back on the same chat, with Stop. No-op while closed.
    func minimizeAsk() {
        guard askOpen else { return }
        askOpen = false
        askMinimized = true
    }

    /// The panel's ✕ (or the panel closing itself, as the app goes to the background): a running message stops (same as
    /// Stop), and its changes are squashed into one step on the host's own way out.
    func closeAsk() {
        askSession?.close()
        askOpen = false
        askMinimized = false
    }

    /// Lets go of Ask (a running message stops and still squashes on the host's own way out). The host holds this editor
    /// strongly, so the two keep each other alive until it is dropped: `close()` and the editor going away come here.
    func dropAsk() {
        askSession?.close()
        askSession = nil
        askHost = nil
        askWatch = nil
        askOpen = false
        askMinimized = false
        askWorking = false
    }

    /// Stops Ask's running message (the chat detaches, so the message ends `.stopped`) and waits, up to `bound`, until the
    /// host has squashed it into one step and let go of the image. True when Ask no longer holds the image.
    @discardableResult
    func stopAsk(bound: Duration = .seconds(10)) async -> Bool {
        askSession?.close()
        let end = ContinuousClock.now + bound
        while askHolding, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(30)) }
        return !askHolding
    }
}

// MARK: Layers panel

extension ImagesEditorModel {
    /// The Layers panel's rows, top first, without the children of collapsed groups.
    var layerRows: [ImagesLayerRowModel] {
        snapshot.document.map { ImagesLayerTree.rows(document: $0, collapsed: collapsedLayers) } ?? []
    }
    /// Opens or closes a group's rows (no engine step).
    func toggleCollapsed(_ id: UInt64) {
        if collapsedLayers.contains(id) { collapsedLayers.remove(id) } else { collapsedLayers.insert(id) }
    }
    /// A row dropped on `row` (an index of `layerRows`) at `edge` (VoiceOver's Move Up/Down): see the id form.
    @discardableResult
    func reorderLayer(_ moving: UInt64, onto row: Int, edge: ImagesLayerDropEdge) async -> Bool {
        let rows = layerRows
        guard rows.indices.contains(row) else { return false }
        return await reorderLayer(moving, target: rows[row].id, edge: edge)
    }
    /// `moving` dropped on layer `target` at `edge`: one `layer.moveTo` step, or nothing when the drop is refused (see
    /// `ImagesLayerTree.release`): by the rules, because `target` is no longer shown, or because the image is no longer
    /// `began`, the one the drag started on (nil: the current one). True when the stack changed.
    @discardableResult
    func reorderLayer(_ moving: UInt64, target: UInt64, edge: ImagesLayerDropEdge, began: ImagesVersion? = nil) async -> Bool {
        guard !busy, let drop = ImagesLayerTree.release(moving, target: target, edge: edge, rows: layerRows,
                                                         began: began ?? snapshot.version, now: snapshot.version) else { return false }
        let revision = snapshot.version.revision
        await run("layer.moveTo", ["layer": .number(Double(moving)), "target": .number(Double(drop.target)), "position": .string(drop.position)])
        return error == nil && snapshot.version.revision != revision
    }
    /// The Delete chip and menu item: a name being typed for another layer is applied first; one typed for the layer
    /// going away is dropped.
    func deleteActiveLayer() async {
        if let rename = layerRename {
            if rename.id == snapshot.document?.activeLayer { cancelLayerRename() }
            else if let task = commitLayerRename() { _ = await task.value }
        }
        await run(ImagesMenuAction.delete.command)
    }

    // MARK: Inline layer rename

    /// Starts renaming `id`. A rename open on another layer is applied first (with what its panel shows), as another row
    /// would apply it.
    func beginLayerRename(_ id: UInt64, name: String, owner: UUID) {
        if let current = layerRename, current.id != id {
            // The editor stays in typing mode: the new rename's field takes over.
            let typing = textEditing
            commitLayerRename()
            textEditing = typing
        }
        layerRenameGeneration += 1
        layerRename = ImagesLayerRename(id: id, draft: name, owner: owner)
    }
    /// A panel that appeared shows the rename in progress (the layout switched under it). False when there is none.
    @discardableResult func claimLayerRename(_ owner: UUID) -> Bool {
        guard let rename = layerRename else { return false }
        if rename.owner != owner { layerRename?.previousOwner = rename.owner }
        layerRename?.owner = owner
        layerRenameGeneration += 1
        return true
    }
    /// Esc, Undo, a History jump, the layer going away: the name stays as it was.
    func cancelLayerRename() {
        layerRenameGeneration += 1
        layerRename = nil
        textEditing = false
    }
    /// Ends an open rename: `commit` applies what is typed (`commitLayerRename`), otherwise it is dropped. Nil when none
    /// is open or it was dropped.
    @discardableResult func endLayerRename(commit: Bool) -> Task<ImagesOwnEdit?, Never>? {
        guard layerRename != nil else { return nil }
        if commit { return commitLayerRename() }
        cancelLayerRename()
        return nil
    }
    /// Return, a tap elsewhere, another row: the typed name is applied (one step, none when unchanged or empty).
    /// `draft`: the panel's latest text (the panel keeps the field's text and hands it over here). The task answers the
    /// rename as an `ImagesOwnEdit` when it ran and succeeded.
    @discardableResult func commitLayerRename(draft: String? = nil) -> Task<ImagesOwnEdit?, Never>? {
        if let draft, layerRename != nil { layerRename?.draft = draft }
        else if let owner = layerRename?.owner, let source = layerRenameSource, source.owner == owner {
            layerRename?.draft = source.text()
        }
        guard let rename = layerRename else { return nil }
        layerRenameGeneration += 1
        layerRename = nil
        textEditing = false
        return Task { await renameLayerEdit(rename.id, to: rename.draft) }
    }
    /// The panel `owner` let go of the rename (its field lost focus, or the panel went away). It commits unless another
    /// panel claims it within the grace: a layout switch moves the field to the other layout's panel, and commits nothing.
    func releaseLayerRename(_ owner: UUID, draft: String? = nil) {
        guard let rename = layerRename else { return }
        // The other panel took over first (its appearance ran before this one's disappearance): hand it the latest text.
        if rename.previousOwner == owner, rename.owner != owner {
            if let draft { layerRename?.draft = draft }
            return
        }
        guard rename.owner == owner else { return }
        layerRename?.owner = nil
        layerRename?.previousOwner = owner
        if let draft { layerRename?.draft = draft }
        layerRenameGeneration += 1
        let grace = layerRenameGrace, generation = layerRenameGeneration
        Task { [weak self] in
            try? await Task.sleep(for: grace)
            // Only this hand-over's timer: a claim, another release, a commit or a cancel since bumped the generation.
            guard let self, self.layerRenameGeneration == generation, let current = self.layerRename,
                  current.id == rename.id, current.owner == nil else { return }
            self.commitLayerRename()
        }
    }

    /// The inline rename's commit: the trimmed name as one step; an empty or unchanged one runs nothing. True when it ran.
    @discardableResult
    func renameLayer(_ id: UInt64, to text: String) async -> Bool {
        await renameLayerEdit(id, to: text) != nil
    }
    /// `renameLayer`, answering the step as an `ImagesOwnEdit` (nil when refused, dropped while busy, or failed).
    func renameLayerEdit(_ id: UInt64, to text: String) async -> ImagesOwnEdit? {
        guard !busy, let layer = snapshot.document?.flattenedLayers.first(where: { $0.id == id }),
              let name = ImagesLayerTree.renamed(text, from: layer.name) else { return nil }
        // Move's open transform commits first (as `run` would), so the rename runs from the image it leaves.
        if pending != nil { await commitPending() }
        guard !busy else { return nil }
        let from = snapshot.version
        await run("layer.renameLayer", ["layer": .number(Double(id)), "name": .string(name)], expected: from)
        guard error == nil, snapshot.version != from else { return nil }
        return ImagesOwnEdit(ranFrom: from, produced: snapshot.version)
    }
}

// MARK: History panel

extension ImagesEditorModel {
    /// The host-only engine command that undoes or redoes to a History step in one revision.
    static let historyJump = "senko.history.jump"
    /// History's rows: every step oldest first, the current one last of the past, then the redo steps (next first).
    var historyRows: [ImagesHistoryRow] {
        snapshot.document.map { ImagesHistoryLabels.rows(history: $0.history, redo: $0.redoHistory ?? []) } ?? []
    }
    /// A History row's tap: the document as it was after step `index` (an undo or redo of several steps, as one
    /// revision). What Undo drops goes first: Crop's unapplied frame, Move's pending transform, a command form's live
    /// preview and an armed eyedropper. The current row (or one out of range) runs nothing: the engine would still
    /// bump the revision.
    func jumpHistory(to index: Int) async {
        guard let document = snapshot.document, index != document.history.count - 1,
              (0..<(document.history.count + (document.redoHistory?.count ?? 0))).contains(index) else { return }
        // Like Redo, a jump waits while Adjust's values are pending (Undo clears them first), or a command's changed settings.
        guard !adjust.isPending, !formChangeWaits else { return }
        // A name being typed is dropped, as Undo drops it: applied after the jump it would wipe the redo steps.
        endLayerRename(commit: false)
        if cropDirty { resetCrop() }
        if pending != nil { cancelPending() }
        cancelCommandPreview()
        sampling = nil
        await run(Self.historyJump, ["index": .number(Double(index))])
    }
}

// MARK: Canvas menu

/// The canvas's long-press (and secondary-click) menu: the active layer's edits, as the Layers panel and Photoshop's
/// canvas menu offer them. Ids `images.menu.<rawValue>`; Arrange is a submenu (`images.menu.arrange`).
enum ImagesMenuAction: String, CaseIterable, Sendable {
    case cut, copy, paste, duplicate, delete, bringToFront, bringForward, sendBackward, sendToBack, editContents
    /// Ask Senko with the selection on the panel's chip (the menu's last item; no engine command).
    case askSenko

    static let arrange: [Self] = [.bringToFront, .bringForward, .sendBackward, .sendToBack]
    var id: String { "images.menu.\(rawValue)" }
    /// The engine command it runs (on the active layer).
    var command: String {
        switch self {
        case .cut: "edit.cut"
        case .copy: "edit.copy"
        case .paste: "edit.paste"
        case .duplicate: "layer.duplicate"
        case .delete: "layer.delete"
        case .bringToFront: "layer.arrange.bringToFront"
        case .bringForward: "layer.arrange.bringForward"
        case .sendBackward: "layer.arrange.sendBackward"
        case .sendToBack: "layer.arrange.sendToBack"
        case .editContents: "layer.smartObjects.editContents"
        case .askSenko: "senko.ask"
        }
    }
    var symbol: String {
        switch self {
        case .cut: "scissors"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .duplicate: "plus.square.on.square"
        case .delete: "trash"
        case .bringToFront: "square.3.layers.3d.top.filled"
        case .bringForward: "square.2.layers.3d.top.filled"
        case .sendBackward: "square.2.layers.3d.bottom.filled"
        case .sendToBack: "square.3.layers.3d.bottom.filled"
        case .editContents: "rectangle.on.rectangle"
        // The menu draws the Senko mark instead (ImagesCanvasMenu); this is only a fallback.
        case .askSenko: "bubble.left.and.text.bubble.right"
        }
    }
    /// The catalog key of its title (the Layers panel's and the Move bar's words).
    var title: String.LocalizationValue {
        switch self {
        case .cut: "Cut"
        case .copy: "Copy"
        case .paste: "Paste"
        case .duplicate: "Duplicate (layer)"
        case .delete: "Delete"
        case .bringToFront: "Bring to Front"
        case .bringForward: "Bring Forward"
        case .sendBackward: "Send Backward"
        case .sendToBack: "Send to Back"
        case .editContents: "Edit contents"
        case .askSenko: "Ask Senko"
        }
    }
}

extension ImagesEditorModel {
    /// What the menu lists now (Arrange's four go in its submenu): Edit Contents only on a Smart Object.
    var menuItems: [ImagesMenuAction] {
        ImagesMenuAction.allCases.filter { $0 != .editContents || snapshot.document?.active?.kind == "Smart Object" }
    }
    /// Whether `action` can run: the engine's registry says so (selection, clipboard, layer order) and nothing else runs.
    func menuEnabled(_ action: ImagesMenuAction) -> Bool {
        guard !busy else { return false }
        if action == .askSenko { return true }
        if action == .editContents { return snapshot.document?.active?.kind == "Smart Object" }
        // The last layer can't go (the engine would leave an empty document).
        if action == .delete, (snapshot.document?.flattenedLayers.count ?? 0) <= 1 { return false }
        return commands.first { $0.id == action.command }?.enabled ?? false
    }
    /// The menu is opening for a press at `point` (document pixels; nil for none). A press inside an open free
    /// transform's frame keeps it open and picks nothing: it is committed only if an item then runs (`run` commits
    /// first). A press outside commits it and, in Move with Auto-Select, picks the layer under it, like a tap. The
    /// registry's enabled states are then re-read for the layer the menu acts on (a pick, undo or agent edit since).
    func prepareMenu(at point: CGPoint?) async {
        let inside = pending.map { open in point.map { ImagesCanvasGeometry.contains(open.rect, angle: open.angle, $0) } ?? false } ?? false
        if !inside {
            if pending != nil { await commitPending() }
            if let point, selectedTool == .move, autoSelect, sampling == nil { _ = await pick(at: point) }
        }
        if let fresh = try? await coordinator.commands(id) { commands = fresh }
    }
    /// A menu item: its command on the active layer, as one undo step.
    func menuAction(_ action: ImagesMenuAction) async {
        switch action {
        case .editContents:
            guard let layer = snapshot.document?.active, layer.kind == "Smart Object" else { return }
            await run(action.command, ["layer": .number(Double(layer.id))])
        case .delete:
            await deleteActiveLayer()
        case .askSenko:
            openAsk(withSelection: true)
        default:
            await run(action.command)
        }
    }
}

// MARK: Command-form live preview

extension ImagesEditorModel {
    /// The staged frame the canvas shows instead of the live image (Move's drag or pending transform, or a command form's preview).
    var stagedImage: CGImage? { staged.image }
    /// Above this many pixels a command form's Preview starts off (the staged render's own large-document limit).
    static let previewPixelLimit = 12_000_000
    /// Whether a command form's Preview starts on: adjustments and filters (pixel looks) up to `previewPixelLimit`;
    /// size, rotate, trim, layer and edit commands start off (the toggle is still there).
    static func previewsByDefault(_ command: String, pixels: Int) -> Bool {
        (command.hasPrefix("image.adjustments.") || command.hasPrefix("filter.")) && pixels <= previewPixelLimit
    }
    /// Opens `command`'s settings over the open tool. Move's open transform and Adjust's pending values are committed
    /// first: the settings are another edit, and only one staged frame shows.
    func openCommand(_ command: ImagesRegisteredCommand) {
        closeCommand()
        let settings = ImagesCommandSettings(command, editor: self)
        commandSettings = settings
        guard pending != nil || adjustUnsettled else { return settings.opened(on: snapshot.version) }
        Task {
            await commitPending()
            await commitAdjust()
            if commandSettings === settings { settings.opened(on: snapshot.version) }
        }
    }
    /// The open command's settings hold a change that isn't in the image, so what would leave them behind or close them waits
    /// for their Cancel or Apply.
    var formChangeWaits: Bool { commandSettings?.changed == true }
    /// The panel's Cancel. While Apply runs the command there is nothing to cancel any more.
    func cancelCommand() {
        guard commandSettings?.applying != true else { return }
        closeCommand()
    }
    /// The panel's Apply: the settings close when the command ran, and stay with what went wrong when it didn't. A tool or
    /// Ask Senko tapped meanwhile closes them; the command still lands, and the alert says it if it fails.
    func applyCommand() async {
        guard let settings = commandSettings, await settings.apply(), commandSettings === settings else { return }
        closeCommand()
    }
    /// The one way a command's settings go: Cancel, Apply, another tool, Ask Senko, closing the editor. The canvas shows
    /// the image as it is, and the tool the command was picked from is there again.
    func closeCommand() {
        guard let settings = commandSettings else { return }
        settings.stopPreview()
        commandSettings = nil
        commandToReveal = settings.command.id
        // The form said it; it isn't said again in an alert.
        error = nil
    }
    /// A command form's live preview: `id` with `params` rendered off the main actor as a staged frame. No revision,
    /// history or saved state changes until Apply runs the command. Never while a free transform is open (opening a
    /// form commits it), so only one staged frame is ever shown.
    func previewCommand(_ id: String, _ params: [String: ImagesJSON]) {
        guard pending == nil else { return }
        staged.request([["id": .string(id), "params": .object(params)]], revision: snapshot.version.revision,
                       pixels: snapshot.width * snapshot.height, final: true)
    }
    /// Cancel, close or Preview off: the canvas goes back to the live pixels.
    func cancelCommandPreview() {
        guard pending == nil else { return }
        staged.cancel()
    }
}

/// The Layers panel's inline rename: which layer, what has been typed, and the panel whose field shows it (nil for a
/// moment while a layout switch moves it to the other layout's panel).
struct ImagesLayerRename: Equatable, Sendable {
    let id: UInt64
    var draft: String
    var owner: UUID?
    /// The panel that showed it before `owner` (it may still hand over its last text as it goes away).
    var previousOwner: UUID? = nil
}

/// An edit of the Layers panel's own that succeeded: it ran from `ranFrom` and left `produced`. Only ever made from a
/// successful run, so a failed or stale one (nil) is never mistaken for it. Android twin: ImagesOwnEdit.
struct ImagesOwnEdit: Equatable, Sendable {
    let ranFrom: ImagesVersion
    let produced: ImagesVersion
}
