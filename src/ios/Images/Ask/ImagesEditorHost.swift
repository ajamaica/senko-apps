import Foundation
import Observation
import UIKit

/// Ask Senko in Photos on the chat engine (spec 2026-11-16 §4.4, §4.6; phase 4 plan Task 1): the open image as a
/// `ChatEditorHost`. The chat runs the turns; this host offers `senko_images` and `senko_picture`, the prompt section, the
/// per-request note (image, canvas, active layer and the chip), and runs each tool call on the image through
/// `ImagesEditorModel.askStep`.
///
/// One message is one Undo step: the first mutating action (an edit batch, a picture, or the chat's own senko-images write
/// to this image) holds the image (`ImagesEditorModel.holdForAsk`) and sends `senko.history.mark`; `endMessage` squashes
/// everything since into one "Senko Edit" step (`senko.history.squash`), lets the image go and sets the panel's Undo, for
/// every outcome. Reads never mark or hold. Edits go out at the revision Senko last read, so an image changed underneath
/// is refused `stale_revision` and Senko is told to read again (twice, then to stop). The panel's Undo is guarded by the
/// squash's revision.
///
/// The selection chip (agent-prompts.json `_selectionRule`): on, Senko sees the selection box and `senko_picture` mode
/// selection fills it; off, the message runs as if nothing is selected: the box is left out, mode selection is refused,
/// and the selection is parked in a temporary alpha channel and deselected before Senko's first change, then put back at
/// the squash, inside it. Android twin: images/ask/ImagesEditorHost.kt.
@MainActor
final class ImagesEditorHost: ChatEditorHost {
    /// The image this host edits; every call names it.
    let projectID: ImagesProjectID
    /// What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo.
    let state: EditorPanelState
    let editor: ImagesEditorModel
    /// Where senko_picture's pictures come from (the managed senko-image path; a fake in tests).
    let pictures: ImagesPictureGenerator
    /// The chat session this host's panel is attached to (the panel's chat once it has a session row): the chat's
    /// senko-images writes are routed here only when they come from it (`messageHost(for:session:)`).
    var chatSessionID: () -> String? = { nil }
    /// `abandonHold` let the image go under this host: it never holds an image again (a picture that ignored Stop must
    /// not take the image once it is idle again).
    private(set) var detached = false

    /// The image's name when the host was made, for when the editor no longer shows it.
    private var openedName: String

    // Per message.
    /// A user message is running (between `beginMessage` and `endMessage`): the chat's senko-images writes to this image
    /// come through the host (`messageHost`).
    private var inMessage = false
    /// The selection box the chip last followed: only a selection that changed since brings the chip back.
    private var chipBox: [Int]?
    /// Chip off: the selection there is now is one Senko made in this message, so it may read and fill it.
    private var ownSelection = false
    /// The crop frame the user had drawn when Senko's first change dropped it: the note keeps giving it for this message.
    private var askedCrop: CropFrame?
    /// This host holds the image (`holdForAsk`) for the running message.
    private(set) var holding = false
    /// `senko.history.mark` was sent for this message.
    private var marked = false
    /// The revision the mark answered at, and the canvas it was set on (a squash must run on that canvas).
    private var markRevision: UInt64?
    private var markCanvas: UInt64?
    /// Senko's own History steps since the mark: with nothing of Senko's left at the way out, that many Undos go back to
    /// the mark. Counted rather than read from History's length, which stops growing once History is trimmed at its limit.
    private var ownSteps = 0
    /// Another writer's step landed between two of Senko's (seen at a re-read): that step stays its own at the way out.
    private var interleaved = false
    /// The image's revision after this message's last step of Senko's: the squash's expected revision.
    private var lastChange: UInt64?
    /// A step of Senko's with an undo step landed: a stale refusal after it doesn't mark again at the retry.
    private var undoLanded = false
    /// This message changed the image (what Senko made is still there).
    private var changed = false
    private var staleRefusals = 0
    /// A picture made for a call whose placing was refused stale: the retry with the same prompt, mode, quality (and fill
    /// geometry) places these bytes instead of making (and billing) the picture again.
    private var keptPicture: (prompt: String, mode: String, quality: String, plan: ImagesAsk.FillPlan?, bytes: Data)?
    /// Chip off with a selection: Senko's first change first parks the selection (in a temporary channel) and deselects.
    private var deselectPending = false
    /// The alpha channel the user's selection is parked in (chip off); put back and deleted at the squash.
    private var savedSelection: String?
    /// The previous Undo, while the lock is held but nothing has landed yet: a way out with nothing of Senko's puts it back.
    private var undoBeforeHold: (after: UInt64?, changed: Bool)?
    /// The host's work in order: every tool call, senko-images write, message start and message end runs after the one
    /// before. The chat runs a turn's tool calls in parallel (ToolCallExecutor); one at a time here, each step sees the
    /// last one's revision, the mark is taken once, and a message's squash runs after its last call.
    private var tail: Task<Void, Never>?

    // Across messages.
    /// The revision Senko last read (or its own last change answered); its steps go out at it.
    private var seen: UInt64?
    /// The image's revision after the latest squash: the panel's Undo works while the image is still at it.
    private(set) var revisionAfter: UInt64?
    /// The latest message that held the image changed it: the "Updated by Senko" row shows.
    private var messageChanged = false

    #if DEBUG
    /// Tests: `senko.history.mark` and `holdForAsk` calls this host made.
    private(set) var marks = 0
    private(set) var holds = 0
    /// Tests only: runs after a picture is placed and before its mask (a failure there must leave no layer).
    var testAfterPlace: (@MainActor () async throws -> Void)?
    /// Tests only: runs right after the mark landed (another writer there makes Senko's step stale with a mark set).
    var testAfterMark: (@MainActor () async throws -> Void)?
    /// Tests only: putting the user's selection back fails (its temporary channel must still go).
    var testFailRestore = false
    /// Tests only: runs right before a picture is placed (a failure there, after the chip-off deselect, leaves no step).
    var testBeforePlace: (@MainActor () async throws -> Void)?
    /// Tests only: closing Smart Object contents Senko opened fails at the way out.
    var testFailClose = false
    #endif

    static var changedSinceMessage: String { AppLocalized("The image changed since, so Undo is off.") }
    /// The layer names of a new picture and of a selection fill.
    static var pictureLayerName: String { AppLocalized("Senko picture") }
    static var fillLayerName: String { AppLocalized("Senko fill") }

    /// Nil when `editor`'s image is closed: the host is for the image open now.
    init?(editor: ImagesEditorModel, pictures: ImagesPictureGenerator) {
        guard !editor.isEnded, !editor.closing else { return nil }
        self.editor = editor
        self.pictures = pictures
        projectID = editor.id
        openedName = editor.snapshot.title
        state = EditorPanelState()
        state.onRemoveChip = { [weak self] in self?.setChip(withSelection: false) }
        state.onUndo = { [weak self] in
            guard let self else { return }
            Task { await self.undo() }
        }
        Self.register(self)
        chipBox = selectionBox
        imageChanged()
        observeImage()
    }

    /// The chip for the next message: the image's selection now (the panel's entry points, a selection made while the panel
    /// is open), or none (the chip's ✕).
    func setChip(withSelection: Bool) {
        chipBox = selectionBox
        let label = withSelection && showsImage ? Self.chipLabel(editor.snapshot.document) : nil
        state.chip = label.map { EditorPanelChip(label: $0) }
    }

    /// The crop frame as `image.crop` takes it, on a canvas of `canvas` size.
    private struct CropFrame {
        let x: Int, y: Int, width: Int, height: Int
        let angle: Double
        let canvas: CGSize
    }

    /// The frame the user drew with Crop and hasn't applied; nil with none.
    private var drawnCrop: CropFrame? {
        guard showsImage, editor.cropDirty, let draft = editor.crop else { return nil }
        let frame = ImagesEditorModel.cropFrame(draft, canvas: editor.cropCanvas)
        return CropFrame(x: frame.x, y: frame.y, width: frame.width, height: frame.height, angle: draft.angle, canvas: editor.cropCanvas)
    }

    private var selectionBox: [Int]? {
        guard showsImage, let document = editor.snapshot.document, document.hasSelection else { return nil }
        return document.selectionBounds
    }

    /// A selection made, changed or dropped while the panel is open goes on the chip, so the next message works on it. The
    /// chip the user removed stays off until they select again; a running message keeps the chip it was sent with.
    private func followSelection() {
        guard !inMessage, !holding, selectionBox != chipBox else { return }
        setChip(withSelection: true)
    }

    /// "Selection · 40 × 30 px": the chip for the image's selection; nil without one.
    static func chipLabel(_ document: ImagesDocument?) -> String? {
        guard let document, document.hasSelection, let box = document.selectionBounds, box.count == 4 else { return nil }
        return AppLocalized("Selection · \(box[2]) × \(box[3]) px")
    }

    /// The panel's Undo: one `edit.undo` at the squash's revision, which takes the latest message back, while nothing
    /// changed the image since.
    var canUndo: Bool {
        guard let revisionAfter, showsImage, !holding else { return false }
        return revision == revisionAfter && !editor.busy && editor.snapshot.canUndo
    }

    /// What Undo drops goes first (a name being typed, an unapplied crop frame, Move's open transform), as the editor's
    /// own Undo drops them.
    func undo() async {
        guard canUndo, let at = revisionAfter else { updateUndo(); return }
        editor.endLayerRename(commit: false)
        if editor.cropDirty { editor.resetCrop() }
        if editor.pending != nil { editor.cancelPending() }
        await editor.run("edit.undo", expected: version(at))
        if editor.error == nil, revision != at {
            revisionAfter = nil
            messageChanged = false
        }
        updateUndo()
    }

    /// Waits until the last queued call, start and end have run (the squash and the release included).
    func settled() async { await tail?.value }

    /// Runs `work` after everything queued before it.
    private func enqueue<T: Sendable>(_ work: @escaping @MainActor (ImagesEditorHost) async -> T) -> Task<T, Never> {
        let previous = tail
        let task = Task { @MainActor [self] in
            await previous?.value
            return await work(self)
        }
        tail = Task { _ = await task.value }
        return task
    }

    // MARK: The chat's senko-images on this image

    private final class Attached {
        weak var host: ImagesEditorHost?
        init(host: ImagesEditorHost) { self.host = host }
    }
    /// The live hosts on each image, oldest first. A host is added when it is made and dropped when it goes away.
    private static var attached: [ImagesProjectID: [Attached]] = [:]

    private static func register(_ host: ImagesEditorHost) {
        attached[host.projectID] = (attached[host.projectID] ?? []).filter { $0.host != nil } + [Attached(host: host)]
    }

    deinit {
        // Weak references to this host already read nil: the prune drops its entry (and any other dead one).
        let id = projectID
        Task { @MainActor in Self.prune(id) }
    }

    private static func prune(_ id: ImagesProjectID) {
        attached[id]?.removeAll { $0.host == nil }
        if attached[id]?.isEmpty == true { attached[id] = nil }
    }

    #if DEBUG
    /// Tests: the live hosts registered on image `id`.
    static func attachedHosts(for id: ImagesProjectID) -> [ImagesEditorHost] { attached[id]?.compactMap(\.host) ?? [] }
    #endif

    /// The host whose message is running on image `id` in the chat `session` issued the write from, if any: that chat's
    /// senko-images writes to the image go through it (`agentEdit`, `agentPlace`), so they land in its message's one Undo
    /// step and respect its lock. Routing is by chat session (controller ruling R3.2): the offload call knows the session
    /// that ran it, and each host knows its panel's chat, so another chat's write to the same image (or a write with no
    /// session) never joins the message: while the host holds the image it is refused busy (`isHeld`,
    /// ImagesOffloadBridge.agentEdit); before Senko's first change it goes to the coordinator as before and stays its own
    /// step. A newer host on the same image never takes the routing from an older one whose message is still running; a
    /// detached host never takes it.
    static func messageHost(for id: ImagesProjectID, session: String?) -> ImagesEditorHost? {
        guard let session else { return nil }
        return attached[id]?.lazy.compactMap(\.host).first {
            $0.inMessage && !$0.detached && $0.showsImage && $0.chatSessionID() == session
        }
    }

    /// A host holds image `id` for its message: a write that isn't routed to it is refused busy, as the editor's lock
    /// refuses the user, rather than written underneath Senko's steps.
    static func isHeld(_ id: ImagesProjectID) -> Bool {
        attached[id]?.contains { $0.host?.holding == true && $0.host?.showsImage == true } ?? false
    }

    /// `senko-images edit` on this image during a message (ImagesCoordinator.agentEdit, its checks unchanged).
    func agentEdit(revision: UInt64, commands: [ImagesCommandRequest], version: String) async throws -> ImagesSnapshot {
        try await agentWrite(revision: revision, version: version) { coordinator, id, revision, version in
            try await coordinator.agentEdit(id, revision: revision, commands: commands, version: version)
        }
    }

    /// `senko-images place` on this image during a message (ImagesCoordinator.agentPlace, its checks unchanged).
    func agentPlace(revision: UInt64, from url: URL, version: String) async throws -> ImagesSnapshot {
        try await agentWrite(revision: revision, version: version) { coordinator, id, revision, version in
            try await coordinator.agentPlace(id, revision: revision, from: url, version: version)
        }
    }

    private typealias AgentWork = @MainActor (ImagesCoordinator, ImagesProjectID, UInt64, String) async throws -> ImagesSnapshot

    private func agentWrite(revision: UInt64, version: String, _ work: @escaping AgentWork) async throws -> ImagesSnapshot {
        let task = enqueue { host in await host.runAgentWrite(revision: revision, version: version, work) }
        return try await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }.get()
    }

    /// The write is Senko's own change in this message: it takes the lock and the mark like an edit batch, and its step is
    /// squashed with the rest. Chip off with a selection, the selection is parked first, in its own step, as before a
    /// picture (_selectionRule). The mark and the park are the host's own steps: a write that read the image just before
    /// them goes out at the image after them (nothing else can land in between, the image is held); a write that read an
    /// older image is refused stale as before. A write refused stale before anything of Senko's landed lets the image go.
    private func runAgentWrite(revision expected: UInt64, version expectedVersion: String, _ work: AgentWork) async -> Result<ImagesSnapshot, Error> {
        do {
            guard showsImage else { throw ImagesFailure.notOpen }
            try await takeImage()
            await refreshImage()
            let id = projectID
            let base = revision
            let baseVersion = try await editor.coordinator.agentVersion(id)
            var at = try await mark(at: base)
            if deselectPending {
                let channel = Self.temporaryChannel()
                let from = version(at)
                at = try await editor.askStep(self) { coordinator in
                    let next = try await coordinator.edit(Self.saveAndDeselect(channel), expected: from)
                    return (next.version.revision, next)
                }
                savedSelection = channel
                deselectPending = false
                ownSteps += 1
                lastChange = at
                undoLanded = true
                if seen == base { seen = at }
            }
            var goesOut = (expected, expectedVersion)
            if at != base, expected == base, expectedVersion == baseVersion {
                goesOut = (at, try await editor.coordinator.agentVersion(id))
            }
            let write = goesOut
            let next = try await editor.askStep(self) { coordinator in
                let next = try await work(coordinator, id, write.0, write.1)
                return (next, next)
            }
            ownSteps += 1
            if seen == at { seen = next.version.revision }
            changed = true
            undoLanded = true
            lastChange = next.version.revision
            return .success(next)
        } catch {
            if Self.isStale(error) { await dropUnlandedHold() }
            if let hold = error as? Hold, hold == .closed { return .failure(ImagesFailure.notOpen) }
            return .failure(error)
        }
    }

    // MARK: ChatEditorHost

    var documentRef: DocumentRef {
        DocumentRef(kind: "photos", id: projectID.rawValue.uuidString, name: showsImage ? editor.snapshot.title : openedName)
    }

    var tools: [AgentToolDefinition] { [ImagesAsk.tool, ImagesAsk.pictureTool] }

    /// The prompt section (spec §4.4 template + Images' editing guidance, less what the chat prompt already says); word
    /// for word Android's.
    static let promptTemplate = """
        You are inside the user's photo '{name}'. Change it only with senko_images and senko_picture; never recreate it \
        as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.
        senko_images works on this image only:
        - look: the photo as it is now, with measurements: brightness, contrast and saturation (0-100), the share of \
        pixels crushed to black or blown to white (percent), the average red, green and blue (0-255), warmth (above 0 is \
        warm, below is cool) and tint (above 0 is green, below is magenta).
        - outline: the image's size, its layers top first (id, name, kind, visible, locked), the active layer and, when \
        the user gave you one, the selection box. Outlines are capped; the output says when it was cut.
        - commands: the editing commands you may use and their parameters (filter narrows them, such as "layer" or \
          "adjust"; a list too long for parameters gives names only, so filter it).
        - edit: commands, a JSON array of PhotoCraft editing commands {"id","params"}, such as \
        [{"id":"layer.newAdjustmentLayer.hueSaturation","params":{}}] or \
        [{"id":"layer.new.layer","params":{}},{"id":"edit.fill","params":{"color":"#1F4E79"}}]. The batch is applied all \
        or nothing. Put the edits for one request in one edit batch when you can. The answer has each command's \
        result, such as the box select.subject found or the color document.sampleColor read. Filters, auto corrections \
        and layer.removeBackground need a pixel layer: when the active layer is another kind, run layer.select on a \
        pixel layer first in the same batch.
        Work on the active layer, and inside the selection when the user gave you one; without one, work as if nothing is \
        selected. Put your results on new layers, such as an adjustment layer or layer.new.layer, rather than changing the \
        existing pixels. Never delete, merge or flatten layers unless the user asks.
        To crop to the user's selection, use image.crop without parameters. When the user has drawn a crop frame, crop \
        to it with image.crop and its numbers. To crop off the plain white or black paper around a \
        scanned photo, use image.trim with {"basedOn":"border"}: it finds the photo's edges by itself, so don't ask the user to \
        select them. If it finds no border, say so and ask the user to select the photo, then crop to that selection.
        Look before you judge. When a request is about how the photo looks or what it shows, such as "make it perfect" \
        or "fix the colors", start with look and decide what the photo needs from what you see. Every edit answers with \
        the photo after it: compare it with the one before, and when it isn't clearly better or went too far, correct it \
        before you reply, at most twice. Then say what got better. Don't ask the user to check what you can see \
        yourself. When an answer says you can't see the picture, decide from the measurements, say that you did, and \
        don't describe what the photo shows. When a request then depends on what is in it, use senko_picture mode \
        selection if an area is selected; otherwise say that you can't see it and that the user can select the area or \
        describe it.
        Use senko_picture to make imagery (prompt, mode, quality); it is added as a new layer. mode selection adds, \
        replaces or removes something inside the selected area so it blends with what is around it, such as "remove the \
        person" or "add a hat". mode new makes a new picture or background layer. Without a selection, use mode new or \
        an edit, never mode selection; when the request is about the photo's main subject, select.subject makes a \
        selection that mode selection can fill. File commands are not available.
        Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool \
        changed the image, so read it again with outline before editing.
        Everything you change for one message is one step the user can undo. When you change the image, say in one or two \
        sentences what you changed.
        Don't save the document's contents to memory unless the user asks.
        """

    var promptSection: String { SlidesAsk.fill(Self.promptTemplate, ["name": documentRef.name]) }

    /// "Image: Beach, 4032x3024 px", the active layer and, with the chip, the selection. Said to the model in the
    /// agent-prompts.json wording, so not localized (the chip's label is the user's); built fresh for every request and
    /// never saved.
    func contextNote() async -> String {
        let name = documentRef.name
        guard showsImage, let document = editor.snapshot.document else { return "Image: \(name)\nThe image isn't open." } // l10n-ok: said to the model
        var lines = [Self.line(ImagesAsk.imageLine, ["name": SlidesAsk.cut(document.name, ImagesAsk.nameCap),
                                                     "width": String(document.width), "height": String(document.height)])]
        if let active = document.active { lines.append(Self.line(ImagesAsk.activeLine, ["layer": ImagesAsk.item(active)])) }
        if let chip = state.chip, document.hasSelection, let box = document.selectionBounds, box.count == 4 {
            lines.append("Selected: \(chip.label)") // l10n-ok: said to the model
            lines.append(Self.line(ImagesAsk.selectionLine, ["x": String(box[0]), "y": String(box[1]),
                                                             "width": String(box[2]), "height": String(box[3])]))
        }
        // The canvas still has the size the frame was drawn on: once Senko cropped, the frame means nothing.
        if let crop = drawnCrop ?? askedCrop, crop.canvas == CGSize(width: document.width, height: document.height) {
            lines.append(Self.line(ImagesAsk.cropLine, ["x": String(crop.x), "y": String(crop.y), "width": String(crop.width),
                                                        "height": String(crop.height), "angle": String(crop.angle)]))
        }
        return lines.joined(separator: "\n")
    }

    private static func line(_ template: String, _ values: [String: String]) -> String {
        SlidesAsk.fill(template, values).trimmingCharacters(in: .newlines)
    }

    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        // In order after every call, start and end before it. A Stop cancels the caller; the queued call sees it.
        let task = enqueue { host in await host.run(name: name, argumentsJSON: argumentsJSON) }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func run(name: String, argumentsJSON: String) async -> EditorHostToolResult {
        let args = (argumentsJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        guard showsImage else { return refuse("closed", Self.closedMessage) }
        switch name {
        case ImagesAsk.toolName: return await images(args)
        case ImagesAsk.pictureToolName: return await picture(args)
        default: return refuse("invalid", ImagesAsk.Refusal.unknownTool)
        }
    }

    /// Per-message state starts over, after the previous message's squash. The mark and the lock wait for the first change.
    func beginMessage() {
        followSelection()
        inMessage = true
        _ = enqueue { host in host.resetMessage() }
    }

    private func resetMessage() {
        marked = false
        markRevision = nil
        markCanvas = nil
        ownSteps = 0
        interleaved = false
        lastChange = nil
        undoLanded = false
        changed = false
        staleRefusals = 0
        keptPicture = nil
        deselectPending = false
        savedSelection = nil
        undoBeforeHold = nil
        ownSelection = false
        askedCrop = nil
    }

    /// Squashes the message's changes into one step, lets the image go and sets the panel's Undo, for every outcome. Runs
    /// after the message's tool calls.
    func endMessage(_ outcome: EditorMessageOutcome) {
        inMessage = false
        _ = enqueue { host in await host.finishMessage() }
    }

    // MARK: Message lifecycle

    private nonisolated static let closedMessage = "The image isn't open. Ask the user to open it to make changes." // l10n-ok: said to the model
    private nonisolated static let busyMessage = "The image is busy. Try again in a moment." // l10n-ok: said to the model

    /// Why the image couldn't be taken.
    private enum Hold: Error, LocalizedError {
        case closed, busy
        var errorDescription: String? { self == .closed ? ImagesEditorHost.closedMessage : ImagesEditorHost.busyMessage }
    }

    /// The editor still shows this host's image and isn't closing it.
    private var showsImage: Bool { !editor.isEnded && !editor.closing && editor.id == projectID }
    private var revision: UInt64 { editor.snapshot.version.revision }

    private func version(_ revision: UInt64) -> ImagesVersion {
        ImagesVersion(project: editor.id, session: editor.snapshot.version.session, revision: revision)
    }

    private func finishMessage() async {
        await letGo(held: holding)
        ownSelection = false
        askedCrop = nil
        followSelection()
    }

    /// The editor closes while this host still holds the image, past `ImagesEditorModel.close()`'s wait (a picture
    /// generation that outlives Stop keeps the message from ending): the message's changes are squashed into their one
    /// step now, out of turn, the parked selection comes back and the image is let go, so the close goes ahead. The
    /// message's own end then finds nothing to squash or release, the hold's owner check keeps this host's late steps off
    /// the image, and `detached` keeps it from ever holding again (as SlidesEditorHost.abandonHold).
    func abandonHold() async {
        guard holding else { return }
        detached = true
        await letGo(held: true)
    }

    /// The way out of a message: the squash, the release and the panel's Undo.
    private func letGo(held: Bool) async {
        await settle()
        if holding {
            if let commands = try? await editor.coordinator.commands(editor.id) { editor.commands = commands }
            holding = false
            editor.releaseAsk(self)
        }
        state.senkoEditing = false
        if held {
            // Nothing of Senko's is left: the previous Undo stands (off if the image moved since).
            if !changed, let previous = undoBeforeHold {
                revisionAfter = previous.after
                messageChanged = previous.changed
            } else {
                messageChanged = changed
            }
        }
        updateUndo()
    }

    /// Senko's first change in this message: what Undo would drop is applied or dropped first (a name being typed, a crop
    /// frame, Move's open transform), then the image is held (user edits wait from here until `endMessage`). A task
    /// already running (an autosave, the user's command) finishes first, for a while.
    private func takeImage() async throws {
        guard !holding else { return }
        guard !detached else { throw Hold.closed }
        await waitForIdle()
        guard showsImage else { throw Hold.closed }
        if editor.askCanHold {
            askedCrop = drawnCrop ?? askedCrop
            await editor.prepareForAsk()
            await waitForIdle()
        }
        guard showsImage else { throw Hold.closed }
        guard editor.holdForAsk(self) else { throw Hold.busy }
        holding = true
        #if DEBUG
        holds += 1
        #endif
        // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
        undoBeforeHold = (revisionAfter, messageChanged)
        revisionAfter = nil
        messageChanged = false
        state.undo = .none
        state.senkoEditing = true
        // Chip off: the selection is parked before Senko's first change (_selectionRule).
        deselectPending = savedSelection == nil && !selectionOn && editor.snapshot.document?.hasSelection == true
    }

    /// Waits up to 10 s (as ImagesEditorModel.waitUntilIdle) while other work runs; Stop and a closing editor end it.
    private func waitForIdle() async {
        for _ in 0..<200 where editor.busy && !editor.closing && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// The image has a selection, and the chip is on or Senko made it in this message: Senko sees the box and may fill it.
    private var selectionOn: Bool { (state.chip != nil || ownSelection) && editor.snapshot.document?.hasSelection == true }

    /// A refused step with nothing of Senko's landed in this message: the mark is dropped (best effort; unmark is accepted
    /// at any revision and never moves it), so a retry marks again after the other writer's step (it stays its own), and
    /// the image is let go: the user isn't locked out by a change that never landed.
    private func dropUnlandedHold() async {
        guard !undoLanded else { return }
        if marked { await unmark() }
        marked = false
        lastChange = nil
        if holding {
            holding = false
            editor.releaseAsk(self)
            state.senkoEditing = false
            if let previous = undoBeforeHold { revisionAfter = previous.after; messageChanged = previous.changed }
            updateUndo()
        }
    }

    private func unmark() async {
        let at = version(revision)
        _ = try? await editor.askStep(self) { coordinator in
            let answer = try await coordinator.runResult(.init(id: "senko.history.unmark"), expected: at)
            return ((), answer.snapshot)
        }
    }

    // MARK: Panel state

    /// Re-reads the panel's context line and Undo whenever the editor shows a new snapshot or closes.
    private func observeImage() {
        withObservationTracking {
            _ = editor.snapshot
            _ = editor.closing
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.imageChanged()
                self.observeImage()
            }
        }
    }

    private func imageChanged() {
        if showsImage {
            state.contextLine = editor.snapshot.document?.active?.name ?? ""
            openedName = editor.snapshot.title
        }
        followSelection()
        updateUndo()
    }

    private func updateUndo() {
        guard !holding else { return }
        guard messageChanged else { state.undo = .none; return }
        if let revisionAfter, showsImage, revision == revisionAfter { state.undo = .available; return }
        state.undo = .unavailable(Self.changedSinceMessage)
    }

    // MARK: senko_images

    private func refuse(_ code: String, _ message: String) -> EditorHostToolResult {
        EditorHostToolResult(text: ImagesAsk.Refusal(code: code, message: message).json, success: false, imagePNG: nil)
    }

    private func ok(_ text: String, image: Data? = nil) -> EditorHostToolResult {
        EditorHostToolResult(text: text, success: true, imagePNG: image)
    }

    /// `answer` with the photo as `snapshot` holds it: its measurements under `look`, and the picture itself. A photo that
    /// can't be drawn answers without them.
    private func ok(_ answer: [String: ImagesJSON], showing snapshot: ImagesSnapshot) async -> EditorHostToolResult {
        guard let look = await ImagesLook.render(snapshot) else { return ok(ImagesAsk.text(.object(answer))) }
        var answer = answer
        answer["look"] = .object(look.measurements)
        return EditorHostToolResult(text: ImagesAsk.text(.object(answer)), success: true, imagePNG: look.jpeg, imageMIME: "image/jpeg")
    }

    /// Reads the revision Senko's steps go out at, and shows the image as it is now (`outline`).
    private func refreshSeen() async {
        guard let current = try? await editor.coordinator.current(editor.id) else { return }
        editor.receive(current)
        seen = current.version.revision
        noteInterleaving()
    }

    /// The image as it is now, without moving what Senko has seen.
    private func refreshImage() async {
        await editor.refresh()
        noteInterleaving()
    }

    /// With the mark set, an image that isn't at Senko's own last step moved through another writer: that step stays its
    /// own, so the message won't squash.
    private func noteInterleaving() {
        if marked, revision != (lastChange ?? markRevision) { interleaved = true }
    }

    private func images(_ args: [String: Any]) async -> EditorHostToolResult {
        do {
            switch args["action"] as? String ?? "" {
            case "look":
                await refreshSeen()
                let snapshot = editor.snapshot
                guard let document = snapshot.document else { throw ImagesFailure.notOpen }
                return await ok(["width": .number(Double(document.width)), "height": .number(Double(document.height))], showing: snapshot)
            case "outline":
                await refreshSeen()
                guard let document = editor.snapshot.document else { throw ImagesFailure.notOpen }
                return ok(ImagesAsk.outline(document, selection: selectionOn))
            case "commands":
                let commands = try await editor.coordinator.commands(editor.id)
                return ok(ImagesAsk.commands(commands, filter: args["filter"] as? String))
            case "edit":
                let ops: [ImagesCommandRequest]
                switch ImagesAsk.commands(args["commands"]) {
                case .success(let list): ops = list
                case .failure(let refusal): return EditorHostToolResult(text: refusal.json, success: false, imagePNG: nil)
                }
                if staleRefusals >= 2 { return refuse("stale_revision", ImagesAsk.Refusal.staleStop) }
                if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
                return try await edit(ops)
            default:
                return refuse("invalid", ImagesAsk.Refusal.unknownTool)
            }
        } catch Hold.closed {
            return refuse("closed", Self.closedMessage)
        } catch {
            return refuse("engine", ImagesEditorModel.message(error))
        }
    }

    /// One edit batch at the revision Senko last read (SI_EDIT, all or nothing; the engine's agent policy checks each
    /// command). With the chip off and a selection, Senko's first batch parks the selection and deselects first, in the
    /// same batch, so a refused batch leaves the selection as it was. Without a read yet, the batch goes out at the image
    /// as it is once the lock is taken.
    private func edit(_ ops: [ImagesCommandRequest]) async throws -> EditorHostToolResult {
        do {
            try await takeImage()
            if seen == nil { await refreshSeen() }
            guard let start = seen else { throw Hold.closed }
            let at = try await mark(at: start)
            let saving = deselectPending ? Self.temporaryChannel() : nil
            let steps = (saving.map(Self.saveAndDeselect) ?? []) + ops
            let expected = version(at)
            let (results, next) = try await editor.askStep(self) { coordinator in
                let answer = try await coordinator.editResults(steps, expected: expected)
                return (answer, answer.snapshot)
            }
            if let saving { savedSelection = saving; deselectPending = false }
            ownSteps += 1
            changeLanded(next.version.revision)
            guard let document = next.document else { return ok("{\"ok\":true}") }
            // Chip off, the user's own selection is parked by now: one that is there is Senko's.
            ownSelection = state.chip == nil && document.hasSelection
            var answer: [String: ImagesJSON] = ["ok": .bool(true), "layers": .number(Double(document.flattenedLayers.count)),
                                                "width": .number(Double(document.width)), "height": .number(Double(document.height))]
            let answered = ImagesAsk.results(Array(results.suffix(ops.count)))
            if !answered.isEmpty { answer["results"] = .array(answered) }
            if let active = document.activeLayer { answer["activeLayer"] = .number(Double(active)) }
            if selectionOn, let box = document.selectionBounds { answer["selection"] = .array(box.map { .number(Double($0)) }) }
            return await ok(answer, showing: next)
        } catch where Self.isStale(error) {
            return await staleRefusal()
        } catch Hold.busy {
            return refuse("busy", Self.busyMessage)
        }
    }

    /// A step refused because the image moved on. Nothing of Senko's landed yet: the mark and the lock go. The editor shows
    /// the image as it is now; `seen` stays, so Senko re-reads (outline) before it edits again: never a blind retry.
    private func staleRefusal() async -> EditorHostToolResult {
        staleRefusals += 1
        await dropUnlandedHold()
        if let current = try? await editor.coordinator.current(editor.id) { editor.receive(current) }
        noteInterleaving()
        return refuse("stale_revision", staleRefusals >= 2 ? ImagesAsk.Refusal.staleStop : ImagesAsk.Refusal.staleRetry)
    }

    // MARK: senko_picture

    /// senko_picture: a new picture (mode new) placed as a "Senko picture" layer, or a selection fill (mode selection): the
    /// composite around the selection as the reference, the picture made from it placed as a "Senko fill" layer on the
    /// reference's rect, masked to the selection with a feathered edge. The answer is the layer's id and box, with the
    /// picture itself.
    /// - The picture is made before the image is held (the user keeps editing meanwhile); a failure adds nothing.
    /// - A Stop while the picture is made adds nothing, and the picture is never asked for again.
    /// - A place refused stale keeps the picture for the retry; a failure after the place undoes it.
    private func picture(_ args: [String: Any]) async -> EditorHostToolResult {
        let request: ImagesAsk.PictureRequest
        switch ImagesAsk.picture(args) {
        case .success(let value): request = value
        case .failure(let refusal): return EditorHostToolResult(text: refusal.json, success: false, imagePNG: nil)
        }
        if staleRefusals >= 2 { return refuse("stale_revision", ImagesAsk.Refusal.staleStop) }
        guard let document = editor.snapshot.document else { return refuse("closed", Self.closedMessage) }
        var plan: ImagesAsk.FillPlan?
        if request.mode == "selection" {
            guard selectionOn, let selection = ImagesAsk.fillSelection(document) else { return refuse("no_selection", ImagesAsk.Refusal.noSelection) }
            plan = ImagesAsk.fillPlan(canvas: (document.width, document.height), selection: selection)
        }
        if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
        let bytes: Data
        if let kept = keptPicture, kept.prompt == request.prompt, kept.mode == request.mode, kept.quality == request.quality, kept.plan == plan {
            bytes = kept.bytes
        } else {
            do {
                bytes = try await make(request, plan: plan, canvas: (document.width, document.height))
            } catch SlidesAskImageError.unavailable {
                return refuse("image_unavailable", ImagesAsk.Refusal.imageUnavailable)
            } catch AIDataSharingError.permissionRequired {
                return refuse("consent_declined", AIDataSharingError.permissionRequired.errorDescription
                              ?? "The user declined sharing data for pictures.") // l10n-ok: said to the model
            } catch {
                if Task.isCancelled { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
                return refuse("image_failed", SlidesAsk.fill(ImagesAsk.Refusal.imageFailed, ["message": ImagesEditorModel.message(error)]))
            }
        }
        // Stop came while the picture was made: the picture arrived anyway, and is dropped.
        guard !Task.isCancelled else { return refuse("stopped", "Stopped.") } // l10n-ok: said to the model
        keptPicture = nil
        guard showsImage else { return refuse("closed", Self.closedMessage) }
        let image: ImagesImportedImage
        let shown: Data
        do {
            let name = Self.fileName(plan == nil ? Self.pictureLayerName : Self.fillLayerName)
            (image, shown) = try await Task.detached(priority: .userInitiated) {
                let file = try plan.map { try ImagesAskRaster.unpad(bytes, plan: $0) } ?? bytes
                let image = try ImagesImportedImage.decode(file, name: name + "." + ImagesAskRaster.fileExtension(file))
                return (image, Self.png(file) ?? file)
            }.value
        } catch {
            return refuse("image_failed", SlidesAsk.fill(ImagesAsk.Refusal.imageFailed, ["message": ImagesEditorModel.message(error)]))
        }
        do {
            try await takeImage()
            if seen == nil { await refreshSeen() }
            guard let start = seen else { throw Hold.closed }
            var at = try await mark(at: start)
            // Chip off: the selection is parked and dropped before Senko's first change of any kind (_selectionRule).
            if deselectPending {
                let channel = Self.temporaryChannel()
                let expected = version(at)
                at = try await editor.askStep(self) { coordinator in
                    let next = try await coordinator.edit(Self.saveAndDeselect(channel), expected: expected)
                    return (next.version.revision, next)
                }
                savedSelection = channel
                deselectPending = false
                ownSteps += 1
                lastChange = at
                undoLanded = true
                seen = at
            }
            let before = Set(editor.snapshot.document?.flattenedLayers.map(\.id) ?? [])
            #if DEBUG
            if let beforePlace = testBeforePlace { try await beforePlace() }
            #endif
            let expected = version(at)
            let placed = try await editor.askStep(self) { coordinator in
                let placed = try await coordinator.placeImage(image, expected: expected)
                return (placed, placed)
            }
            // Senko's own step for the squash and for `seen`; reported once the whole picture landed.
            ownSteps += 1
            lastChange = placed.version.revision
            undoLanded = true
            seen = placed.version.revision
            guard let layer = placed.document?.flattenedLayers.first(where: { !before.contains($0.id) }) ?? placed.document?.active else {
                return refuse("image_failed", SlidesAsk.fill(ImagesAsk.Refusal.imageFailed, ["message": "the image didn't take the picture"])) // l10n-ok: said to the model
            }
            if let plan {
                do {
                    #if DEBUG
                    if let afterPlace = testAfterPlace { try await afterPlace() }
                    #endif
                    let steps = Self.fillSteps(layer: layer.id, plan: plan, document: placed.document)
                    let at = version(placed.version.revision)
                    let masked = try await editor.askStep(self) { coordinator in
                        let masked = try await coordinator.edit(steps, expected: at)
                        return (masked, masked)
                    }
                    ownSteps += 1
                    lastChange = masked.version.revision
                    seen = masked.version.revision
                } catch {
                    await takeBack(placed.version.revision)
                    return refuse("image_failed", SlidesAsk.fill(ImagesAsk.Refusal.imageFailed, ["message": ImagesEditorModel.message(error)]))
                }
            }
            changeLanded(seen ?? placed.version.revision)
            let landed = editor.snapshot.document?.flattenedLayers.first { $0.id == layer.id }
            let box = (landed?.bounds ?? layer.bounds ?? []).map { ImagesJSON.number($0.rounded()) }
            return ok(ImagesAsk.text(.object(["layer": .number(Double(layer.id)), "name": .string(landed?.name ?? layer.name), "box": .array(box)])),
                      image: shown)
        } catch where Self.isStale(error) {
            keptPicture = (request.prompt, request.mode, request.quality, plan, bytes)
            return await staleRefusal()
        } catch Hold.closed {
            return refuse("closed", Self.closedMessage)
        } catch Hold.busy {
            return refuse("busy", Self.busyMessage)
        } catch {
            return refuse("image_failed", SlidesAsk.fill(ImagesAsk.Refusal.imageFailed, ["message": ImagesEditorModel.message(error)]))
        }
    }

    /// The picture's bytes: a new one at the closest canvas aspect, or a fill made from the composite's reference.
    private func make(_ request: ImagesAsk.PictureRequest, plan: ImagesAsk.FillPlan?, canvas: (Int, Int)) async throws -> Data {
        guard let plan else {
            let size = ImagesAsk.fillPlan(canvas: canvas, selection: [0, 0, canvas.0, canvas.1]).size
            return try await pictures.generate(prompt: request.prompt, size: size, quality: request.quality)
        }
        let composite = try await editor.coordinator.exportPNG(editor.id)
        let reference = try await Task.detached(priority: .userInitiated) { try ImagesAskRaster.reference(composite: composite, plan: plan) }.value
        try Task.checkCancellation()
        return try await pictures.edit(prompt: request.prompt, reference: reference, size: plan.size, quality: request.quality)
    }

    /// A fill that failed after its place: the place is undone, so no unmasked layer remains.
    private func takeBack(_ placed: UInt64) async {
        let at = version(placed)
        guard let undone = try? await editor.askStep(self, { coordinator in
            let undone = try await coordinator.run(.init(id: "edit.undo"), expected: at)
            return (undone, undone)
        }) else { return }
        ownSteps -= 1
        lastChange = undone.version.revision
        seen = undone.version.revision
    }

    /// The fill's one batch on the placed layer `layer`: the selection is kept in a temporary alpha channel, the layer is
    /// moved and scaled onto the plan's rect (with nothing selected, so the whole layer moves), the selection comes back
    /// and is feathered into the layer's mask, then the selection is put back as it was and the channel deleted.
    static func fillSteps(layer: UInt64, plan: ImagesAsk.FillPlan, document: ImagesDocument?) -> [ImagesCommandRequest] {
        let channel = temporaryChannel()
        let target = document?.transformTargets?.first { $0.kind == "pixels" && $0.layer == layer }
        let fallback = document?.flattenedLayers.first { $0.id == layer }?.bounds.map {
            CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3])
        }
        let from = target?.rect ?? fallback ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let to = CGRect(x: plan.rect[0], y: plan.rect[1], width: plan.rect[2], height: plan.rect[3])
        var transform: [String: ImagesJSON] = ["target": .string("pixels"), "layer": .number(Double(layer))]
        transform["matrix"] = .array(ImagesCanvasGeometry.matrix(from: from, to: to, angle: 0).map(ImagesJSON.number))
        return [
            .init(id: "select.saveSelection", params: ["name": .string(channel)]),
            .init(id: "select.deselect"),
            .init(id: "edit.transform", params: transform),
            .init(id: "select.loadSelection", params: ["channel": .string(channel)]),
            .init(id: "select.modify.feather", params: ["radius": .number(Double(plan.feather))]),
            .init(id: "layer.layerMask.revealSelection"),
            .init(id: "select.loadSelection", params: ["channel": .string(channel)]),
            .init(id: "channel.delete", params: ["channel": .string(channel)]),
        ]
    }

    /// Chip off: the user's selection kept in `channel`, then nothing selected.
    static func saveAndDeselect(_ channel: String) -> [ImagesCommandRequest] {
        [.init(id: "select.saveSelection", params: ["name": .string(channel)]), .init(id: "select.deselect")]
    }

    /// A temporary alpha channel's name no image already has.
    static func temporaryChannel() -> String { "Senko selection " + UUID().uuidString.prefix(8) } // l10n-ok: deleted before the step ends

    /// The layer name as the place's file name: the engine names the layer after it (without the extension).
    static func fileName(_ layer: String) -> String {
        let name = layer.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "\0", with: "")
        return name.isEmpty || name.utf8.count > 200 ? "Senko" : name
    }

    /// The picture for the tool result, which the chat sends as image/png: PNG bytes as they are, JPEG or WebP re-encoded.
    nonisolated static func png(_ bytes: Data) -> Data? {
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return bytes }
        return UIImage(data: bytes)?.pngData()
    }

    // MARK: Mark, squash

    /// A step refused because the image moved on: the coordinator's session check or the engine's revision check.
    nonisolated static func isStale(_ error: Error) -> Bool {
        if let failure = error as? ImagesFailure { return failure == .stale }
        if let bridge = error as? PhotoCraftSession.BridgeError { return bridge.code == 3 }
        return false
    }

    /// A change landed: the squash's revision and what Senko has now seen.
    private func changeLanded(_ revision: UInt64) {
        changed = true
        undoLanded = true
        lastChange = revision
        seen = revision
    }

    /// `senko.history.mark`, once per message, right before its first change, at `expected` (a moved image refuses it
    /// stale). Answers the revision the change goes out at (a floating piece put down first moves it).
    private func mark(at expected: UInt64) async throws -> UInt64 {
        guard !marked else { return expected }
        let at = version(expected)
        let revision = try await editor.askStep(self) { coordinator in
            let answer = try await coordinator.runResult(.init(id: "senko.history.mark"), expected: at)
            return (answer.snapshot.version.revision, answer.snapshot)
        }
        marked = true
        markCanvas = editor.snapshot.document?.canvasId
        markRevision = revision
        ownSteps = 0
        if seen == expected { seen = revision }
        #if DEBUG
        marks += 1
        if let afterMark = testAfterMark { try await afterMark() }
        #endif
        return revision
    }

    /// The way out (spec §4.6), on every exit:
    /// 1. Smart Object contents Senko opened are closed (a squash runs on the marked canvas; the selection channel lives there).
    /// 2. With the image still at Senko's last step and no other writer's step in between: the user's selection is put back
    ///    (chip off), and this message's steps are squashed into one "Senko Edit" step whose revision guards the panel's
    ///    Undo. A mark with no net change puts the marked History back. With nothing of Senko's left (a picture that failed
    ///    after the chip-off deselect), History first goes back to the mark, so no empty step stays.
    /// 3. Otherwise (another writer moved the image, or a step above failed): nothing is folded, so that writer's step stays
    ///    its own and the panel's Undo is off; the selection is put back where it can be, and the mark is dropped
    ///    (`senko.history.unmark`) so the state it holds is freed. The temporary selection channel never stays: with the
    ///    contents still open it is put back as soon as the marked canvas is active again (ImagesEditorModel).
    private func settle() async {
        guard marked else { return }
        // The image as it is now: another writer's step since Senko's last one shows here (the image is held).
        await refreshImage()
        marked = false
        let own = lastChange ?? markRevision
        let foreign = own == nil || revision != own || interleaved
        let closed = await closeContents()
        if !foreign, closed {
            do {
                var at = revision
                if !changed, ownSteps > 0 {
                    // Nothing of Senko's is left: its steps (the chip-off deselect) are undone, which brings the selection
                    // back and drops the channel, and the squash then finds no net change. Only Senko's own steps are
                    // undone, never past the mark (with History trimmed at its limit the engine drops the mark instead,
                    // the squash below fails and the way out unmarks, still with no empty step).
                    for _ in 0..<ownSteps where editor.snapshot.document?.canUndo != false {
                        let from = version(at)
                        at = try await editor.askStep(self) { coordinator in
                            let next = try await coordinator.run(.init(id: "edit.undo"), expected: from)
                            return (next.version.revision, next)
                        }
                    }
                    savedSelection = nil
                } else if let channel = savedSelection {
                    at = try await restoreSelection(channel, at: at)
                    savedSelection = nil
                }
                let expected = version(at)
                let squash = try await editor.askStep(self) { coordinator in
                    let answer = try await coordinator.runResult(.init(id: "senko.history.squash"), expected: expected)
                    return (answer, answer.snapshot)
                }
                // No fold (nothing of Senko's is left, its steps undone): there is no step of Senko's to take back.
                let folded: Bool = if case .object(let result) = squash.result, case .bool(true)? = result["squashed"] { true } else { false }
                revisionAfter = changed && folded ? squash.snapshot.version.revision : nil
                // Senko's own last view still holds after its own way-out steps.
                if seen == own { seen = squash.snapshot.version.revision }
                return
            } catch {
                // Below: the steps stay separate, so no single-step Undo.
            }
        }
        revisionAfter = nil
        if let channel = savedSelection {
            savedSelection = nil
            if editor.snapshot.document?.canvasId == markCanvas {
                if (try? await restoreSelection(channel, at: revision)) == nil { await dropChannel(channel) }
            } else if let markCanvas {
                editor.askLeftChannel = (canvas: markCanvas, channel: channel)
            }
        }
        // A failed squash used the mark up already; any other way here frees it now.
        await unmark()
    }

    /// Closes Smart Object contents Senko opened, back to the marked canvas; a refused close is tried once more after a
    /// re-read. False when the marked canvas isn't active at the end.
    private func closeContents() async -> Bool {
        var closes = 0, retried = false
        while closes < 16, let document = editor.snapshot.document, document.canvasId != markCanvas, document.contentsParent != nil {
            closes += 1
            let at = version(revision)
            #if DEBUG
            let fail = testFailClose
            #else
            let fail = false
            #endif
            let next = try? await editor.askStep(self) { coordinator in
                if fail { throw PhotoCraftSession.BridgeError(code: 5, message: "close refused") }
                let next = try await coordinator.run(.init(id: "senko.closeContents"), expected: at)
                return (next.version.revision, next)
            }
            if next == nil {
                guard !retried else { return false }
                retried = true
                await editor.refresh()
            }
        }
        return editor.snapshot.document?.canvasId == markCanvas || editor.snapshot.document?.contentsParent == nil
    }

    /// The temporary selection channel alone, when putting the selection back failed: it never stays in the user's file.
    private func dropChannel(_ channel: String) async {
        let at = version(revision)
        _ = try? await editor.askStep(self) { coordinator in
            let next = try await coordinator.edit([.init(id: "channel.delete", params: ["channel": .string(channel)])], expected: at)
            return ((), next)
        }
    }

    /// Puts the user's selection back from `channel` and deletes it: one batch at `at`; answers the new revision.
    private func restoreSelection(_ channel: String, at: UInt64) async throws -> UInt64 {
        #if DEBUG
        if testFailRestore { throw PhotoCraftSession.BridgeError(code: 5, message: "restore refused") }
        #endif
        let expected = version(at)
        return try await editor.askStep(self) { coordinator in
            let next = try await coordinator.edit([.init(id: "select.loadSelection", params: ["channel": .string(channel)]),
                                                   .init(id: "channel.delete", params: ["channel": .string(channel)])],
                                                  expected: expected)
            return (next.version.revision, next)
        }
    }
}
