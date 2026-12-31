import AVFoundation
import Foundation
import Observation
import PhotosUI
import SwiftUI

@MainActor @Observable final class VideosModel {
    let worker = VideosWorker()
    let playback: VideoPlayback
    var projects: [VideoProject] = []
    var snapshot = VideoJSON.null { didSet { followTrimRow(from: oldValue) } }
    var commands: [VideoCommand] = []
    /// The paused still (full size, PNG) and its decoded image.
    var preview = Data() { didSet { previewImage = UIImage(data: preview) } }
    private(set) var previewImage: UIImage?
    /// What the still was rendered for: `update()` re-renders only when this changes.
    fileprivate var previewKey: PreviewKey?
    fileprivate struct PreviewKey: Equatable { let revision: VideoJSON; let version: VideoJSON; let frame: Int64; let gpu: Bool; let hardwareDecoding: Bool; let offline: [String] }
    /// A small, latest-wins frame while the ruler is dragged; cleared once the full still lands.
    private(set) var scrubImage: UIImage?
    @ObservationIgnored private var scrubWanted: Int64?
    @ObservationIgnored private var scrubTask: Task<Void, Never>?
    @ObservationIgnored private var scrubbing = false
    static let scrubEdge = 320
    /// Frames the playback cache holds at preview size, refreshed after a pause and after edits
    /// (the band behind the ruler while paused; playback reports its own range live).
    private(set) var readyRanges: [ClosedRange<Int64>] = []
    var busy = false
    /// The editor refuses an edit now (`perform`'s guard): work is running (Ask Senko holding the editor among it) or a
    /// voice-over is recording. Controls that write at once (the Clip list's sliders) are off while it holds.
    var editsRefused: Bool { Self.refusesEdits(busy: busy, recording: recordingSince != nil) }
    static func refusesEdits(busy: Bool, recording: Bool) -> Bool { busy || recording }
    /// Counts pieces of work that finished, failed or were refused, so a control that wrote a value can show the
    /// project's again whether or not the write changed it (a refused or failed write changes nothing it observes).
    private(set) var workSettled = 0
    /// A control's write that sends nothing (its clip is gone, or has no sound) still settles, so the control shows the
    /// project's value again.
    func settleUnsentWrite() { workSettled &+= 1 }
    /// Work that changes the project is running (`perform`'s `edits`): the title row says "Editing…" only then.
    private(set) var editing = false
    var error: String?
    var progress: Double?
    // MARK: Forms (VideoForms.swift)

    /// The open command's form, in the shell's panel, the inspector's Properties or a sheet (`formPlacement`). Changing it
    /// closes the old form (`formChanged`).
    var selectedCommand: VideoCommand? { didSet { if oldValue?.id != selectedCommand?.id { formChanged() } } }
    /// Editing tools are open: a form like the commands. They open at their start.
    var toolsOpen = false {
        didSet {
            guard oldValue != toolsOpen else { return }
            if !toolsOpen { toolsPage = nil }
            formChanged()
        }
    }
    /// The open page of Editing tools; one left forgets its unfinished choices.
    var toolsPage: VideoToolsPage? {
        didSet {
            guard oldValue != toolsPage else { return }
            toolsCommand = nil
            if let oldValue {
                drafts.endTyping(VideoFormDrafts.tools, keeping: false)
                drafts.leave("\(VideoFormDrafts.tools)/\(oldValue.draftPrefix)")
            }
            drafts.report(VideoFormDrafts.tools, VideoFormState())
        }
    }
    /// The command open from All editing commands, over its list.
    var toolsCommand: VideoCommand? {
        didSet {
            guard oldValue?.id != toolsCommand?.id else { return }
            formApplying = false
            if let oldValue { drafts.leave(VideoFormDrafts.tools(oldValue) + "/") }
        }
    }
    /// Media's sheet or the Clip panel; wide has both in its inspector.
    var openPanel: VideoPanel? {
        didSet {
            // Into wide it closes for the inspector, which has the same list.
            if oldValue == .clip, openPanel != .clip, layoutMode != .wide { drafts.endTyping(VideoFormDrafts.clip) }
            if openPanel != nil { endTrimRow() }
        }
    }
    /// The open form's unsaved values: they outlive the views, which a fold or a rotation makes again elsewhere.
    @ObservationIgnored let drafts = VideoFormDrafts()
    /// The open form's Apply runs: it stays until that is over, and nothing closes it by hand meanwhile.
    var formApplying = false
    /// Bumps each time the open form changes (a close or a replacement), never when a form only moves to another host
    /// (a fold) or hides behind another inspector tab. What a form shows on the preview is owned by its
    /// generation (`previewShapeOwner`).
    @ObservationIgnored var formGeneration = 0
    /// The form generation whose mask or points the preview shows.
    @ObservationIgnored var previewShapeOwner: Int?
    /// A finished file waiting to be shared, or being shared. The open project's only.
    var sharing: URL? { didSet { stayedToShare = false } }
    /// `leave` kept the project open for `sharing` once: the next one closes.
    @ObservationIgnored private var stayedToShare = false
    /// The playhead: the playback clock while playing, else the committed frame.
    var frame: Int64 {
        get { playback.isActive ? playback.clockFrame : committedFrame }
        set { committedFrame = newValue }
    }
    private var committedFrame: Int64 = 0
    var isPlaying: Bool { playback.isActive }
    /// A paused playback frame that arrived while another action was running (or while Ask Senko holds the editor: the
    /// playhead commit waits for `releaseAsk`, so Ask's next step isn't refused stale).
    fileprivate(set) var pendingPlayhead: Int64?
    /// Every open or close starts a new generation: a queued rename belongs to the generation it was asked in.
    var open = false {
        didSet {
            projectGeneration &+= 1
            projectID = nil
            mediaTrackID = nil
            // One project's file and chat never show over the next.
            sharing = nil
            pendingRename = nil
            folderSize = nil
            folderSizeRevision = nil
            dropAsk()
            // Item and clip ids restart per project: the last one's tiles must never show in the next.
            filmstrips.removeAll()
            initialTabPending = open
            closeForms()
            // Closed for a document chat's project (`openFromChat`): that one opens next.
            if oldValue, !open, let id = chatRequest { openProject(id) }
        }
    }
    /// The open project's id (its folder's name, `VideoProject.id`), read from the worker at the first `update()` after a
    /// project opens; nil while none is open. Ask Senko's host and the chat's routing name the project by it.
    private(set) var projectID: UUID?
    @ObservationIgnored fileprivate(set) var projectGeneration = 0
    /// The latest name a queued rename will apply, and the queue's task.
    fileprivate(set) var pendingRename: String?
    @ObservationIgnored fileprivate var renameTask: Task<Void, Never>?
    /// The project's size on disk as Info last read it, the revision it is of, and the project being read now.
    fileprivate var folderSize: Int64?
    @ObservationIgnored fileprivate var folderSizeRevision: VideoJSON?
    @ObservationIgnored fileprivate var folderSizeReading: Int?
    var transferLabel: String?
    var transferProgress: Double?
    var cancellingTransfer = false
    private var activeTransfer: VideoTransfer?
    private var photoProgress: Progress?
    private var manualTransferProgress = false
    var missingMedia: [VideoJSON] = []
    var scopes = VideoJSON.null
    var multicam = VideoJSON.null
    var conversionNotes: [String] = []
    var transcript = VideoJSON.null
    var recordingSince: Date? { didSet { if recordingSince != nil { endTrimRow() } } }
    private let capture = VideoVoiceCapture()
    private let speech = VideoSpeech()
    private var recordingFrame: Int64 = 0
    private var recordingTrackID: Int64?
    var useGPU = false
    var hardwareDecoding = true
    /// On-preview handles (VideoPreviewModel.swift): the paused playhead's item boxes, the selected item, the gesture.
    var overlays: [VideoOverlayItem] = []
    var overlayFrame = CGSize.zero
    /// Observed: the transform box shows once it matches the playhead (`previewToolActive`), so a read that lands after a
    /// scrub with the same items still redraws it.
    var overlayKey: VideoOverlayKey?
    @ObservationIgnored var overlayFetching: VideoOverlayKey?
    var previewTarget: VideoPreviewTarget?
    var previewDrag: VideoPreviewDrag?
    var previewHeld: VideoPreviewHeld?
    /// The timeline selection the preview last followed (`syncPreviewTargetToSelection`); nil until a project's first read.
    @ObservationIgnored var previewSeenSelection: [Int64]?
    /// The property the last gesture edited (the keyframe diamond's).
    var previewProperty = VideoTransformKind.position
    @ObservationIgnored var previewTouch: VideoPreviewTouch?
    @ObservationIgnored var previewLastTap: (date: Date, point: CGPoint, target: VideoPreviewTarget?)?
    @ObservationIgnored var previewSelectTask: Task<Void, Never>?
    /// Masks and effect points on the preview: the gesture in progress, the one just committed (drawn until the next
    /// revision), the mask vertex whose tangents show, the effect form's point values (unsaved edits included).
    var previewShape: VideoShapeDrag?
    var previewShapeHeld: VideoShapeDrag?
    var previewMaskVertex: Int?
    var previewPointValues: [String: VideoJSON] = [:]
    /// The forms' "Exact values" disclosure: collapsed until opened, then kept open for this session.
    var exactValuesExpanded = false {
        didSet { if !exactValuesExpanded { fieldsWent() } }
    }
    /// Titles (VideoTitleEditing.swift): the typing session, the Title panel's layer, the debounce, the title commands'
    /// queue, the pending "tap again to type" on a selected title.
    var titleEditing: VideoTitleEditing?
    var titlePanelTarget: VideoTitleTarget? {
        didSet { if oldValue != titlePanelTarget { drafts.endTyping(Self.titlePanelCommand.id) } }
    }
    @ObservationIgnored var titleDebounceTask: Task<Void, Never>?
    @ObservationIgnored var titleQueue: Task<Void, Never>?
    @ObservationIgnored var previewEditTask: Task<Void, Never>?
    @ObservationIgnored var titleSessionCount = 0
    /// The session whose `graphics.setText` was applied last and the revision its refresh left (the merge rule).
    @ObservationIgnored var titleStep: (session: Int, revision: VideoJSON)?
    /// Per title: the text last sent or queued and the revision when it was asked (`titleText`).
    @ObservationIgnored var titleSeeds: [VideoTitleTarget: (text: String, revision: VideoJSON)] = [:]
    /// A Title panel change waiting for its debounce (a color pick); `settleTitle` writes it at once.
    @ObservationIgnored var titlePendingWrite: (target: VideoTitleTarget, key: String, value: VideoJSON, task: Task<Void, Never>)?
    /// The Transition panel's transition, by where it sits (a type change re-applies it under a new id).
    var transitionPanelTarget: VideoTransitionTarget? {
        didSet { if oldValue != transitionPanelTarget { drafts.endTyping(Self.transitionPanelCommand.id) } }
    }
    /// Destination chosen in Media or by a timeline lane; nil lets the media type choose.
    var mediaTrackID: Int64?
    /// The timeline's ripple toggle: trims move the later clips. Per editor session (reset when a project opens), not saved.
    var timelineRipple = false
    /// The timeline's zoom factor (1: the whole sequence fits the width; 0.25…16) and the frame at its leading edge. They
    /// live here, not in the timeline view, so a fold, unfold, rotation or any layout-mode change keeps them. Reset when
    /// a project opens. The zoom buttons and the pinch go through `setTimelineZoom(_:keepingFrameAt:)`; a viewport rescale
    /// keeps both (the zoom is relative to the width) and scrolls back to the leading frame.
    private(set) var timelineZoom: Double = 1
    var timelineLeadingFrame: Int64 = 0
    /// Bumped when the model moves the zoom and leading frame itself (the zoom keys): the timeline scrolls to them.
    var timelineScrollRequest = 0
    /// The arrangement the editor last laid out (VideosLayout.mode): mode-dependent menus and shortcuts read it.
    var layoutMode: VideosLayoutMode = .compact {
        // The inspector's Clip list has no panel to go to.
        didSet { if oldValue == .wide, layoutMode != .wide, openPanel != .clip { drafts.endTyping(VideoFormDrafts.clip) } }
    }
    /// The wide inspector's tab; kept while the layout switches. A project opens on `VideoInspectorRules.initialTab`
    /// (`applyInitialInspectorTab`); the tab chosen after that is remembered per project for this session.
    var inspectorTab: VideoInspectorTab = .properties {
        didSet {
            if let projectID, !applyingInitialTab { savedInspectorTabs[projectID] = inspectorTab }
            // Its Properties has the open form, or the Clip list.
            if layoutMode == .wide, oldValue == .properties, inspectorTab != .properties { fieldsWent() }
        }
    }
    @ObservationIgnored private var savedInspectorTabs: [UUID: VideoInspectorTab] = [:]
    @ObservationIgnored private var applyingInitialTab = false
    /// A project just opened: its first refresh sets the inspector's tab (once; a fold or rotation never does).
    @ObservationIgnored private var initialTabPending = false
    #if DEBUG
    /// UI tests only (`-videosUITestLayoutToggle YES`, `videos.debug.toggleCompact`): the editor lays out as compact
    /// whatever its size, so a test can leave wide mid-edit without a relaunch. `-videosUITestForceCompact YES` starts
    /// compact, so a test can enter wide the same way.
    var debugForceCompact = UserDefaults.standard.bool(forKey: "videosUITestForceCompact")
    /// `-videosUITestResizeToggle YES`: `videos.debug.resize` lays the editor out at most 400 points tall and back (a
    /// window resize without a relaunch: compact ↔ landscape on a phone), so a UI test can change the mode mid-edit.
    var debugShortWindow = false
    #endif
    /// The clip whose long-press menu is open, on the timeline or on the preview (VideoContextBar.swift).
    var clipMenu: VideoClipMenuTarget?
    /// The trim row in the clip's context bar (VideoTrimRow.swift); nil while the bar has the clip's actions.
    var trimRow: VideoTrimRow?
    /// One of its steps is on its way: a held button's next one waits.
    @ObservationIgnored var trimStepPending = false
    /// A Cut or Copy landed in this editor session: Paste is offered from then on (reset when a project opens).
    var clipboardFilled = false
    /// A preview hold was recognized for the touch now ending: its tap is not a tap (VideoContextBar.swift).
    @ObservationIgnored var previewHolding = false
    /** The touch under a preview hold moved past the tap slop (a drag): its end is a move, never the menu. */
    @ObservationIgnored var previewHoldDragged = false
    /// A clip action's commands are on their way: another waits (no double send, nothing between its steps).
    var clipActionPending = false
    /// The run of revisions the model's own commands produced (`noteOwnRevision`): a preview gesture or commit computed
    /// at one of them still stands (VideoPreviewModel.swift).
    @ObservationIgnored var ownRevisions = VideoOwnRevisions()
    /// Preview gesture commits sent and not yet answered (`runPreviewSteps`).
    @ObservationIgnored var previewCommitsPending = 0
    /// One of the model's own commands took the project from `before` to `after` (the test seam's engine calls it too).
    func noteOwnRevision(before: VideoJSON, after: VideoJSON) { ownRevisions.note(before: before, after: after) }
    /// Test seam: the engine calls the preview tools make (nil: the worker and `run`).
    @ObservationIgnored var previewCalls: VideoPreviewCalls?
    var isHDR: Bool { snapshot["sequence"]["settings"]["color"]["working"].text.lowercased().contains("2100") }
    func exportHDR() { transfer(AppLocalized("Exporting HDR video")) { transfer in self.sharing = try await self.worker.nativeExport(transfer: transfer, gpu: self.useGPU, hdr: true) } }
    func cameraPreview(angle: Int64, frame: Int64) async throws -> Data { try await worker.cameraPreview(angle: angle, frame: frame) }
    func keyframeCurve(_ base: [String: VideoJSON]) async throws -> VideoJSON { var params = base; params["op"] = .string("keyframeCurve"); return try await worker.host(params) }
    private var externalChanges = false
    /// "Updated by Senko": the agent changed the open project (`.senkoVideosChanged` brought a new revision). It
    /// dismisses itself after `VideosChrome.senkoBannerSeconds`.
    private(set) var senkoUpdate = false
    @ObservationIgnored private var senkoUpdateToken = 0
    /// The revision the agent's change left: the banner (and its Undo) stays only while the project is still there, so
    /// its Undo can never take back an edit of the person's own. Selection and playhead moves carry it forward.
    @ObservationIgnored private var senkoRevision = VideoJSON.null
    /// The agent steps the banner reports (V5 Task 9): its Undo takes them all back when nothing else came between.
    @ObservationIgnored private var senkoRun: VideoSenkoRun?
    /// How long the banner stays (a DEBUG seam holds it for UI tests).
    @ObservationIgnored var senkoBannerSeconds = VideosChrome.senkoBannerSeconds
    /// The last edit failed and left the project unsaved: the title row says "Not saved" until an edit saves.
    private(set) var saveFailed = false
    /// Ask Senko on the open project (phase 4): the chat engine's host for it, made when the panel first opens and dropped
    /// by Done and the screen going away (VideosAskTeardown). The host holds this model strongly.
    private(set) var askHost: VideosEditorHost?
    /// The panel's hold on the project's chat.
    private(set) var askSession: EditorChatSession?
    /// Tests: where the panel's chat comes from (nil: the project's own chat, or the `-videosAskFake` scripted chat).
    @ObservationIgnored var askLoadVM: ((DocumentRef) async -> AIChatViewModel)?
    /// Ask Senko's panel is open.
    var askOpen = false
    /// The panel's Minimize: the panel is hidden (`askOpen` false) and its chat stays attached, so a running message goes
    /// on; Ask Senko brings it back (`openAsk`). Every other way the panel opens or goes clears it.
    private(set) var askMinimized = false
    /// The panel's chat is running a message (EditorAskWatch): the Ask button's ring while the panel is minimized.
    private(set) var askWorking = false
    @ObservationIgnored private var askWatch: EditorAskWatch?
    /// How long Done and going to the background wait for Ask Senko's host to squash and let go of the editor (tests
    /// shorten it); past it the host abandons its hold.
    @ObservationIgnored var askStopBound: Duration = .seconds(10)
    /// A document chat's request this editor's window claimed (`openFromChat`): the project to open, then its panel.
    /// Cleared once its project's id is read (the panel opens), when another project opens, or when it can't open.
    private(set) var chatRequest: UUID?
    /// Shared videos (`createFromShared`) still becoming a project.
    private var sharedRequests = 0
    /// A project asked for from outside the library is on its way: the chat's, or a shared video's.
    var opening: Bool { chatRequest != nil || sharedRequests > 0 }
    /// How long `waitUntilIdle` waits for running work (tests shorten it).
    @ObservationIgnored var idleWaitBound: Duration = .seconds(10)
    /// Close was tapped: a second tap waits for the first.
    @ObservationIgnored private var leaving = false
    /// Done is waiting for Ask Senko to stop and let go (a second tap doesn't start another wait).
    @ObservationIgnored private var closingAsk = false
    /// An Ask Senko host holds the editor, from Senko's first change in a message until the message ends: `busy` stays
    /// set, so no edit, editing key, History jump or form starts; the host's steps go through `askStep`.
    private(set) var askHolding = false
    /// Who holds the editor for Ask (`holdForAsk`): only it steps and releases.
    @ObservationIgnored private var askHolder: ObjectIdentifier?
    /// The clip menu's Ask Senko, waiting for its popover to dismiss (`openAskAfterMenu`); `dropAsk` cancels it.
    @ObservationIgnored var pendingAskOpen: Task<Void, Never>?
    var selectedClip: VideoJSON { tracks.flatMap { $0["items"].array }.first { snapshot["sequence"]["selection"].array.contains($0["clip"]) } ?? .null }
    var ticksPerFrame: Int64 { let rate = snapshot["sequence"]["settings"]["frame_rate"]; return 254_016_000_000 * max(1, rate["den"].int) / max(1, rate["num"].int) }
    var tracks: [VideoJSON] { snapshot["sequence"]["video"].array + snapshot["sequence"]["audio"].array }
    var media: [VideoJSON] {
        func items(_ node: VideoJSON) -> [VideoJSON] { node["children"].array.flatMap { $0["children"] == .null ? [$0] : items($0) } }
        return items(snapshot["project"]["root"]).filter { $0["type"].text != "Sequence" } // l10n-ok: an engine type
    }
    @ObservationIgnored private var changes: NSObjectProtocol?
    /// Clip peaks kept across culling and scrolling (the timeline's waveforms; VideoTimeline.swift).
    @ObservationIgnored private(set) lazy var waveforms = VideoWaveformCache { [weak self] request in
        guard let self else { return [] }
        return try await self.waveform(clip: .integer(request.clip), start: request.start, duration: request.duration, bins: request.bins)
    }
    /// Filmstrip tiles kept across culling and edits (the timeline's video clips; VideoFilmstrip.swift).
    @ObservationIgnored private(set) lazy var filmstrips = VideoFilmstripStore(gate: { [weak self] in
        // Asked again as each read is sent: once Play is pressed no further tile read goes ahead of it.
        guard let self else { return false }
        return VideoFilmstripGate.allowed(self.playback.phase)
    }) { [weak self] request in
        guard let self else { return [] }
        return try await self.frames(clip: .integer(request.clip), start: request.start, duration: request.duration, count: request.count,
                                     height: request.height)
    }
    init() {
        playback = VideoPlayback(worker: worker)
        playback.onStop = { [weak self] frame in
            guard let self else { return }
            // A failure is surfaced once, here; the playhead commit may be replayed later.
            if case .failed(let message) = self.playback.phase { self.error = message }
            self.commitPlayhead(frame)
        }
        // The agent (senko-videos) edited a project: refresh, stopping playback if it changed.
        changes = NotificationCenter.default.addObserver(forName: .senkoVideosChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncFromEngine() }
        }
    }
    isolated deinit { if let changes { NotificationCenter.default.removeObserver(changes) } }
    /// Serializes engine work. Work that may change the project stops playback first and commits the
    /// playhead where playback was (`stopsPlayback`); reads and refreshes leave it playing.
    /// The returned task ends when the work does (nil when it did not start: busy or recording). `edits`: the work changes
    /// the project; moving the playhead, selecting, reading, exporting and refreshing do not.
    @discardableResult
    func perform(stopsPlayback: Bool = true, edits: Bool = false, onSuccess: (@MainActor () -> Void)? = nil, _ action: @escaping @MainActor () async throws -> Void) -> Task<Void, Never>? {
        guard !editsRefused else { workSettled &+= 1; formApplying = false; return nil }
        let playbackFrame = stopsPlayback ? stopPlayback() : nil
        busy = true
        editing = edits
        return Task {
            defer { finishWork() }
            do {
                if let playbackFrame { try await self.executeKeepingPreview("playhead.set", ["frame": .integer(playbackFrame)]) }
                try await action(); onSuccess?()
            } catch is CancellationError {} catch {
                self.error = error.localizedDescription
                // An edit that failed after changing the project (its save failed) leaves it unsaved.
                if self.open, let latest = try? await self.worker.inspect(), latest["project"]["dirty"].flag { self.saveFailed = true }
            }
        }
    }
    /// Work is over: the model is free again, and a playhead commit or an outside change that waited for it goes out.
    private func finishWork() {
        busy = false; editing = false; formApplying = false
        workSettled &+= 1
        if let frame = pendingPlayhead { pendingPlayhead = nil; commitPlayhead(frame) }
        else if externalChanges { externalChanges = false; syncFromEngine() }
    }
    /// Play from the playhead (the start once it reached the end); while preparing, stalled or
    /// playing, stop and commit the playhead where playback was.
    func togglePlay() {
        // Typing a title: its pending text is sent once and the session ends; playback starts after it lands.
        if titleEditing != nil || titlePendingWrite != nil, settleTitle() { afterTitleCommands { [weak self] in self?.togglePlay() }; return }
        // Starting (or stopping) playback drops a preview gesture without committing it.
        cancelPreviewGesture()
        abandonScrub()
        if let frame = stopPlayback() { commitPlayhead(frame); return }
        // Transport stays usable while Ask Senko holds the editor: playback only reads; the stop's commit waits.
        guard open, !busy || askHolding, recordingSince == nil else { return }
        let last = snapshot["sequence"]["durationFrames"].int - 1
        guard last >= 0 else { return }
        let start = frame >= last ? 0 : max(0, frame)
        playback.gpu = useGPU
        let token = playback.begin(at: start)
        Task {
            await self.playback.launch(token, at: start)
            if case .failed(let message) = self.playback.phase { self.error = message }
        }
    }
    /// Stops playback without committing, returning the frame playback reached.
    fileprivate func stopPlayback() -> Int64? {
        guard playback.isActive else { return nil }
        let frame = playback.stop(); committedFrame = frame; return frame
    }
    func pausePlayback() { if let frame = stopPlayback() { commitPlayhead(frame) } }
    /// The playhead goes to `frame`; what plays stops there.
    func movePlayhead(to frame: Int64) {
        if let calls = previewCalls { return calls.run([(id: "playhead.set", params: ["frame": .integer(frame)])]) }
        _ = stopPlayback()
        commitPlayhead(frame)
    }
    private func commitPlayhead(_ frame: Int64) {
        let frame = max(0, min(frame, snapshot["sequence"]["durationFrames"].int - 1))
        committedFrame = frame
        guard open, recordingSince == nil else { return }
        guard !busy else { pendingPlayhead = frame; return }
        perform { try await self.executeKeepingPreview("playhead.set", ["frame": .integer(frame)]); try await self.update() }
    }
    /// Commands that never change the picture: only the frame part of the still's key can move.
    private static let pictureNeutral = VideosChrome.pictureNeutral
    /// Runs `id`; for a picture-neutral command the still's key follows the new revision, so
    /// `update()` re-renders only when the frame moved (selecting a clip renders nothing).
    private func executeKeepingPreview(_ id: String, _ params: [String: VideoJSON]) async throws {
        let revision = snapshot["revision"], version = snapshot["version"]
        snapshot = try await worker.execute(id, params)
        noteOwnRevision(before: revision, after: snapshot["revision"])
        if Self.pictureNeutral.contains(id), senkoUpdate, senkoRevision == revision { senkoRevision = snapshot["revision"] }
        if Self.pictureNeutral.contains(id), let key = previewKey, key.revision == revision, key.version == version {
            previewKey = PreviewKey(revision: snapshot["revision"], version: snapshot["version"], frame: key.frame, gpu: key.gpu, hardwareDecoding: key.hardwareDecoding, offline: key.offline)
        }
    }
    func refresh() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "videosUITestFixture"), !open {
            perform {
                self.snapshot = try await self.worker.createFixture(); self.open = true; try await self.update()
                // `-videosUITestSenkoUpdate YES`: the "Updated by Senko" banner, held for screenshots.
                // `-videosUITestNoSelection YES`: nothing selected (the timeline as a project opens).
                if UserDefaults.standard.bool(forKey: "videosUITestNoSelection") {
                    self.snapshot = try await self.worker.execute("timeline.select", ["clips": .array([])]); try await self.update()
                }
                // `-videosUITestInOut "24,72"`: in and out marked at those frames (Ask Senko's range chip).
                if let marks = UserDefaults.standard.string(forKey: "videosUITestInOut")?.split(separator: ",").compactMap({ Int64($0) }),
                   marks.count == 2 {
                    self.snapshot = try await self.worker.execute("markers.markIn", ["time": .integer(marks[0] * self.ticksPerFrame), "target": .string("program")])
                    self.snapshot = try await self.worker.execute("markers.markOut", ["time": .integer(marks[1] * self.ticksPerFrame), "target": .string("program")])
                    try await self.update()
                }
                // `-videosUITestSenkoUpdate 3` (or "2,own,1"): that many agent cuts of V1, each its own History step, with the
                // banner held; "own" is a cut of the person's own between them (it ends the banner's run).
                if let plan = Self.senkoUpdatePlan(UserDefaults.standard.string(forKey: "videosUITestSenkoUpdate")) {
                    Task { await self.landSenkoSteps(plan) }
                } else if UserDefaults.standard.bool(forKey: "videosUITestSenkoUpdate") { self.senkoRevision = self.snapshot["revision"]; self.senkoUpdate = true }
                // `-videosUITestSplit YES`: the matte cut in two at 3 s (two touching clips on V1), the first one selected.
                if UserDefaults.standard.bool(forKey: "videosUITestSplit") {
                    self.snapshot = try await self.worker.execute("timeline.razor", ["time": .integer(72 * self.ticksPerFrame), "track": .string("V1")])
                    let first = self.snapshot["sequence"]["video"].array.first?["items"].array.first?["clip"] ?? .null
                    self.snapshot = try await self.worker.execute("timeline.select", ["clips": .array([first])])
                    try await self.update()
                }
                // `-videosUITestAnimatedTitle YES`: the title's position animated by two keyframes (frames 0 and 24) that
                // put it where it stands without them at the playhead (frame 12), so it draws a motion path.
                await self.refreshOverlays()
                if UserDefaults.standard.bool(forKey: "videosUITestAnimatedTitle"), let title = self.overlays.first(where: \.isLayer), let effect = title.effectIndex {
                    for (frame, x) in [(Int64(0), 520.0), (Int64(24), 760.0)] {
                        self.snapshot = try await self.worker.execute("effects.setParam", [
                            "clip": .integer(title.clip), "effect": .integer(Int64(effect)), "param": .string("position"),
                            "value": .array([.number(x), .number(360)]), "time": .integer(frame * self.ticksPerFrame), "keyframe": .bool(true)])
                    }
                    try await self.update()
                }
                await self.refreshOverlays()
                // `-videosUITestRotateShot YES`: the title selected and held mid-rotation (45°), for the chip's screenshot.
                // Screenshot-only: it drives the model's touch handlers in sequence pixels (the view as large as the
                // frame) and never releases, so `previewDrag` stays live and frozen on purpose. Any later `update()` at the
                // same revision keeps it; a revision change cancels it as for a real finger.
                if UserDefaults.standard.bool(forKey: "videosUITestRotateShot"), let title = self.overlays.first(where: \.isLayer),
                   let knob = VideoPreviewGeometry.handles(quad: title.quad)[.rotate] {
                    let size = self.overlayFrame, pivot = title.pivot
                    let radius = hypot(knob.x - pivot.x, knob.y - pivot.y), start = atan2(Double(knob.y - pivot.y), Double(knob.x - pivot.x))
                    self.previewTarget = title.target
                    self.previewTouchBegan(at: knob, in: size)
                    for step in 1...9 {
                        let angle = start + Double(step) * 5 * .pi / 180
                        self.previewTouchMoved(to: CGPoint(x: Double(pivot.x) + radius * cos(angle), y: Double(pivot.y) + radius * sin(angle)), in: size)
                    }
                }
                // `-videosUITestOpen <command id>`: the color clip selected (with a Tint effect for effects.setParam, and a
                // mask too for masks.set), then that command's form (screenshots of the control language).
                // `-videosUITestEffect <effect id>`: that effect instead of Tint (e.g. `spherize`, whose centre is a point).
                // `-videosUITestOpen title`: the fixture's title selected, its Title panel open.
                if UserDefaults.standard.string(forKey: "videosUITestOpen") == "title",
                   let clip = self.snapshot["sequence"]["video"].array.flatMap({ $0["items"].array }).first(where: { self.firstTitle(in: $0) != nil }),
                   let title = self.firstTitle(in: clip) {
                    self.snapshot = try await self.worker.execute("timeline.select", ["clips": .array([clip["clip"]])])
                    try await self.update()
                    await self.refreshOverlays()
                    self.openTitlePanel(title)
                }
                if let form = UserDefaults.standard.string(forKey: "videosUITestOpen"), form.contains(".") {
                    let matte = self.snapshot["sequence"]["video"].array.first?["items"].array.first?["clip"] ?? .null
                    if matte != .null {
                        self.snapshot = try await self.worker.execute("timeline.select", ["clips": .array([matte])])
                        if form == "effects.setParam" || form == "masks.set" {
                            let effect = UserDefaults.standard.string(forKey: "videosUITestEffect") ?? "tint"
                            self.snapshot = try await self.worker.execute("effects.apply", ["clips": .array([matte]), "effect": .string(effect)])
                        }
                        if form == "masks.set" { self.snapshot = try await self.worker.execute("masks.add", ["clip": matte, "shape": .string("ellipse")]) }
                        try await self.update()
                    }
                    self.selectedCommand = self.commands.first { $0.id == form }
                }
            }
            return
        }
        #endif
        perform(stopsPlayback: false) { self.projects = try await self.worker.list() }
    }
    func syncFromEngine() {
        guard !busy else { externalChanges = true; return }
        perform(stopsPlayback: false) {
            if self.open {
                let latest = try await self.worker.inspect()
                if latest["revision"] != self.snapshot["revision"] || latest["version"] != self.snapshot["version"] {
                    // The banner still up at the agent's last revision: this change continues its run (`update` ends it).
                    let previous = self.snapshot, run = self.continuingSenkoRun
                    // Another editor (the agent) changed the project: playback shows a stale snapshot.
                    if let frame = self.stopPlayback() { self.snapshot = try await self.worker.execute("playhead.set", ["frame": .integer(frame)]) }
                    else { self.snapshot = latest }
                    try await self.update()
                    self.showSenkoUpdate(run: VideoSenkoRun.next(run, from: .init(previous), to: .init(self.snapshot)))
                }
            } else { self.projects = try await self.worker.list() }
        }
    }
    func create(_ name: String, preset: String, fps: Int64) { resetPreview(); resetTimelineView(); perform { self.snapshot = try await self.worker.create(name: name, preset: preset, fps: fps); self.open = true; try await self.update() } }
    func delete(_ project: VideoProject) { perform { try await self.worker.delete(project); self.projects = try await self.worker.list() } }
    func open(_ project: VideoProject) { resetPreview(); resetTimelineView(); perform { self.snapshot = try await self.worker.open(project); self.open = true; try await self.update() } }
    /// A document chat's tap that this editor's window claimed (VideosEditorDocuments → DeepLinkCoordinator → this
    /// screen's presenter): project `id` opens with Ask Senko's panel. Already showing it, the panel opens now; another
    /// project open, that one closes first (Done's way, Ask included) and `id` opens after; nothing open, it opens.
    func openFromChat(_ id: UUID) {
        chatRequest = id
        if open, projectID == id { resolveChatRequest() } else if open { close() } else { openProject(id) }
    }

    /// The open project's id is known: the chat's request for it opens the panel. Any other project opening (the person
    /// chose one) drops the request, so it never pops a panel or a project later.
    private func resolveChatRequest() {
        guard let id = chatRequest, let projectID else { return }
        chatRequest = nil
        if id == projectID { openAsk() }
    }

    /// Opens the library's project `id` (a document chat's tap); nothing when it is gone or a project is open, and then the
    /// chat's request is dropped. A busy editor (the list still loading) waits its turn.
    func openProject(_ id: UUID) {
        Task {
            for _ in 0..<500 where busy { try? await Task.sleep(for: .milliseconds(20)) }
            guard !open else { dropChatRequest(id); return }
            resetPreview(); resetTimelineView()
            let started = perform {
                self.projects = try await self.worker.list()
                guard let project = self.projects.first(where: { $0.id == id }) else { self.dropChatRequest(id); return }
                self.snapshot = try await self.worker.open(project); self.open = true; try await self.update()
            }
            if started == nil { dropChatRequest(id) }
            await started?.value
            // A failed open (the engine refused it) leaves nothing open: the request goes.
            if !open { dropChatRequest(id) }
        }
    }

    private func dropChatRequest(_ id: UUID) { if chatRequest == id { chatRequest = nil } }
    /// Sets the timeline's zoom, clamped to `VideoTimelineMath.zoomRange`, keeping frame `anchor` the same distance in
    /// points from the leading edge: in frames that distance scales by old / new. The leading frame never goes before 0.
    func setTimelineZoom(_ zoom: Double, keepingFrameAt anchor: Int64) {
        let range = VideoTimelineMath.zoomRange
        let next = min(range.upperBound, max(range.lowerBound, zoom))
        let leading = Double(anchor) - Double(anchor - timelineLeadingFrame) * timelineZoom / next
        timelineZoom = next
        let frame = max(0, Int64(leading.rounded()))
        if frame != timelineLeadingFrame { timelineLeadingFrame = frame }
    }
    /// The timeline's "+" moves to this track's end (or the sequence's end when no track is specified).
    /// Round up to the next frame so overwrite placement preserves the last clip. `then` (the tile opens Media) runs once
    /// the move has landed, so a quick pick never lands at the old playhead; a move that is refused (work running, a
    /// voice-over recording) or fails runs nothing. Android twin: `VideoTimelineModel.addMediaAtEnd(then)`.
    func addMediaAtEnd(track: Int64? = nil, then: @escaping @MainActor () -> Void = {}) {
        afterSettlingTitle { [weak self] in
            // The tile waits while work runs (the timeline is disabled then); nothing moves if work started meanwhile.
            guard let self, self.open, !self.busy, self.recordingSince == nil else { return }
            let lane = track.flatMap { id in self.tracks.first { $0["id"].int == id } }
            guard track == nil || (lane != nil && lane?["locked"].flag != true) else { return }
            let ticks = lane?["items"].array.map { $0["end"].int }.max() ?? 0
            let end = lane == nil ? max(0, self.snapshot["sequence"]["durationFrames"].int) : max(0, ticks / self.ticksPerFrame + (ticks % self.ticksPerFrame == 0 ? 0 : 1))
            let ready: @MainActor () -> Void = { self.mediaTrackID = track; then() }
            _ = self.stopPlayback()
            self.committedFrame = end
            let params: [String: VideoJSON] = ["frame": .integer(end)]
            if let calls = self.previewCalls { calls.run([(id: "playhead.set", params: params)]); ready(); return }
            self.perform(onSuccess: ready) { try await self.executeKeepingPreview("playhead.set", params); try await self.update() }
        }
    }
    /// A newly opened project's timeline fits the width from its start.
    private func resetTimelineView() { timelineZoom = 1; timelineLeadingFrame = 0 }
    /// The opened project's inspector tab (`VideoInspectorRules.initialTab`): Media for a project with no clips, unless a
    /// tab was chosen for it earlier in this session. Once per open (the first refresh after it); the tab it sets is not
    /// remembered as a choice.
    func applyInitialInspectorTab() {
        guard open, initialTabPending else { return }
        initialTabPending = false
        let hasClips = tracks.contains { !$0["items"].array.isEmpty }
        applyingInitialTab = true
        inspectorTab = VideoInspectorRules.initialTab(hasClips: hasClips, saved: projectID.flatMap { savedInspectorTabs[$0] })
        applyingInitialTab = false
    }
    /// Done: the open form closes with the project.
    func close() {
        // The clip menu's Ask Senko still on its way never opens over the next project.
        pendingAskOpen?.cancel()
        pendingAskOpen = nil
        // Ask Senko's message stops first (closing the panel's chat ends it `.stopped`): what it changed is squashed into
        // one saved step and the editor is let go, for a while (`askStopBound`). Past it, a host still holding the editor
        // (a tool call that outlives Stop) squashes what landed and lets go now (`abandonHold`). The release may send a
        // playhead the person moved meanwhile: the close waits for it (a busy model closes nothing).
        if askHost != nil || askHolding {
            guard !closingAsk else { return }
            closingAsk = true
            Task {
                if !(await self.stopAsk(bound: self.askStopBound)) { await self.askHost?.abandonHold() }
                self.dropAsk()
                for _ in 0..<500 where self.busy { try? await Task.sleep(for: .milliseconds(20)) }
                self.closingAsk = false
                self.close()
            }
            return
        }
        dropAsk()
        // A title being typed keeps its text: it is sent, then the project closes.
        // So does a Title panel change still waiting (a color pick), and a number still being typed in a tool.
        let typed = Self.writesAtOnce.contains(where: drafts.isTyping)
        if typed { closeForms() }
        if typed || titleEditing != nil || titlePendingWrite != nil, settleTitle() { selectedCommand = nil; afterTitleCommands { [weak self] in self?.close() }; return }
        closeForms(); discardRecording(); endSampling(); resetPreview(); _ = stopPlayback(); pendingPlayhead = nil; previewKey = nil; readyRanges = []; dismissSenkoUpdate(); saveFailed = false; perform { try await self.worker.close(); self.open = false; self.projects = try await self.worker.list() } }
    /// Close as the shell's ✕ and "Open in new window" ask for it: after the work running now, but not after Ask Senko's,
    /// which `close()` stops. False: the project is still open, and `error` says why, or there is a file to share first (the
    /// person asked for it, and it is the open project's).
    @discardableResult func leave() async -> Bool {
        guard open, !leaving, recordingSince == nil else { return false }
        leaving = true
        defer { leaving = false }
        if !askHolding { await waitUntilIdle() }
        guard askHolding || !busy else { sayStillWorking(); return false }
        if sharing != nil, !stayedToShare {
            stayedToShare = true
            // A form's sheet would cover it.
            if formPlacement == .sheet { closeForms() }
            return false
        }
        let project = projectGeneration
        close()
        // Ask Senko's stop, a typed title and the close itself, each in its turn.
        let end = ContinuousClock.now + askStopBound + idleWaitBound
        while projectGeneration == project, closingAsk || busy || titleQueue != nil, ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(20))
        }
        if projectGeneration == project, error == nil { sayStillWorking() }
        return projectGeneration != project
    }
    /// Until the work running now, a rename waiting for it and the title commands on their way have landed; no longer than
    /// `idleWaitBound`.
    func waitUntilIdle() async {
        let end = ContinuousClock.now + idleWaitBound
        while busy || renameTask != nil || titleQueue != nil, ContinuousClock.now < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
    func sayStillWorking() { error = AppLocalized("Videos is still working. Try again in a moment.") }
    func setGPU(_ enabled: Bool) { perform {
        if enabled {
            let result = try await self.worker.host(["op": .string("gpu")])
            guard result["available"].flag else { throw VideoSession.Failure(message: AppLocalized("Accelerated rendering is unavailable on this device.")) }
        }
        self.useGPU = enabled; try await self.update()
    } }
    /// Platform (VideoToolbox) decoding for playback and export; sources reopen with the new choice.
    func setHardwareDecoding(_ enabled: Bool) { perform {
        self.hardwareDecoding = try await self.worker.host(["op": .string("hwDecoding"), "on": .bool(enabled)])["on"].flag
        try await self.update()
    } }
    func update() async throws {
        if open, projectID == nil {
            projectID = await worker.openProjectID()
            resolveChatRequest()
        }
        if open, initialTabPending { applyInitialInspectorTab() }
        commands = try await worker.commands()
        let settings = snapshot["sequence"]["settings"]["frame_rate"]
        let duration = 254_016_000_000 * max(1, settings["den"].int) / max(1, settings["num"].int)
        // The committed playhead: `frame` reads the playback clock while a preview plays.
        let still = snapshot["sequence"]["playhead"].int / max(1, duration)
        // While Ask Senko holds the editor, a playhead the person moved waits uncommitted: Ask's refresh keeps it shown, and
        // the still is rendered there, not at the engine's playhead.
        let shown = askHolding ? (pendingPlayhead ?? (scrubbing ? committedFrame : still)) : still
        frame = shown
        missingMedia = try await worker.host(["op": .string("offline")]).array
        hardwareDecoding = try await worker.host(["op": .string("hwDecoding")])["on"].flag
        // The still costs a full render: skip it when nothing it shows changed (the revision or
        // saved version, the playhead, the renderer and decoder, which media is offline).
        // Picture-neutral commands carry the key forward (`executeKeepingPreview`). An unknown
        // revision always renders; the version also tells one project from another.
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let offline = missingMedia.map { (try? encoder.encode($0)).map { String(decoding: $0, as: UTF8.self) } ?? "" }.sorted()
        let key = PreviewKey(revision: snapshot["revision"], version: snapshot["version"], frame: shown, gpu: useGPU, hardwareDecoding: hardwareDecoding, offline: offline)
        if key != previewKey || key.revision == .null || preview.isEmpty {
            preview = try await worker.preview(frame: shown, gpu: useGPU)
            previewKey = key
        }
        if !scrubbing { scrubImage = nil }
        if !snapshot["project"]["dirty"].flag { saveFailed = false }
        // Any other edit (the person's own, an undo, a rename) ends "Updated by Senko".
        if senkoUpdate, snapshot["revision"] != senkoRevision { dismissSenkoUpdate() }
        playback.clearFrame()
        await refreshReadyRanges()
        previewSnapshotChangedLater()
    }
    /// The engine's playback scale steps (`player::SCALE_STEPS`): frames are cached at one of these edges.
    static let scaleSteps = [640, 480, 360]
    /// The paused ready band: host op `readyRanges` for every step from the preview edge down to
    /// the edge the last playback reached (slow devices lower it mid-run), merged. A failure only
    /// hides the band. Skipped while playback runs: the band shows the live range then, and each
    /// scan holds the frame cache's lock the display link reads frames under. The stop's playhead
    /// commit refreshes it.
    func refreshReadyRanges() async {
        guard !playback.isActive else { return }
        var found: [ClosedRange<Int64>] = []
        for edge in Self.scaleSteps where edge <= VideoPlayback.previewEdge && edge >= min(playback.maxEdge, VideoPlayback.previewEdge) {
            let reply = try? await worker.host(["op": .string("readyRanges"), "maxEdge": .integer(Int64(edge))])
            found += (reply?["ranges"].array ?? []).compactMap { pair in
                let bounds = pair.array
                guard bounds.count == 2, bounds[0].int <= bounds[1].int else { return nil }
                return bounds[0].int...bounds[1].int
            }
        }
        let ranges = Self.merge(found)
        if ranges != readyRanges { readyRanges = ranges }
    }
    /// Sorted, with overlapping or touching ranges joined.
    static func merge(_ ranges: [ClosedRange<Int64>]) -> [ClosedRange<Int64>] {
        var merged: [ClosedRange<Int64>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound + 1 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        return merged
    }
    /// Ruler drag: shows a small frame at `frame`, latest wins (one render in flight, the newest
    /// request runs next). Playback stops without committing; `endScrub(at:)` commits the playhead,
    /// on release or when the gesture is cancelled.
    func scrub(to frame: Int64) {
        // While Ask Senko holds the editor the ruler still scrubs (previews are reads); the release's commit waits.
        guard open, !busy || askHolding, recordingSince == nil else { return }
        // The playhead moves away from the title being typed: its session ends first.
        if titleEditing != nil { endTitleEditing(); return }
        _ = stopPlayback()
        scrubbing = true
        committedFrame = frame
        guard scrubTask == nil else { scrubWanted = frame; return }
        // The first touch renders at once; moves during that render keep only the newest frame.
        scrubTask = Task {
            var next: Int64? = frame
            while let wanted = next {
                let data = try? await self.worker.preview(frame: wanted, gpu: self.useGPU, size: Self.scrubEdge)
                if self.scrubbing, let data, let image = UIImage(data: data) { self.scrubImage = image }
                next = self.scrubWanted; self.scrubWanted = nil
            }
            self.scrubTask = nil
        }
    }
    /// The drag ended (released or cancelled): no more small frames, and the playhead commits at
    /// `frame`. The small frame stays until `update()` lands the full still. Only the first call
    /// after a scrub acts, so a release and a cancellation for the same drag commit once.
    func endScrub(at frame: Int64) {
        guard scrubbing else { return }
        scrubbing = false; scrubWanted = nil
        commitPlayhead(frame)
    }
    /// Safety net for a drag that never reported its end: drop the scrub state and small frame.
    private func abandonScrub() {
        guard scrubbing || scrubImage != nil else { return }
        scrubbing = false; scrubWanted = nil; scrubImage = nil
    }
    /// Selecting is picture-neutral and never interrupts a preview that is preparing or playing.
    private static let keepsPlaying: Set<String> = ["timeline.select", "project.select"]
    /// Runs `id` and refreshes. The returned task ends when the work does (nil when it did not start). Controls use
    /// `runEdit`, which writes a title being typed first.
    @discardableResult
    func run(_ id: String, _ params: [String: VideoJSON] = [:], onSuccess: (@MainActor () -> Void)? = nil) -> Task<Void, Never>? {
        abandonScrub()
        if Self.keepsPlaying.contains(id), playback.isActive {
            return perform(stopsPlayback: false, edits: VideosChrome.commandEdits(id), onSuccess: onSuccess) { try await self.executeKeepingPreview(id, params); try await self.update() }
        }
        // Any other edit stops playback first; the playhead lands where playback was.
        let playbackFrame = stopPlayback()
        if busy, let playbackFrame { pendingPlayhead = playbackFrame }
        return perform(edits: VideosChrome.commandEdits(id), onSuccess: onSuccess) {
            if let playbackFrame, id != "playhead.set" { try await self.executeKeepingPreview("playhead.set", ["frame": .integer(playbackFrame)]) }
            try await self.executeKeepingPreview(id, params); try await self.update()
        }
    }
    /// Runs several commands as one piece of work, then refreshes once. Each command is its own undo step, as the engine
    /// records them (an effect's Apply is one step instead: `runBatch`).
    @discardableResult
    func runAll(_ steps: [(id: String, params: [String: VideoJSON])], onSuccess: (@MainActor () -> Void)? = nil) -> Task<Void, Never>? {
        guard !steps.isEmpty else { onSuccess?(); return nil }
        abandonScrub()
        let playbackFrame = stopPlayback()
        if busy, let playbackFrame { pendingPlayhead = playbackFrame }
        return perform(edits: true, onSuccess: onSuccess) {
            if let playbackFrame { try await self.executeKeepingPreview("playhead.set", ["frame": .integer(playbackFrame)]) }
            do {
                for step in steps { try await self.executeKeepingPreview(step.id, step.params) }
            } catch {
                // A step failed after earlier ones landed: refresh, so the preview, the commands and the sequence show
                // what the engine now holds; the form stays open with its values and Apply runs the steps again.
                try? await self.update()
                throw error
            }
            try await self.update()
        }
    }
    /// Effect controls' Apply (V5 Task 9): `values` (the changed parameters of the selected clip's effect at `index`)
    /// as one all-or-nothing `batch`, one History step "Edit <effect>" (the engine's English name, which History shows
    /// translated through history-labels.json's "Edit " pattern; adding the effect is "Apply <effect>"), so one Undo takes them all back. Colors go as "#rrggbb";
    /// animatable ones become keyframes at the playhead when `keyframe`. Nothing changed: nothing is sent and `onSuccess`
    /// runs. A failure applies nothing, shows the error and leaves the form open, and so does a value the effect has no
    /// parameter for (the effect that had it went). The task is nil when nothing started
    /// at once (no change, or a title being typed lands first).
    /// One command per parameter: the batch takes at most 100 (`VideosAsk.batchCap`), far more than any effect has.
    @discardableResult
    func applyEffectParams(_ values: [String: VideoJSON], effect index: Int, keyframe: Bool,
                           onSuccess: (@MainActor () -> Void)? = nil) -> Task<Void, Never>? {
        let instances = selectedClip["effects"].array
        let effect = instances.indices.contains(index) ? instances[index]["effect"].text : ""
        let definition = effectDefinition(effect)
        let time = snapshot["sequence"]["playhead"] == .null ? VideoJSON.integer(0) : snapshot["sequence"]["playhead"]
        let steps = definition["paramInfo"].array.compactMap { info -> (id: String, params: [String: VideoJSON])? in
            let param = info["id"].text
            guard var value = values[param] else { return nil }
            // Colors go as "#rrggbb" (the engine's documented form).
            if info["type"].text == "color" { value = .string(VideoColor.hex(VideoColor.color(rgba: value.array))) }
            return (id: "effects.setParam", params: ["clip": selectedClip["clip"], "effect": .integer(Int64(index)), "param": .string(param), "value": value,
                                                     "keyframe": .bool(keyframe && info["animatable"].flag), "time": time])
        }
        guard steps.count == values.count else {
            error = AppLocalized("That did not work. Try again.")
            return nil
        }
        guard !steps.isEmpty else { onSuccess?(); return nil }
        let name = definition["name"].text
        // "Edit <effect>", as FilmCraft labels one setParam; "Apply <effect>" is adding the effect (effects.apply).
        let label = "Edit " + (name.isEmpty ? effect : name) // l10n-ok: an engine History label; History translates it
        var started: Task<Void, Never>?
        afterSettlingTitle { [weak self] in
            guard let self else { return }
            if let calls = self.previewCalls { calls.run(steps); onSuccess?(); return }
            started = self.runBatch(steps, label: label, onSuccess: onSuccess)
        }
        return started
    }
    /// Deletes the selected clips and closes the gap they leave on their own tracks, as one History step
    /// (`rippleDeleteSteps`); when those tracks cannot close up cleanly, the engine's own ripple delete runs instead.
    func rippleDelete() {
        let removed = snapshot["sequence"]["selection"].array.map(\.int)
        guard !removed.isEmpty else { return }
        guard let steps = VideosModel.rippleDeleteSteps(removing: removed, sequence: snapshot["sequence"]) else { return runEdit("edit.rippleDelete") }
        afterSettlingTitle { [weak self] in
            guard let self else { return }
            if let calls = self.previewCalls { calls.run(steps); return }
            self.runBatch(steps, label: "Ripple Delete") // l10n-ok: an engine History label; History translates it
        }
    }
    /// Runs `steps` as one all-or-nothing `batch` host op (action 17): one History step named `label`, one revision and one
    /// save, then refreshes once. A failure leaves the project as it was (nothing half-applied) and shows the error.
    @discardableResult
    func runBatch(_ steps: [(id: String, params: [String: VideoJSON])], label: String, onSuccess: (@MainActor () -> Void)? = nil) -> Task<Void, Never>? {
        guard !steps.isEmpty else { onSuccess?(); return nil }
        abandonScrub()
        let playbackFrame = stopPlayback()
        if busy, let playbackFrame { pendingPlayhead = playbackFrame }
        return perform(edits: true, onSuccess: onSuccess) {
            if let playbackFrame { try await self.executeKeepingPreview("playhead.set", ["frame": .integer(playbackFrame)]) }
            let revision = self.snapshot["revision"]
            self.snapshot = try await self.worker.batch(steps.map { VideoCommandStep(id: $0.id, params: $0.params) }, label: label)
            self.noteOwnRevision(before: revision, after: self.snapshot["revision"])
            try await self.update()
        }
    }
    /// Every edit a control makes (the tool strip's and the Clip panel's Split and Delete, Place, a form's Apply, the
    /// nudges) goes through here: a title being typed, or a Title panel change still waiting, is written first, then `id`
    /// runs. So a Split right after typing cuts a clip that already holds the new text.
    func runEdit(_ id: String, _ params: [String: VideoJSON] = [:], onSuccess: (@MainActor () -> Void)? = nil) {
        afterSettlingTitle { [weak self] in
            guard let self else { return }
            if let calls = self.previewCalls { calls.run([(id: id, params: params)]); onSuccess?(); return }
            self.run(id, params, onSuccess: onSuccess)
        }
    }
    /// `runAll` after the title work settles, as `runEdit`.
    func runAllEdits(_ steps: [(id: String, params: [String: VideoJSON])], onSuccess: (@MainActor () -> Void)? = nil) {
        afterSettlingTitle { [weak self] in
            guard let self else { return }
            if let calls = self.previewCalls { calls.run(steps); onSuccess?(); return }
            self.runAll(steps, onSuccess: onSuccess)
        }
    }
    /// The color row whose eyedropper is armed: the monitor's next tap picks the paused preview's color there.
    private(set) var samplingID: String?
    @ObservationIgnored private var samplingPick: ((UIColor) -> Void)?
    /// Arms the eyedropper for row `id`; playback pauses so the monitor shows the still that is sampled.
    func beginSampling(_ id: String, pick: @escaping (UIColor) -> Void) {
        pausePlayback(); abandonScrub()
        samplingID = id; samplingPick = pick
    }
    func endSampling() { samplingID = nil; samplingPick = nil }
    /// The eyedropper's tap at `point` on a monitor `size` big: picks the paused preview's color there and disarms.
    /// A tap on the black surround picks nothing and keeps the eyedropper armed.
    @discardableResult func sample(at point: CGPoint, in size: CGSize) -> Bool {
        guard samplingID != nil, let image = previewImage, let color = VideosChrome.sampleColor(image, at: point, in: size) else { return false }
        samplingPick?(color)
        endSampling()
        return true
    }
    /// The title font families the renderer has (host op `fonts`: `[{family, styles}]`), read once per open project.
    func titleFonts() async -> [VideoJSON] {
        if let cached = fontCache, cached.generation == projectGeneration { return cached.fonts }
        let generation = projectGeneration
        let fonts = (try? await worker.host(["op": .string("fonts")]).array) ?? []
        if !fonts.isEmpty, generation == projectGeneration { fontCache = (generation, fonts) }
        return fonts
    }
    @ObservationIgnored private var fontCache: (generation: Int, fonts: [VideoJSON])?
    @discardableResult
    private func transfer(_ label: String, edits: Bool = false, action: @escaping @MainActor (VideoTransfer) async throws -> Void) -> Task<Void, Never>? {
        perform(edits: edits) {
            let transfer = try VideoTransfer()
            self.activeTransfer = transfer; self.transferLabel = label; self.cancellingTransfer = false
            let poll = Task { @MainActor in
                while !Task.isCancelled {
                    if !self.manualTransferProgress { self.transferProgress = self.photoProgress.map { $0.totalUnitCount > 0 ? $0.fractionCompleted : 0 } ?? transfer.fraction }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
            defer { poll.cancel(); self.activeTransfer = nil; self.transferLabel = nil; self.transferProgress = nil; self.photoProgress = nil; self.cancellingTransfer = false; self.manualTransferProgress = false }
            do { try await action(transfer) }
            catch { if self.cancellingTransfer { throw CancellationError() }; throw error }
        }
    }
    func cancelTransfer() { cancellingTransfer = true; activeTransfer?.cancel(); photoProgress?.cancel(); speech.cancel(); Task { try? await worker.cancel() } }
    func startRecording() { perform {
        guard self.open else { throw VideoSession.Failure(message: AppLocalized("Open a video project first.")) }
        self.recordingFrame = self.frame
        self.recordingTrackID = self.mediaTrackID
        self.snapshot = try await self.worker.execute("playhead.set", ["frame": .integer(self.recordingFrame)])
        try await self.capture.start(); self.recordingSince = Date()
    } }
    func stopRecording() {
        guard let file = capture.stop() else { return }; recordingSince = nil
        transfer(AppLocalized("Saving voice-over"), edits: true) { transfer in
            defer { try? FileManager.default.removeItem(at: file) }
            self.snapshot = try await self.worker.importMedia(file, transfer: transfer)
            if let item = self.snapshot["output"]["items"].array.first {
                self.snapshot = try await self.worker.execute("timeline.place", self.mediaPlacement(item: item, at: self.recordingFrame, track: self.recordingTrackID))
            }
            try await self.update()
        }
    }
    func discardRecording() { capture.discard(); recordingSince = nil }
    func transcribeSelected(language: String, captions: Bool) {
        let item = selectedClip["item"]
        guard item != .null else { error = AppLocalized("Select a clip with audio first."); return }
        transfer(AppLocalized("Transcribing on device"), edits: true) { transfer in
            let source = try await self.worker.host(["op": .string("mediaFile"), "item": item])
            guard source["audio"].flag else { throw VideoSession.Failure(message: AppLocalized("This clip has no audio.")) }
            let total = source["duration"].double / 254_016_000_000
            guard total.isFinite, total > 0, total <= 3600 else { throw VideoSession.Failure(message: AppLocalized("Transcription is limited to an hour per source.")) }
            let expected = self.snapshot["revision"]
            var words: [VideoJSON] = []
            self.manualTransferProgress = true; self.transferProgress = 0
            var start = 0.0
            while start < total {
                try transfer.check()
                let duration = min(30, total - start)
                let file = try await self.worker.speechFile(item: item, start: Int64(start * 16000), frames: max(1, Int64(duration * 16000)), expected: expected, transfer: transfer)
                do { words += try await self.speech.transcribe(file, locale: Locale(identifier: language), offset: start) }
                catch { try? FileManager.default.removeItem(at: file); throw error }
                try? FileManager.default.removeItem(at: file)
                start += duration
                self.transferProgress = start / total
            }
            try transfer.check()
            guard !words.isEmpty else { throw VideoSession.Failure(message: AppLocalized("No speech was recognized.")) }
            self.snapshot = try await self.worker.execute("transcript.set", ["item": item, "transcript": .object(["language": .string(language), "source": .string("system-on-device"), "speakers": .array([.object(["name": .string(AppLocalized("Speaker 1"))])]), "words": .array(words)])])
            if captions { self.snapshot = try await self.worker.execute("transcript.createCaptions", [:]) }
            self.transcript = try await self.worker.execute("transcript.inspect", [:])["output"]
            try await self.update()
        }
    }
    func importMedia(_ url: URL, relink: Int64? = nil, force: Bool = false, interchange: Bool = false) { transfer(relink == nil ? AppLocalized("Importing media") : AppLocalized("Relinking media"), edits: true) { transfer in self.snapshot = try await self.worker.importMedia(url, transfer: transfer, relink: relink, force: force, interchange: interchange); if interchange { self.conversionNotes = self.snapshot["output"]["report"].array.map(\.text) } else if relink == nil { try await self.placeImported() } else { self.filmstrips.removeAll() }; try await self.update() } }
    /// A video another app shared ("Open in Senko"): a new project named after it, in the clip's own shape, with the
    /// clip on its timeline. A project that is open closes first, saved, as New Video closes it. A busy editor (the
    /// list loading as Videos comes up, an export under way, a recording) keeps the video until it is free, however
    /// long that takes; the wait ends with the editor.
    func createFromShared(_ url: URL) {
        sharedRequests += 1
        Task { [weak self] in
            while let model = self, model.busy || model.recordingSince != nil { try? await Task.sleep(for: .milliseconds(50)) }
            guard let self else { return ShareOpenRouter.discard(url) }
            defer { sharedRequests -= 1 }
            resetPreview(); resetTimelineView()
            await transfer(AppLocalized("Importing media"), edits: true) { transfer in
                // The engine imports a copy; the shared one goes whether or not that worked.
                defer { ShareOpenRouter.discard(url) }
                let preset = await Self.preset(forVideoAt: url)
                self.snapshot = try await self.worker.create(name: url.deletingPathExtension().lastPathComponent, preset: preset, fps: 30)
                self.open = true
                self.snapshot = try await self.worker.importMedia(url, transfer: transfer)
                try await self.placeImported()
                try await self.update()
            }?.value
        }
    }
    /// The New Video format nearest the clip's picture, as it is shown (a phone's upright clip is stored on its side).
    nonisolated static func preset(forVideoAt url: URL) async -> String {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return "landscape" }
        return preset(for: size.applying(transform))
    }
    nonisolated static func preset(for shown: CGSize) -> String {
        let width = abs(shown.width), height = abs(shown.height)
        guard width > 0, height > 0 else { return "landscape" }
        let ratio = width / height
        return ratio > 1.15 ? "landscape" : ratio < 0.87 ? "portrait" : "square"
    }
    /// A plain import goes onto the timeline at the playhead: the Media panel closed for the picker, so
    /// media that only reached Project media looked like it was never added.
    private func placeImported() async throws {
        guard let item = snapshot["output"]["items"].array.first else { return }
        snapshot = try await worker.execute("timeline.place", mediaPlacement(item: item))
    }
    /// Imports and existing project media use the same destination and stream flags. A placement overwrites what it
    /// lands on, so sound goes to an audio lane that is free there unless the lane was named: music or a voice-over
    /// under a clip never replaces the clip's own sound, and a clip's sound never replaces the music under it.
    func mediaPlacement(item: VideoJSON, at frame: Int64? = nil, track: Int64? = nil) -> [String: VideoJSON] {
        let source = media.first { $0["item"] == item }
        let soundOnly = source?["type"].text == "Audio" // l10n-ok: engine media type
        let requested = track ?? mediaTrackID
        let chosen = tracks.first { $0["id"].int == requested }
        let audio = snapshot["sequence"]["audio"].array
        let audioLane = chosen.map { lane in audio.contains { $0["id"] == lane["id"] } } ?? false
        let at = frame ?? self.frame
        let free = VideosModel.freeAudioLane(audio, from: at.multipliedReportingOverflow(by: ticksPerFrame).partialValue, length: source?["duration"].int ?? 0)
        var params: [String: VideoJSON] = ["item": item, "frame": .integer(at)]
        if soundOnly || audioLane {
            if audioLane, let chosen { params["track"] = chosen["id"] }
            else if let free { params["track"] = free["id"] }
            else { params["audioTrack"] = .string("new") }
            params["video"] = .bool(false); params["audio"] = .bool(true)
        } else {
            if let chosen { params["track"] = chosen["id"] }
            // With every lane taken, the engine's own choice stands (an item without sound can't ask for a new lane).
            if let free { params["audioTrack"] = free["id"] }
        }
        return params
    }
    /// The first unlocked audio lane with nothing where a sound `length` ticks long would lie from `start` (ticks). A
    /// length of 0 is unknown: then the lane must be free from `start` on.
    static func freeAudioLane(_ lanes: [VideoJSON], from start: Int64, length: Int64) -> VideoJSON? {
        let end = start.addingReportingOverflow(length)
        let until = length > 0 && !end.overflow ? end.partialValue : Int64.max
        return lanes.first { lane in
            !lane["locked"].flag && !lane["items"].array.contains { $0["start"].int < until && $0["end"].int > start }
        }
    }
    func placeMedia(_ item: VideoJSON) { runEdit("timeline.place", mediaPlacement(item: item)) }
    func importProject(_ url: URL) { transfer(AppLocalized("Importing project")) { transfer in self.snapshot = try await self.worker.importProject(url, transfer: transfer); self.open = true; try await self.update() } }
    func shareProject() { transfer(AppLocalized("Packaging project")) { transfer in self.sharing = try await self.worker.package(transfer: transfer) } }
    func exportInterchange(_ format: String) { perform {
        let reply = try await self.worker.host(["op": .string("interchangeExport"), "format": .string(format)])
        self.conversionNotes = reply["report"].array.map(\.text)
        self.sharing = URL(fileURLWithPath: reply["path"].text)
    } }
    func readScopes() { perform(stopsPlayback: false) { self.scopes = try await self.worker.host(["op": .string("scopes")]) } }
    func editKeyframe(base: [String: VideoJSON], time: Int64, frame: Int64?, value: VideoJSON, interpolation: String) { perform(edits: true) {
        guard let frame, frame >= 0 else { throw VideoSession.Failure(message: AppLocalized("Enter a nonnegative source frame.")) }
        let destination = frame.multipliedReportingOverflow(by: self.ticksPerFrame)
        guard !destination.overflow else { throw VideoSession.Failure(message: AppLocalized("Source frame is too large.")) }
        var params = base; params["mediaTime"] = .integer(time); params["value"] = value
        params["op"] = .string("keyframeEdit"); params["interpolation"] = .string(interpolation); params["to"] = .integer(destination.partialValue)
        self.snapshot = try await self.worker.host(params)
        try await self.update()
    } }
    func readMulticam() { perform(stopsPlayback: false) { self.multicam = try await self.worker.host(["op": .string("multicam")]) } }
    func createMulticam(items: [VideoJSON], method: String, audio: String) { perform(edits: true) {
        _ = try await self.worker.execute("project.select", ["items": .array(items)])
        self.snapshot = try await self.worker.execute("clip.createMulticam", ["items": .array(items), "method": .string(method), "audio": .string(audio), "name": .string(AppLocalized("Multi-camera"))])
        let sequence = self.snapshot["output"]["sequence"]
        self.snapshot = try await self.worker.execute("timeline.place", ["item": sequence, "frame": .integer(self.frame)])
        try await self.update()
        self.multicam = try await self.worker.host(["op": .string("multicam")])
    } }
    func trackMask(_ params: [String: VideoJSON]) { perform(edits: true) {
        self.snapshot = try await self.worker.execute("masks.track", params)
        let id = self.snapshot["output"]["job"]
        self.progress = 0
        defer { self.progress = nil }
        while true {
            try await Task.sleep(for: .milliseconds(150))
            let jobs = try await self.worker.jobs().array
            guard let job = jobs.first(where: { $0["id"] == id }) else { throw VideoSession.Failure(message: AppLocalized("Tracking did not start.")) }
            self.progress = job["progress"].double
            if job["finished"].flag {
                self.snapshot = try await self.worker.inspect()
                try await self.update()
                if !job["result"]["error"].text.isEmpty { throw VideoSession.Failure(message: job["result"]["error"].text) }
                return
            }
        }
    } }
    /// `bins`: how many peaks (the adapter's default when nil).
    func waveform(clip: VideoJSON, start: Int64, duration: Int64, bins: Int? = nil) async throws -> [Double] {
        var params: [String: VideoJSON] = ["op": .string("clipWaveform"), "clip": clip, "start": .integer(start), "duration": .integer(duration)]
        if let bins { params["bins"] = .integer(Int64(bins)) }
        return try await worker.host(params)["peaks"].array.map(\.double)
    }
    /// A clip's filmstrip tiles (host op `clipFrames`): `count` (1…24) source pictures evenly over `duration` ticks of the
    /// sequence from `start`, `height` pixels tall, in sequence order, decoded off the main actor. Empty when the clip has
    /// no picture, its media can't be read, or a tile doesn't decode.
    func frames(clip: VideoJSON, start: Int64, duration: Int64, count: Int, height: Int) async throws -> [UIImage] {
        let output = try await worker.host(["op": .string("clipFrames"), "clip": clip, "start": .integer(start), "duration": .integer(duration),
                                            "count": .integer(Int64(count)), "height": .integer(Int64(height))])
        let encoded = output["frames"].array.map { $0["jpeg"].text }
        return await Task.detached(priority: .utility) { Self.decodeFrames(encoded) }.value
    }
    nonisolated static func decodeFrames(_ encoded: [String]) -> [UIImage] {
        var images: [UIImage] = []
        for text in encoded {
            guard let data = Data(base64Encoded: text), let image = UIImage(data: data) else { return [] }
            images.append(image.preparingForDisplay() ?? image)
        }
        return images
    }
    func importPhoto(_ item: PhotosPickerItem) {
        transfer(AppLocalized("Downloading from Photos"), edits: true) { transfer in
            let picked: VideoPickerFile? = try await withCheckedThrowingContinuation { continuation in
                self.photoProgress = item.loadTransferable(type: VideoPickerFile.self) { result in continuation.resume(with: result) }
            }
            guard let picked else { throw VideoSession.Failure(message: AppLocalized("This media could not be downloaded from Photos. Try choosing it from Files.")) }
            defer { try? FileManager.default.removeItem(at: picked.directory) }
            self.photoProgress = nil
            try transfer.check()
            self.transferLabel = AppLocalized("Importing media")
            self.snapshot = try await self.worker.importMedia(picked.file, transfer: transfer)
            try await self.placeImported()
            try await self.update()
        }
    }
    func export(_ format: String) {
        perform {
            let url = try await self.worker.export(format: format, gpu: self.useGPU)
            self.progress = 0
            defer { self.progress = nil }
            while true {
                try await Task.sleep(for: .milliseconds(150))
                let jobs = try await self.worker.jobs().array
                guard let job = jobs.last else { throw VideoSession.Failure(message: AppLocalized("Export did not start.")) }
                self.progress = job["progress"].double
                if job["finished"].flag {
                    if !job["result"]["error"].text.isEmpty { throw VideoSession.Failure(message: job["result"]["error"].text) }
                    self.sharing = url
                    return
                }
            }
        }
    }
    func cancelExport() { Task { do { try await worker.cancel() } catch { self.error = error.localizedDescription } } }
}

// MARK: - Editor chrome (V2): title row, rename, Share, "Updated by Senko"
extension VideosModel {
    /// The open project's name, as it is in the project.
    var projectTitle: String { snapshot["project"]["name"].text }
    /// The name to show: the new one at once, while its rename waits (for a voice-over, or other work) and runs.
    var shownTitle: String {
        let title = pendingRename ?? projectTitle
        return title.isEmpty ? AppLocalized("Untitled Video") : title
    }

    /// Renames the open project (host op `rename`, an undoable edit). Blank names keep the title; long ones are cut to
    /// 80 characters (`VideosChrome.validTitle`, never inside an emoji); the same name makes no call. Picture-neutral:
    /// playback keeps going and the still is not re-rendered. Queued while the model is busy: only the latest name is
    /// kept, a rename meant for one project never lands on another, and cancelling the caller never spins (as Android).
    func rename(_ title: String) async {
        guard let name = VideosChrome.validTitle(title), open, case let target = projectGeneration else { return }
        pendingRename = name
        // One queue: a rename already waiting takes the new name; this caller waits for it.
        if let running = renameTask { await running.value; return }
        let task = Task { @MainActor in
            defer { self.renameTask = nil }
            while let wanted = self.pendingRename {
                while self.open, self.projectGeneration == target, self.busy || self.recordingSince != nil {
                    if Task.isCancelled { self.pendingRename = nil; return }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard self.open, self.projectGeneration == target, !Task.isCancelled, wanted != self.projectTitle else {
                    if self.pendingRename == wanted { self.pendingRename = nil }
                    continue
                }
                guard let work = self.perform(stopsPlayback: false, edits: true, {
                    let revision = self.snapshot["revision"], version = self.snapshot["version"]
                    self.snapshot = try await self.worker.rename(wanted)
                    if let key = self.previewKey, key.revision == revision, key.version == version {
                        self.previewKey = PreviewKey(revision: self.snapshot["revision"], version: self.snapshot["version"], frame: key.frame, gpu: key.gpu, hardwareDecoding: key.hardwareDecoding, offline: key.offline)
                    }
                    try await self.update()
                }) else { continue }
                await work.value
                if self.pendingRename == wanted { self.pendingRename = nil }
            }
        }
        renameTask = task
        await task.value
    }

    /// The project's size on disk for Info: nil until it has been read, then the last one while a changed project is read
    /// again. Its folder is listed off the main thread, once per revision, and only when Info asks.
    func projectSize() -> Int64? {
        guard let id = projectID else { return nil }
        let revision = snapshot["revision"], generation = projectGeneration
        if folderSizeRevision != revision, folderSizeReading != generation {
            folderSizeRevision = revision
            folderSizeReading = generation
            Task {
                let size = await Task.detached { (try? VideosWorker.directory()).map { VideosWorker.size(of: $0.appendingPathComponent(id.uuidString)) } }.value
                guard projectGeneration == generation else { return }
                folderSizeReading = nil
                folderSize = size
            }
        }
        return folderSize
    }

    /// The title row's save state: the engine saves after every edit, so it is saved unless work that changes the project
    /// is running (not a playhead move or a selection), the project is dirty, or the last edit failed to save.
    var saveState: (busy: Bool, saved: Bool, failed: Bool) {
        (busy: editing, saved: !snapshot["project"]["dirty"].flag, failed: saveFailed)
    }

    /// The Share menu's entries, in order.
    var shareFormats: [VideoShareFormat] { VideoShareFormat.allCases }
    /// Share is unavailable while anything runs (an edit, an export, a transfer) or a voice-over records.
    var canShare: Bool { open && !busy && progress == nil && transferLabel == nil && recordingSince == nil }
    /// Rendered formats need a picture or sound: an empty sequence offers only the project bundle.
    func isShareAvailable(_ format: VideoShareFormat) -> Bool {
        canShare && (!format.isVideo || snapshot["sequence"]["durationFrames"].int > 0)
    }
    /// Exports `format` (or packages the project with its media) and opens the share sheet with the file.
    func share(_ format: VideoShareFormat) {
        guard isShareAvailable(format) else { return }
        if format == .project { shareProject() } else { export(format.rawValue) }
    }

    /// Deletes the open project with its imported media and returns to the library.
    /// On failure the project stays open and the error shows.
    @discardableResult
    func deleteOpenProject() -> Task<Void, Never>? {
        discardRecording()
        return perform {
            try await self.worker.deleteOpen()
            self.pendingPlayhead = nil; self.previewKey = nil; self.readyRanges = []; self.dismissSenkoUpdate(); self.saveFailed = false
            self.resetPreview()
            self.open = false; self.snapshot = .null
            self.projects = try await self.worker.list()
        }
    }

    /// Copy: the open project as it is now, saved, with its media, as "‹title› copy". This one stays open.
    @discardableResult
    func duplicateProject() -> Task<Void, Never>? {
        let name = VideosChrome.copyTitle(projectTitle.isEmpty ? AppLocalized("Untitled Video") : projectTitle)
        return perform {
            self.snapshot = try await self.worker.duplicateOpen(name: name)
            try await self.update()
            SenkoPassingNote.show(String(format: AppLocalized("Saved a copy: %@"), name), systemImage: "plus.square.on.square")
        }
    }

    /// "Updated by Senko" for the project as it is now; `run`: the agent steps it reports (nil: its Undo is one step).
    func showSenkoUpdate(run: VideoSenkoRun? = nil) {
        senkoRevision = snapshot["revision"]
        senkoRun = run
        senkoUpdate = true
        senkoUpdateToken += 1
        let token = senkoUpdateToken
        let seconds = senkoBannerSeconds
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.senkoUpdateToken == token else { return }
            self.senkoUpdate = false
        }
    }
    func dismissSenkoUpdate() { senkoUpdate = false; senkoUpdateToken += 1; senkoRun = nil }
    /// The run an agent change now continues: the banner is up and the project is still at the agent's last revision
    /// (selection and playhead moves carry it); an own edit, an undo, a History jump or an Ask Senko step ended it.
    private var continuingSenkoRun: VideoSenkoRun? { senkoUpdate && snapshot["revision"] == senkoRevision ? senkoRun : nil }
    /// The banner's Undo: takes back the agent's change, only while it is still the latest (`senkoRevision`); otherwise the
    /// banner is already gone. A run of several agent steps with nothing of anyone else's between them goes back in one
    /// History jump to the row before it (`VideoSenkoRun.undo`); anything else is one Undo of the last step.
    func undoSenkoUpdate() {
        // A title being typed is the person's own edit, newer than the agent's: it is sent first, and the guard below
        // then leaves the agent's change alone.
        if titleEditing != nil || titlePendingWrite != nil, settleTitle() { afterTitleCommands { [weak self] in self?.undoSenkoUpdate() }; return }
        guard !formChangeWaits else { return }
        guard senkoUpdate, snapshot["revision"] == senkoRevision else { dismissSenkoUpdate(); return }
        let undo = senkoRun?.undo(at: .init(snapshot)) ?? .undoLast
        switch undo {
        case .jump(let index):
            // A refused jump (a voice-over recording, a clip action on its way) keeps the banner and its Undo.
            guard canJumpHistory(to: index) else { return }
            dismissSenkoUpdate(); jumpHistory(to: index)
        case .undoLast: dismissSenkoUpdate(); run("edit.undo")
        }
    }
}

/// "Updated by Senko"'s run (V5 Task 9): the agent steps the banner reports, so its Undo can take the whole run back in
/// one History jump. Counted with `history.serial` (one per push, never on undo, redo, a jump or the limit's trim), since
/// `past` stops growing once History holds `historyLimit` steps. Android twin: `VideoSenkoRun` in VideosModel.kt.
struct VideoSenkoRun: Equatable {
    /// FilmCraft keeps this many History steps in the apps; past it the oldest fall off the bottom.
    static let historyLimit = 50
    /// History's length, push counter and (when known) its step labels at one moment.
    struct History: Equatable {
        let past: Int
        let serial: Int64
        /// `past`'s labels, oldest first (nil: unknown, the row check is skipped).
        let labels: [String]?
        init(past: Int, serial: Int64) { self.past = past; self.serial = serial; labels = nil }
        init(labels: [String], serial: Int64) { past = labels.count; self.serial = serial; self.labels = labels }
        init(_ snapshot: VideoJSON) { self.init(labels: snapshot["history"]["past"].array.map(\.text), serial: snapshot["history"]["serial"].int) }
    }
    /// What the banner's Undo does: jump to History row `index`, or one `edit.undo` of the last step (as before V5).
    enum Undo: Equatable { case jump(Int), undoLast }

    /// `past.count` before the run's first agent step (`senkoFirstPast`), and the serial then.
    let firstPast: Int
    let startSerial: Int64
    /// The agent's pushes since (`senkoSteps`).
    private(set) var steps: Int
    /// Every History change in the run was a push the serial counted (no undo or jump by the agent in between).
    private(set) var clean: Bool

    /// The agent took History from `previous` to `latest`. `run` continues (the banner was still up at the agent's last
    /// revision); nil starts a new run at `previous`.
    static func next(_ run: VideoSenkoRun?, from previous: History, to latest: History) -> VideoSenkoRun {
        let pushes = Int(max(0, latest.serial - previous.serial))
        let consistent = latest.serial >= previous.serial && latest.past == min(historyLimit, previous.past + pushes)
            && keptRows(previous, latest, pushes: pushes)
        guard var run else { return VideoSenkoRun(firstPast: previous.past, startSerial: previous.serial, steps: pushes, clean: consistent) }
        run.steps += pushes
        run.clean = run.clean && consistent
        return run
    }

    /// The rows that were already on History are still there, below the new ones: with `trimmed` rows off the bottom (the
    /// cap), `latest`'s first `previous.past - trimmed` labels are `previous`'s last ones. An undo plus a push in one sync
    /// at the cap keeps the counts of a plain trim; the rows tell them apart (as far as labels can: an undone step that
    /// is put back under the same label, over rows that all share it, still looks the same).
    private static func keptRows(_ previous: History, _ latest: History, pushes: Int) -> Bool {
        guard let before = previous.labels, let after = latest.labels else { return true }
        let trimmed = max(0, before.count + pushes - after.count), kept = max(0, before.count - trimmed)
        guard kept <= after.count else { return false }
        return Array(after.prefix(kept)) == Array(before.suffix(kept))
    }

    /// The banner's Undo at History `now`: a jump to the row before the run when every step since it began is the run's
    /// and that row is still on History; one Undo otherwise (a single step, a step nobody counted, an undo inside the run,
    /// or a run longer than what History still holds).
    func undo(at now: History) -> Undo {
        guard clean, steps >= 2, now.serial == startSerial + Int64(steps),
              now.past == min(Self.historyLimit, firstPast + steps), now.past - steps >= 0 else { return .undoLast }
        return .jump(now.past - steps)
    }
}

// MARK: - History (V4): every step of this editor session, a tap jumps to one

extension VideosModel {
    /// The adapter's host op (action 17) that undoes or redoes to a History row in one revision and one save.
    static let historyJumpOp = "historyJump"

    /// History's rows: "Opened" (the project as this session opened it), the steps oldest first (the current one last),
    /// then the undone steps, next redo first (`snapshot.history`, FilmCraft's undo labels).
    var historyRows: [EditorHistoryRow] {
        let history = snapshot["history"]
        let effects = Dictionary(snapshot["effects"].array.map { ($0["id"].text, $0["name"].text) }, uniquingKeysWith: { first, _ in first })
        return EditorHistoryRow.rows(past: history["past"].array.map(\.text), redo: history["redo"].array.map(\.text),
                                     base: AppLocalized("Opened"), label: { VideoHistoryLabels.display($0, effects: effects) },
                                     senko: { VideoHistoryLabelTable.senko.contains($0) })
    }

    /// A jump waits: no project, work running, a voice-over recording, or a clip action's commands on their way.
    var historyLocked: Bool { !open || busy || askHolding || recordingSince != nil || clipActionPending }

    /// A row the jump can go to: in range, and not the current one (the engine refuses it; it would only cost a revision).
    private func canJumpHistory(to index: Int) -> Bool {
        let history = snapshot["history"], current = history["past"].array.count
        return !historyLocked && index >= 0 && index <= current + history["redo"].array.count && index != current
    }

    /// A History row's tap: the project as it was at row `index` (0 = as opened), one `historyJump` host op. Playback
    /// stops (the playhead stays where it reached), a preview gesture is dropped, and a title being typed is written
    /// first, as Undo does; the row is checked again once that lands (the typing's step clears the redo rows).
    func jumpHistory(to index: Int) {
        guard canJumpHistory(to: index) else { return }
        cancelPreviewGesture()
        abandonScrub()
        let playbackFrame = stopPlayback()
        afterSettlingTitle { [weak self] in
            guard let self else { return }
            guard self.canJumpHistory(to: index) else {
                if let playbackFrame { self.commitPlayhead(playbackFrame) }
                return
            }
            let params: [String: VideoJSON] = ["index": .integer(Int64(index))]
            if let calls = self.previewCalls { calls.run([(id: Self.historyJumpOp, params: params)]); return }
            self.perform(edits: true) {
                if let playbackFrame { try await self.executeKeepingPreview("playhead.set", ["frame": .integer(playbackFrame)]) }
                var op = params; op["op"] = .string(Self.historyJumpOp)
                self.snapshot = try await self.worker.host(op)
                try await self.update()
            }
        }
    }
}

// MARK: - Timeline (V3): trim, move and transitions, one command per gesture

/// A transition by the cut it sits on: its track and the clips it joins (one is nil at a lone clip edge).
struct VideoTransitionTarget: Hashable {
    let track: Int64
    let from: Int64?
    let to: Int64?
}

extension VideosModel {
    /// The Transition panel opens in the form host as this pseudo-command (it has no engine command of its own).
    static let transitionPanelCommand = VideoCommand(id: "videos.transition", label: "Transition", supported: true, enabled: true, reason: nil, fields: []) // l10n-ok: an id, never shown
    /// The longest transition the duration slider offers (frames), as Android.
    static let transitionMaxFrames: Int64 = 60
    var transitionPanelOpen: Bool { selectedCommand?.id == Self.transitionPanelCommand.id }

    /// A timeline command (trim, move, a transition change): a typing session ends first (its text is one step), then the
    /// command goes out once the model is free (a release is never dropped behind a refresh). One command, one undo step.
    func runTimeline(_ id: String, _ params: [String: VideoJSON], onSuccess: (@MainActor () -> Void)? = nil) {
        afterSettlingTitle { [weak self] in
            guard let self else { return }
            if let calls = self.previewCalls { calls.run([(id: id, params: params)]); onSuccess?(); return }
            Task { [weak self] in
                while let self, self.busy, self.open { try? await Task.sleep(for: .milliseconds(30)) }
                guard let self, self.open else { return }
                self.run(id, params, onSuccess: onSuccess)
            }
        }
    }

    /// `timeline.trim` by `delta` ticks (already clamped and snapped); ripple moves the later clips with the edge.
    func timelineTrim(clip: Int64, edge: VideoEdge, delta: Int64, ripple: Bool) {
        guard delta != 0 else { return }
        let command = trimCommand(clip: clip, edge: edge, delta: delta, ripple: ripple)
        runTimeline(command.id, command.params)
    }
    func trimCommand(clip: Int64, edge: VideoEdge, delta: Int64, ripple: Bool) -> (id: String, params: [String: VideoJSON]) {
        ("timeline.trim", ["clip": .integer(clip), "edge": .string(edge.rawValue), "mode": .string(ripple ? "ripple" : "regular"),
                           "delta": .integer(delta)])
    }

    /// `timeline.move` of one clip to `start` ticks on `track` (overwrite, as the hold-and-drag always did).
    func timelineMove(clip: Int64, track: VideoJSON, start: Int64) {
        let current = snapshotClip(clip)
        guard current == .null || current["start"].int != start || clipTrack(clip) != track else { return }
        runTimeline("timeline.move", ["moves": .array([.object(["clip": .integer(clip), "track": track, "time": .integer(max(0, start))])])])
    }

    /// The id of the track holding `clip` (.null when it is gone).
    func clipTrack(_ clip: Int64) -> VideoJSON {
        tracks.first { $0["items"].array.contains { $0["clip"].int == clip } }?["id"] ?? .null
    }

    // MARK: Transitions

    /// The "+" chip at a cut: the default transition on `clip`'s `edge`, then its panel opens.
    func applyTransition(clip: Int64, edge: VideoEdge) {
        runTimeline("sequence.applyVideoTransition", ["clip": .integer(clip), "edge": .string(edge.rawValue)]) { [weak self] in
            guard let self else { return }
            let track = self.clipTrack(clip)
            guard track != .null, let added = self.transitionAt(clip: clip, edge: edge) else { return }
            self.openTransitionPanel(Self.transitionTarget(added, track: track.int))
        }
    }

    /// The duration slider, on release: `sequence.setTransition {frames}` (one step).
    func setTransitionFrames(_ transition: Int64, frames: Int64) {
        writeSetting("sequence.setTransition", ["transition": .integer(transition), "frames": .integer(frames)])
    }

    /// A type tap. `sequence.setTransition` keeps the type (it edits settings, Reverse and the span), so the edge is
    /// re-applied with the new type and the transition's current length: FilmCraft replaces the one at that cut in the
    /// same step (`edit::add_transition`). The new one is centred on the cut, as an applied transition is. A length still being
    /// typed is written first, to the one it was typed for, and the new one takes it.
    func setTransitionType(_ target: VideoTransitionTarget, effect: String) {
        guard let shown = transition(target), shown["effect"].text != effect, let anchor = target.to ?? target.from else { return }
        let edge: VideoEdge = target.to != nil ? .in : .out
        drafts.endTyping(Self.transitionPanelCommand.id)
        afterSettlingTitle { [weak self] in
            guard let self, let current = self.transition(target) else { return }
            let frames = max(1, current["duration"].int / max(1, self.ticksPerFrame))
            self.runTimeline("sequence.applyVideoTransition", ["clip": .integer(anchor), "edge": .string(edge.rawValue), "effect": .string(effect),
                                                               "frames": .integer(frames), "reverse": .bool(current["reverse"].flag)])
        }
    }

    /// Remove (the panel's error-tinted button): `sequence.removeTransition` (one step); the panel closes.
    func removeTransition(_ transition: Int64) {
        if transitionPanelOpen { closeForm(Self.transitionPanelCommand.id) }
        transitionPanelTarget = nil
        runTimeline("sequence.removeTransition", ["transitions": .array([.integer(transition)])])
    }

    func openTransitionPanel(_ target: VideoTransitionTarget) {
        transitionPanelTarget = target
        selectedCommand = Self.transitionPanelCommand
    }

    static func transitionTarget(_ transition: VideoJSON, track: Int64) -> VideoTransitionTarget {
        VideoTransitionTarget(track: track, from: transition["from"] == .null ? nil : transition["from"].int,
                              to: transition["to"] == .null ? nil : transition["to"].int)
    }

    /// The transition at `target`'s cut, from the snapshot (nil once it is gone).
    func transition(_ target: VideoTransitionTarget) -> VideoJSON? {
        let track = snapshot["sequence"]["video"].array.first { $0["id"].int == target.track }
        return track?["transitions"].array.first {
            ($0["from"] == .null ? nil : $0["from"].int) == target.from && ($0["to"] == .null ? nil : $0["to"].int) == target.to
        }
    }

    /// The transition on `clip`'s `edge` (in: it leads into the clip; out: it leads out of it).
    func transitionAt(clip: Int64, edge: VideoEdge) -> VideoJSON? {
        for track in snapshot["sequence"]["video"].array {
            if let found = track["transitions"].array.first(where: { ($0[edge == .in ? "to" : "from"]).int == clip && $0[edge == .in ? "to" : "from"] != .null }) {
                return found
            }
        }
        return nil
    }

    /// The duration slider's top: `transitionMaxFrames`, or the shorter clip it joins.
    func transitionMaxFrames(_ target: VideoTransitionTarget) -> Int64 {
        let lengths = [target.from, target.to].compactMap { $0 }.map { snapshotClip($0)["durationFrames"].int }
        return min(Self.transitionMaxFrames, lengths.min() ?? Self.transitionMaxFrames)
    }
}

// MARK: - Ask Senko: the editor held for a message, the panel's entry points

extension VideosModel {
    /// Whether an Ask Senko request could take the editor now (`holdForAsk` would succeed).
    var askCanHold: Bool { open && !busy && !askHolding && recordingSince == nil && !clipActionPending }

    /// `owner` (Ask Senko's host) takes the editor: false while other work runs, a voice-over
    /// records or nothing is open. Only `owner` can step (`askStep`) and release it.
    func holdForAsk(_ owner: AnyObject) -> Bool {
        guard askCanHold else { return false }
        busy = true
        editing = true
        askHolding = true
        askHolder = ObjectIdentifier(owner)
        return true
    }

    /// `owner`'s hold is over (after its squash): edits go on, and a playhead commit or an outside change that waited goes
    /// out. Nothing when another owner holds the editor.
    func releaseAsk(_ owner: AnyObject) {
        guard askHolding, askHolder == ObjectIdentifier(owner) else { return }
        askHolding = false
        askHolder = nil
        finishWork()
    }

    /// An Ask Senko step changed the project: playback (a stale picture now) stops, as for another editor's change
    /// (`syncFromEngine`), and the frame it reached waits for the release.
    func parkPlaybackForAsk() {
        guard askHolding, let frame = stopPlayback() else { return }
        pendingPlayhead = max(0, min(frame, snapshot["sequence"]["durationFrames"].int - 1))
    }

    /// One Ask Senko engine call while Ask holds the editor. Errors go back to Ask, never to the editor's banner.
    func askStep<T>(_ owner: AnyObject, _ work: (VideosWorker) async throws -> T) async throws -> T {
        guard askHolding, askHolder == ObjectIdentifier(owner) else { throw VideoSession.Failure(message: "Videos is still working. Try again in a moment.") } // l10n-ok: said to the model
        return try await work(worker)
    }

    /// What Ask commits or drops before it marks History, as Undo does: a title being typed (and a Title panel change
    /// still waiting) is written and lands first, the open form and Editing tools close, playback pauses where it is, and
    /// a preview gesture, a ruler drag, the eyedropper and a clip menu are dropped.
    func prepareForAsk() async {
        await settleTitleForAsk()
        closeForms()
        // Closing a form may write its title change still waiting.
        await settleTitleForAsk()
        cancelPreviewGesture()
        abandonScrub()
        endSampling()
        clipMenu = nil
        pausePlayback()
    }

    private func settleTitleForAsk() async {
        guard settleTitle() else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in afterTitleCommands { done.resume() } }
    }

    /// Opens Ask Senko's panel on the open project. `scope`: what the chip is about (a context-bar or menu target); nil
    /// reads it from the selection (VideosAsk.scope: a selected title, else the selected clip, else the in/out range, else
    /// none). The chip is for the next message: a message still running keeps the one it was sent with. One host and one
    /// chat per open project; nothing opens before the project's id is known (`projectID`, read by the open's update).
    func openAsk(scope: VideosAskScope? = nil) {
        // A host that abandoned its hold (Done or the background past the bound) never holds again: a fresh one replaces it.
        if askHost?.detached == true { dropAskHost() }
        if let host = askHost, host.projectID != projectID { dropAskHost() }
        if askHost == nil {
            guard let host = VideosEditorHost(editor: self, scope: nil) else { return }
            let session: EditorChatSession
            if let load = askLoadVM ?? VideosAskLaunch.loadVM() {
                session = EditorChatSession(ref: host.documentRef, host: host, loadVM: load)
            } else {
                session = EditorChatSession(ref: host.documentRef, host: host)
            }
            // senko-videos from the panel's own chat joins its message (VideosEditorHost.messageHost(for:session:)).
            host.chatSessionID = { [weak session] in session?.vm?.sessionId }
            askHost = host
            askSession = session
            askWatch = EditorAskWatch(session: session, working: { [weak self] in self?.askWorking = $0 },
                                      closed: { [weak self] in self?.askMinimized = false })
        }
        if askSession?.vm?.isProcessing != true {
            askHost?.setScope(scope ?? VideosAsk.scope(snapshot: snapshot, previewTarget: previewTarget, chipOn: true))
        }
        askMinimized = false
        askOpen = true
        endTrimRow()
    }

    /// The panel's Minimize: the panel goes and its chat stays attached (a running message goes on, Senko keeps holding
    /// the editor); `openAsk` brings it back on the same chat, with Stop. No-op while closed.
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

    /// Lets go of Ask (a running message stops and still squashes on the host's own way out), and of the clip menu's
    /// Ask still on its way. The host holds this model strongly, so the two keep each other alive until it is dropped:
    /// Done and the screen going away come here.
    func dropAsk() {
        pendingAskOpen?.cancel()
        pendingAskOpen = nil
        dropAskHost()
    }

    private func dropAskHost() {
        askSession?.close()
        askSession = nil
        askHost = nil
        askWatch = nil
        askOpen = false
        askMinimized = false
        askWorking = false
    }

    /// Stops Ask's running message (the chat detaches, so the message ends `.stopped`) and waits, up to `bound`, until the
    /// host has squashed it into one step and let go of the editor. True when Ask no longer holds the editor.
    @discardableResult
    func stopAsk(bound: Duration = .seconds(10)) async -> Bool {
        askSession?.close()
        let end = ContinuousClock.now + bound
        while askHolding, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(30)) }
        return !askHolding
    }

    /// The app left the foreground (or App Lock covered it): Ask Senko's panel closes and its running message stops,
    /// squashing what it did into one saved step and letting go of the editor (past the bound the host abandons its
    /// hold, so the project is saved before the app suspends), before playback pauses.
    func enteredBackground() async {
        closeAsk()
        if !(await stopAsk(bound: askStopBound)) { await askHost?.abandonHold() }
        pausePlayback()
    }

    #if DEBUG
    /// Tests only: the open project's id without an engine open (a model on a made-up snapshot).
    func setProjectIDForTesting(_ id: UUID) { projectID = id }
    #endif

    #if DEBUG
    /// Tests only: History's step limit lowered to `limit` and trimmed to it now (`historyLimitTest`).
    func setHistoryLimitForTesting(_ limit: Int) async throws {
        try await worker.historyLimitTest(limit)
        snapshot = try await worker.inspect()
    }
    #endif
}

#if DEBUG
// MARK: - UI test seam: an agent run under "Updated by Senko" (V5 Task 9)
extension VideosModel {
    /// `-videosUITestSenkoUpdate`'s plan, one entry per step (true: the agent's, false: the person's own): "3" is three agent
    /// steps, "2,own,1" two, then an own one, then one more. Nil for anything else ("YES": the banner alone, as before).
    static func senkoUpdatePlan(_ value: String?) -> [Bool]? {
        guard let value else { return nil }
        var plan: [Bool] = []
        for token in value.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if token == "own" { plan.append(false) } else if let count = Int(token), count > 0 { plan += Array(repeating: true, count: count) } else { return nil }
        }
        return plan.isEmpty ? nil : plan
    }

    /// Cuts V1 once a second of the fixture's matte per step (frames 24, 48, …). An agent step goes through the worker unseen
    /// by the model, then arrives as the agent's do (`syncFromEngine`, the change notice's refresh); an own step is `run`.
    /// The banner is held (UI tests tap its Undo).
    func landSenkoSteps(_ plan: [Bool]) async {
        senkoBannerSeconds = 600
        for (offset, agent) in plan.enumerated() {
            while busy { try? await Task.sleep(for: .milliseconds(30)) }
            let params: [String: VideoJSON] = ["time": .integer(Int64(24 * (offset + 1)) * ticksPerFrame), "track": .string("V1")]
            if agent {
                await perform { _ = try await self.worker.execute("timeline.razor", params) }?.value
                syncFromEngine()
            } else {
                await run("timeline.razor", params)?.value
            }
        }
    }
}
#endif
