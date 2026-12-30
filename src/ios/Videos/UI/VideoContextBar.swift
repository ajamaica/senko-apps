import SwiftUI
import UIKit

/// A timeline clip an action works on: its id, its track and where it sits (ticks).
struct VideoClipRef: Equatable {
    let clip: Int64
    let track: Int64
    let start: Int64
    let end: Int64
}

/// Where a clip's long-press menu is open: on its timeline tile or on its box on the preview.
struct VideoClipMenuTarget: Equatable {
    let clip: Int64
    let preview: Bool
}

/// The long-press menu's actions (ids `videos.menu.<rawValue>`). Each sends its commands in order; `timeline.select` is no
/// undo step, so every action is one step.
/// - Duplicate is `timeline.move {copy, insert}` to the clip's end: FilmCraft's `edit.duplicate` copies a Project-panel item,
///   not a timeline clip (task 12 ruling).
/// - Split selects the clip first, so `sequence.addEdit` cuts that clip at the playhead (and only it).
/// - Ask Senko (V5) sends nothing: it opens the Ask panel about the menu's clip (or the preview's title).
enum VideoMenuAction: String, CaseIterable, Identifiable {
    case cut, copy, paste, duplicate, delete, split, askSenko

    var id: String { rawValue }
    /// The menu's order: the clipboard, then the clip, Delete, then Ask Senko in its own section.
    static let menuOrder: [VideoMenuAction] = [.cut, .copy, .paste, .duplicate, .split, .delete, .askSenko]
    /// A divider goes above it.
    var startsSection: Bool { self == .duplicate || self == .delete || self == .askSenko }
    /// Opens Ask Senko instead of sending commands (the row draws the Senko mark).
    var opensAsk: Bool { self == .askSenko }

    var symbol: String {
        switch self {
        case .cut: "arrow.up.doc.on.clipboard"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .duplicate: "plus.square.on.square"
        case .delete: "trash"
        case .split: "scissors"
        // VoiceOver's actions rotor only: the row and the chip draw the Senko mark.
        case .askSenko: "bubble.left.and.text.bubble.right"
        }
    }
    var label: LocalizedStringResource {
        switch self {
        case .cut: "Cut"
        case .copy: "Copy"
        case .paste: "Paste"
        case .duplicate: "Duplicate (clip)"
        case .delete: "Delete"
        case .split: "Split (clip)"
        case .askSenko: "Ask Senko"
        }
    }
    var isDestructive: Bool { self == .delete }

    func commands(selection: VideoClipRef) -> [(id: String, params: [String: VideoJSON])] {
        let select: (id: String, params: [String: VideoJSON]) = ("timeline.select", ["clips": .array([.integer(selection.clip)])])
        switch self {
        case .cut: return [select, ("edit.cut", [:])]
        case .copy: return [select, ("edit.copy", [:])]
        case .paste: return [("edit.paste", [:])]
        case .duplicate:
            let move: VideoJSON = .object(["clip": .integer(selection.clip), "track": .integer(selection.track), "time": .integer(selection.end)])
            return [("timeline.move", ["moves": .array([move]), "insert": .bool(true), "copy": .bool(true)])]
        case .delete: return [("edit.clear", ["clips": .array([.integer(selection.clip)])])]
        case .split: return [select, ("sequence.addEdit", [:])]
        case .askSenko: return []
        }
    }
}

/// The context bar's actions (ids `videos.context.<rawValue>`): Split, Duplicate and Delete send commands as the menu's do;
/// Trim puts its own row in the bar's place (VideoTrimRow.swift); Speed, Volume and Effects open the form the editor already
/// has for them; Ask Senko (last, the Senko mark) opens the Ask panel about the clip.
enum VideoContextAction: String, CaseIterable, Identifiable {
    case split, trim, speed, volume, effects, duplicate, delete, askSenko

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .split: "scissors"
        case .trim: "timeline.selection"
        case .speed: "gauge.with.dots.needle.67percent"
        case .volume: "speaker.wave.2"
        case .effects: "camera.filters"
        case .duplicate: "plus.square.on.square"
        case .delete: "trash"
        case .askSenko: VideoMenuAction.askSenko.symbol
        }
    }
    var label: LocalizedStringResource {
        switch self {
        case .split: "Split (clip)"
        case .trim: "Trim"
        case .speed: "Speed"
        case .volume: "Volume"
        case .effects: "Effects"
        case .duplicate: "Duplicate (clip)"
        case .delete: "Delete"
        case .askSenko: "Ask Senko"
        }
    }
    var isDestructive: Bool { self == .delete }
    /// Opens Ask Senko (no form, no commands).
    var opensAsk: Bool { self == .askSenko }
    /// The form it opens (`clip.speedDuration`, `clip.audioGain`, the Effects tool), or nil.
    var form: String? {
        switch self {
        case .speed: "clip.speedDuration"
        case .volume: "clip.audioGain"
        case .effects: "effects.apply"
        case .split, .trim, .duplicate, .delete, .askSenko: nil
        }
    }
    /// The menu action with the same commands (nil for a form or the trim row).
    var menuAction: VideoMenuAction? {
        switch self {
        case .split: .split
        case .duplicate: .duplicate
        case .delete: .delete
        case .trim, .speed, .volume, .effects, .askSenko: nil
        }
    }

    func commands(selection: VideoClipRef) -> [(id: String, params: [String: VideoJSON])] {
        menuAction?.commands(selection: selection) ?? []
    }
}

extension VideosModel {
    /// `clip` as it sits on the timeline now (nil when it is gone).
    func clipRef(_ clip: Int64) -> VideoClipRef? {
        for track in tracks {
            if let item = track["items"].array.first(where: { $0["clip"].int == clip }) {
                return VideoClipRef(clip: clip, track: track["id"].int, start: item["start"].int, end: item["end"].int)
            }
        }
        return nil
    }
    var selectedClipRef: VideoClipRef? { selectedClip == .null ? nil : clipRef(selectedClip["clip"].int) }
    /// Nothing runs or records: the bar and the menus take actions.
    var clipActionsIdle: Bool { open && !busy && recordingSince == nil }

    /// Paste waits for a Cut or Copy in this session; Split needs the playhead inside the clip (else it would cut the
    /// targeted tracks).
    func clipActionEnabled(_ action: VideoMenuAction, _ ref: VideoClipRef) -> Bool {
        if action.opensAsk { return askEntryEnabled }
        guard clipActionsIdle, !clipActionPending else { return false }
        switch action {
        case .paste: return clipboardFilled
        case .split:
            let playhead = snapshot["sequence"]["playhead"].int
            return ref.start < playhead && playhead < ref.end
        case .cut, .copy, .duplicate, .delete, .askSenko: return true
        }
    }
    func contextActionEnabled(_ action: VideoContextAction, _ ref: VideoClipRef) -> Bool {
        if action.opensAsk { return askEntryEnabled }
        if let menu = action.menuAction { return clipActionEnabled(menu, ref) }
        guard clipActionsIdle, let command = action == .trim ? "timeline.trim" : action.form else { return false }
        return commands.contains { $0.id == command }
    }

    /// Runs the action's commands as one piece of work (nothing lands between its select and its edit), after a title being
    /// typed has ended. While they are on their way the bar and the menus wait (`clipActionPending`): no double send.
    func performClipAction(_ action: VideoMenuAction, _ ref: VideoClipRef) {
        let preview = clipMenu?.preview ?? false
        clipMenu = nil
        guard clipActionEnabled(action, ref) else { return }
        if action.opensAsk {
            openAskAfterMenu(scope: askScope(clip: ref.clip, preview: preview))
            return
        }
        let steps = action.commands(selection: ref)
        let copies = action == .cut || action == .copy
        let done: @MainActor () -> Void = { [weak self] in if copies { self?.clipboardFilled = true } }
        clipActionPending = true
        afterSettlingTitle { [weak self] in
            guard let self else { return }
            if let calls = self.previewCalls { calls.run(steps); done(); self.clipActionPending = false; return }
            Task { [weak self] in
                while let self, self.busy, self.open { try? await Task.sleep(for: .milliseconds(30)) }
                guard let self else { return }
                defer { self.clipActionPending = false }
                guard self.open else { return }
                await self.runAll(steps, onSuccess: done)?.value
            }
        }
    }

    /// A context bar chip: Ask Senko opens the panel about the clip (a title being typed is written first, so it lands
    /// before Senko's step), Trim opens its row, a form chip opens its form (`open`), the rest run their commands.
    func performContextAction(_ action: VideoContextAction, _ ref: VideoClipRef, open: (String) -> Void) {
        if action.opensAsk {
            guard contextActionEnabled(action, ref) else { return }
            settleTitle()
            openAsk(scope: askScope(clip: ref.clip, preview: false))
        } else if action == .trim {
            guard contextActionEnabled(action, ref) else { return }
            openTrimRow(ref)
        } else if let form = action.form {
            open(form)
        } else if let menu = action.menuAction {
            performClipAction(menu, ref)
        }
    }

    /// Ask Senko's entry points (the header, the chip, the menu row) open the panel while a project is open (its id read)
    /// and no voice-over records; a running message keeps its chip and only shows the panel.
    var askEntryEnabled: Bool { open && projectID != nil && recordingSince == nil }

    /// What Ask is about for `clip`: from the preview's menu, its selected title when that is the clip's; else the clip.
    func askScope(clip: Int64, preview: Bool) -> VideosAskScope {
        let target: VideoPreviewTarget = preview && previewTarget?.clip == clip ? previewTarget ?? .clip(clip) : .clip(clip)
        return VideosAsk.scope(snapshot: snapshot, previewTarget: target, chipOn: true)
    }

    /// The menu's Ask Senko: the popover goes first; 0.35 s later (it has dismissed) the panel opens.
    /// Done and the editor going away cancel it (`dropAsk`), so it never opens over another project.
    func openAskAfterMenu(scope: VideosAskScope) {
        pendingAskOpen?.cancel()
        pendingAskOpen = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, self.open else { return }
            self.pendingAskOpen = nil
            self.openAsk(scope: scope)
        }
    }

    /// A hold on a clip lifted without moving: its menu (not while busy, recording or under a form).
    func openClipMenu(_ clip: Int64, preview: Bool) {
        guard clipActionsIdle, !formOpen, clipRef(clip) != nil else { return }
        if preview {
            // A gesture on the preview is dropped, never committed; nothing types or plays on from this touch.
            cancelPreviewGesture(); previewTouch = nil
            previewEditTask?.cancel(); previewEditTask = nil
            previewSelectTask?.cancel(); previewSelectTask = nil
            previewLastTap = nil
        }
        clipMenu = VideoClipMenuTarget(clip: clip, preview: preview)
    }

    // MARK: Preview hold

    func previewHoldBegan() { previewHolding = true; previewHoldDragged = previewTouch?.moved == true }

    /// The preview's hold ended: lifted within `VideoHoldEnd.liftSlop` on the selected item (a layer or a clip, paused),
    /// its menu opens. Lifted in place anywhere else it is a tap. The touch's own tap gesture is skipped either way.
    func previewHoldEnded(_ end: VideoHoldEnd, at point: CGPoint, in size: CGSize) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            self?.previewHolding = false
        }
        // A drag ran under the hold (the touch passed the tap slop): that is a move, committed by the drag; no menu, no tap.
        let dragged = previewHoldDragged || previewDrag != nil || previewShape != nil || previewTouch?.moved == true
        previewHoldDragged = false
        guard end == .held, !dragged else { return }
        if previewToolActive, previewTarget?.isShape != true, let item = previewItem, let quad = previewQuad,
           VideoPreviewGeometry.hit(point, quads: [previewViewQuad(quad, size)], picture: previewPicture(size)) == 0 {
            openClipMenu(item.clip, preview: true)
            if clipMenu != nil { return }
        }
        previewHolding = false
        previewTap(at: point, in: size)
        previewHolding = true
    }
}

/// How a hold ended: lifted after moving (a move), lifted in place (the menu), or taken by the system.
enum VideoHoldEnd: Equatable {
    case moved, held, cancelled
    /// Movement under this (points) after the hold is recognized is a lift in place.
    static let liftSlop: CGFloat = 8
}

/// Hold `minimumPressDuration` (0.35 s), then drag or lift: a UIKit long press, which fails as soon as the finger moves first
/// (so a pan that starts on a clip still scrolls the timeline). `moved` reports the finger's horizontal travel since the
/// hold once it has moved `VideoHoldEnd.liftSlop`; `ended` says how it ended and where (local coordinates).
/// `simultaneous`: it shares the touch with the view's other gestures (the preview's drag and tap).
struct VideoHoldDrag: UIGestureRecognizerRepresentable {
    var simultaneous = false
    /// How far the finger may move before the hold is recognized (else it fails): the preview uses its tap slop, so a
    /// touch that has begun a drag is never also a hold.
    var allowableMovement: CGFloat = 10
    var began: (CGPoint) -> Void = { _ in }
    var moved: (CGFloat) -> Void = { _ in }
    var ended: (VideoHoldEnd, CGPoint) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var simultaneous = false
        var start: CGPoint?
        var travelled = false
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            simultaneous
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.35
        recognizer.allowableMovement = allowableMovement
        context.coordinator.simultaneous = simultaneous
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = context.converter.location(in: .global)
        let local = context.converter.location(in: .local)
        let coordinator = context.coordinator
        switch recognizer.state {
        case .began:
            coordinator.start = point; coordinator.travelled = false
            began(local)
        case .changed:
            guard let start = coordinator.start else { return }
            if !coordinator.travelled, hypot(point.x - start.x, point.y - start.y) >= VideoHoldEnd.liftSlop { coordinator.travelled = true }
            if coordinator.travelled { moved(point.x - start.x) }
        case .ended:
            let travelled = coordinator.travelled
            coordinator.start = nil; coordinator.travelled = false
            ended(travelled ? .moved : .held, local)
        case .cancelled, .failed:
            coordinator.start = nil; coordinator.travelled = false
            ended(.cancelled, local)
        default: break
        }
    }
}

// MARK: - Context bar

/// The selected clip's actions in one 48-point row: the clip's name leading (semibold), then each action as an ember icon
/// and label (Delete too; dim while unavailable), Ask Senko last with the Senko mark. Above the tool strip on phones
/// (its place goes to `VideoTrimBar` while a clip is trimmed there; wide and landscape put Split, Duplicate and Delete on the timeline's toolbar and the rest in the Clip list). A row too
/// narrow for every action scrolls them sideways under the name.
struct VideoContextBar: View {
    let model: VideosModel
    /// A form is open beside it (iPad): the actions wait for it.
    var locked = false
    /// Opens a form by its command id, as the tool strip does.
    let open: (String) -> Void

    var body: some View {
        if let ref = model.selectedClipRef {
            HStack(spacing: SenkoSpace.s8) {
                Text(model.selectedClip.mediaName)
                    .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 140, alignment: .leading)
                // The actions keep room for about two chips however narrow the bar: the name truncates first.
                ViewThatFits(in: .horizontal) {
                    row(ref).frame(maxWidth: .infinity, alignment: .trailing)
                    ScrollView(.horizontal, showsIndicators: false) { row(ref) }
                }.frame(minWidth: 96)
            }
            .padding(.leading, SenkoSpace.s16).padding(.trailing, SenkoSpace.s8)
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, maxHeight: SenkoControl.hitArea)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("videos.context")
        }
    }

    private func row(_ ref: VideoClipRef) -> some View {
        HStack(spacing: 2) {
            ForEach(VideoContextAction.allCases) { action in chip(action, ref) }
        }
    }

    private func chip(_ action: VideoContextAction, _ ref: VideoClipRef) -> some View {
        let enabled = !locked && model.contextActionEnabled(action, ref)
        return Button {
            model.performContextAction(action, ref, open: open)
        } label: {
            HStack(spacing: 5) {
                if action.opensAsk {
                    SenkoMark.image(size: .control).accessibilityHidden(true)
                } else {
                    Image(systemName: action.symbol).senkoIcon(SenkoIconSize.inline).accessibilityHidden(true)
                }
                Text(action.label).senkoType(.body, emphasis: true).lineLimit(1).fixedSize()
            }
            .foregroundStyle(enabled ? SenkoColor.ember : SenkoColor.secondary.opacity(0.45))
            .padding(.horizontal, SenkoSpace.s8)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(action.label))
        .help(Text(action.label))
        .accessibilityIdentifier("videos.context.\(action.rawValue)")
    }
}

// MARK: - Long-press menu

/// The clip's long-press menu, shown in a popover anchored to the clip (its timeline tile or its box on the preview):
/// Cut, Copy, Paste, Duplicate, Split and Delete (error tint). Paste waits for a Cut or Copy in this session. Drawn by
/// `SenkoPopoverMenu`: the system `Menu` cannot open from code at a clip.
// style: exception (Style composition: one SenkoPopoverMenu of SenkoPopoverMenuRows; draws nothing of its own)
struct VideoClipMenuList: View {
    let model: VideosModel
    let ref: VideoClipRef

    var body: some View {
        SenkoPopoverMenu {
            ForEach(VideoMenuAction.menuOrder) { action in
                if action.startsSection { Divider() }
                item(action)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.menu")
    }

    private func item(_ action: VideoMenuAction) -> some View {
        SenkoPopoverMenuRow(Text(action.label), symbol: action.opensAsk ? nil : action.symbol,
                            tone: action.isDestructive ? .error : action.opensAsk ? .ember : .ink) {
            model.performClipAction(action, ref)
        }
        .disabled(!model.clipActionEnabled(action, ref))
        .accessibilityIdentifier("videos.menu.\(action.rawValue)")
    }
}

extension View {
    /// The clip menu's popover on this view while `model.clipMenu` is `target`.
    func videoClipMenu(_ model: VideosModel, target: VideoClipMenuTarget) -> some View {
        popover(isPresented: Binding(get: { model.clipMenu == target }, set: { if !$0, model.clipMenu == target { model.clipMenu = nil } })) {
            if let ref = model.clipRef(target.clip) { VideoClipMenuList(model: model, ref: ref) }
        }
    }

    /// VoiceOver's actions rotor on a clip: the menu's actions that apply now.
    func videoClipMenuActions(_ model: VideosModel, ref: VideoClipRef?) -> some View {
        accessibilityActions {
            if let ref {
                ForEach(VideoMenuAction.menuOrder) { action in
                    if model.clipActionEnabled(action, ref) { Button(action.label, systemImage: action.symbol) { model.performClipAction(action, ref) } }
                }
            }
        }
    }
}
