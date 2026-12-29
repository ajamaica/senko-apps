import SwiftUI
import UIKit

/// What a Videos keyboard shortcut does. Raw values are src/shared/videos/ui/shortcuts.json's ids.
enum VideoShortcutAction: String, CaseIterable, Sendable {
    case playPause, pause, play, stepBackJ, frameBack, frameForward, secondBack, secondForward
    case split, markIn, markOut, clearInOut, undo, redo, delete, zoomIn, zoomOut, zoomFit

    /// An edit of the project: swallowed while editing is blocked (shortcuts.json's `editing`).
    var editing: Bool { [.split, .markIn, .markOut, .clearInOut, .delete].contains(self) }
    /// A held key repeats (the steps, Undo, Redo and the zoom steps); every other key runs once per press.
    var repeats: Bool { [.stepBackJ, .frameBack, .frameForward, .secondBack, .secondForward, .undo, .redo, .zoomIn, .zoomOut].contains(self) }
}

/// One key of an action: the key's character, lowercase, or a name ("space", "left", "right", "backspace" ⌫,
/// "delete" ⌦), with its modifiers (`primary` is ⌘). Spelled in the JSON as `primary+shift+z`.
struct VideoShortcutKey: Equatable, Sendable {
    let key: String
    let modifiers: Set<OfficeShortcuts.Modifier>

    init(key: String, modifiers: Set<OfficeShortcuts.Modifier>) {
        self.key = key
        self.modifiers = modifiers
    }

    init(_ spec: String) {
        let parts = spec.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        key = parts.last ?? spec
        modifiers = Set(parts.dropLast().compactMap(OfficeShortcuts.Modifier.init(rawValue:)))
    }

    /// The JSON spelling, modifiers in the table's order.
    var spec: String {
        let order: [OfficeShortcuts.Modifier] = [.primary, .shift, .alt, .control]
        return (order.filter(modifiers.contains).map(\.rawValue) + [key]).joined(separator: "+")
    }
}

/// One row of the table. `title`: the English catalog key of its discoverability title.
struct VideoShortcut: Sendable {
    let action: VideoShortcutAction
    let keys: [VideoShortcutKey]
    let title: String

    init(_ action: VideoShortcutAction, _ keys: [String], _ title: String) {
        self.action = action
        self.keys = keys.map(VideoShortcutKey.init)
        self.title = title
    }
}

/// What a key does now: nothing (it goes on to the system or the field), taken but running nothing, or run.
enum VideoKeyOutcome: Equatable, Sendable { case pass, swallow, run }

/// The Videos editor's hardware keyboard (V4 Task 11). Mirrors src/shared/videos/ui/shortcuts.json (VideoKeyCommandsTests
/// keeps them equal); docs/design/videos-ios/shortcuts.md lists it. The Android twin reads the JSON.
enum VideoShortcuts {
    static let all: [VideoShortcut] = [
        .init(.playPause, ["space"], "Play or pause"),
        .init(.pause, ["k"], "Pause"),
        .init(.play, ["l"], "Play"),
        .init(.stepBackJ, ["j"], "Step back"),
        .init(.frameBack, ["left"], "Previous frame"),
        .init(.frameForward, ["right"], "Next frame"),
        .init(.secondBack, ["shift+left"], "Back one second"),
        .init(.secondForward, ["shift+right"], "Forward one second"),
        .init(.split, ["s", "primary+b"], "Split at playhead"),
        .init(.markIn, ["i"], "Mark in"),
        .init(.markOut, ["o"], "Mark out"),
        .init(.clearInOut, ["alt+x"], "Clear in and out"),
        .init(.undo, ["primary+z"], "Undo"),
        .init(.redo, ["primary+shift+z"], "Redo"),
        .init(.delete, ["backspace", "delete"], "Delete clip"),
        .init(.zoomIn, ["primary+="], "Zoom in"),
        .init(.zoomOut, ["primary+-"], "Zoom out"),
        .init(.zoomFit, ["primary+0"], "Fit timeline")
    ]

    /// The action a press names (a key name as the table spells it), if any.
    static func match(key: String, modifiers: Set<OfficeShortcuts.Modifier>) -> VideoShortcutAction? {
        all.first { $0.keys.contains(VideoShortcutKey(key: key, modifiers: modifiers)) }?.action
    }

    /// An alternate key that the ⌘-hold overlay leaves out: every key after an action's first, unless it is a ⌘ chord.
    static func isHidden(_ key: VideoShortcutKey, index: Int) -> Bool { index > 0 && !key.modifiers.contains(.primary) }

    /// What `action` does now. `typing`: a text field has the keys (the inline title, a form's field, the rename), so every
    /// key is its own. `editingBlocked`: busy, recording, a clip action pending or a form open. `canUndo` / `canRedo`: the
    /// header's buttons are enabled.
    static func outcome(_ action: VideoShortcutAction, typing: Bool, editingBlocked: Bool, canUndo: Bool, canRedo: Bool,
                        hasSelection: Bool) -> VideoKeyOutcome {
        if typing { return .pass }
        if action.editing, editingBlocked { return .swallow }
        switch action {
        case .undo: return canUndo ? .run : .swallow
        case .redo: return canRedo ? .run : .swallow
        case .delete: return hasSelection ? .run : .pass
        default: return .run
        }
    }

    /// The frames a step key moves the playhead (`fps`: the sequence's, rounded); nil for the other keys.
    static func stepFrames(_ action: VideoShortcutAction, fps: Int64) -> Int64? {
        switch action {
        case .frameBack, .stepBackJ: -1
        case .frameForward: 1
        case .secondBack: -max(1, fps)
        case .secondForward: max(1, fps)
        default: nil
        }
    }
}

// MARK: Model

extension VideosModel {
    /// A form is open: a command's form, a panel in the form host (Title, Transition) or Editing tools.
    var formOpen: Bool { selectedCommand != nil || toolsOpen }
    /// The editing keys wait: work running, a voice-over recording, a clip action on its way, or a form, Media or the Clip
    /// panel open.
    var editingBlocked: Bool { busy || recordingSince != nil || clipActionPending || formOpen || openPanel != nil }

    /// The in and out points (frames; the snapshot holds ticks), nil when unmarked.
    var inOutFrames: (in: Int64?, out: Int64?) {
        let tpf = max(1, ticksPerFrame)
        func frame(_ value: VideoJSON) -> Int64? { value == .null ? nil : value.int / tpf }
        return (frame(snapshot["inPoint"]), frame(snapshot["outPoint"]))
    }

    /// What `action` does now (`typing`: a text input on screen has the keys). Undo and Redo follow the header's buttons.
    func shortcutOutcome(_ action: VideoShortcutAction, typing: Bool) -> VideoKeyOutcome {
        let locked = busy || recordingSince != nil
        return VideoShortcuts.outcome(action, typing: typing, editingBlocked: editingBlocked,
                                      canUndo: !locked && snapshot["canUndo"].flag, canRedo: !locked && snapshot["canRedo"].flag,
                                      hasSelection: selectedClip != .null)
    }

    /// The frames a step key moves at this sequence's rate.
    func shortcutStepFrames(_ action: VideoShortcutAction) -> Int64? { VideoShortcuts.stepFrames(action, fps: nominalFPS) }

    /// Runs `action` (its outcome already `.run`), through the same paths as the controls: a title being typed is written
    /// first (`afterSettlingTitle`, inside `togglePlay`, `stepFrame`, `runEdit`, `undo` and `redo`), then one command.
    func performShortcut(_ action: VideoShortcutAction) {
        switch action {
        case .playPause: togglePlay()
        case .pause: afterSettlingTitle { [weak self] in self?.pausePlayback() }
        // Forward at 1× only: L plays when paused and leaves playback alone.
        case .play: if !isPlaying { togglePlay() }
        // J, ←, →, ⇧← and ⇧→: a step stops playback first and lands on the frame it reached (`run`).
        case .stepBackJ, .frameBack, .frameForward, .secondBack, .secondForward:
            if let frames = shortcutStepFrames(action) { stepFrame(frames) }
        // The tool strip's Split: the selected clip at the playhead (nothing selected: the strip's Split is disabled too).
        case .split: if selectedClip != .null { runEdit("sequence.addEdit") }
        case .markIn, .markOut:
            // The playhead as shown (the playback clock while playing): the step that stops playback lands there too.
            runEdit(action == .markIn ? "markers.markIn" : "markers.markOut", ["time": .integer(frame * ticksPerFrame), "target": .string("program")])
        case .clearInOut:
            let marks = inOutFrames
            if marks.in != nil || marks.out != nil { runEdit("markers.clearInOut", ["target": .string("program")]) }
        case .undo: dismissSenkoUpdate(); undo()
        case .redo: redo()
        case .delete:
            let clip = selectedClip["clip"]
            if clip != .null { runEdit("edit.clear", ["clips": .array([clip])]) }
        case .zoomIn: zoomTimelineFromKeys(timelineZoom * 2)
        case .zoomOut: zoomTimelineFromKeys(timelineZoom / 2)
        case .zoomFit: zoomTimelineFromKeys(1)
        }
    }

    /// ⌘= / ⌘− / ⌘0: the zoom around the playhead (it keeps its distance from the leading edge), then the timeline scrolls
    /// to the model's leading frame (`timelineScrollRequest`).
    private func zoomTimelineFromKeys(_ zoom: Double) {
        setTimelineZoom(zoom, keepingFrameAt: frame)
        timelineScrollRequest &+= 1
    }
}

// MARK: Host

/// The invisible first responder behind the editor that takes the table's keys (Photos' `ImagesKeyCommandHost`, with
/// Slides' reclaim rule, presentation check and first-responder lookup). It never takes the keys from a text input on
/// screen and offers no key commands while one has them.
struct VideoKeyCommandHost: UIViewRepresentable {
    let model: VideosModel
    /// Changes when the host may have lost the first responder (a form, sheet or alert closed, typing ended, the layout
    /// changed, the scene became active). A change while a title is typed does nothing (`HostView.reclaim`).
    var reclaim: Int

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.model = model
        view.isAccessibilityElement = false
        view.reclaimed = reclaim
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        view.model = model
        if view.reclaimed != reclaim {
            view.reclaimed = reclaim
            view.reclaim()
        }
    }

    final class HostView: UIView {
        var model: VideosModel?
        var reclaimed = 0
        /// Edit › Undo / Redo and ⌘Z reach the engine's history through this, never the window's undo stack.
        private lazy var engineUndo = EngineUndoManager(enabled: { [weak self] id in
            guard let self else { return false }
            return self.outcome(id == "edit.redo" ? .redo : .undo) == .run
        }) { [weak self] id in
            self?.perform(id == "edit.redo" ? .redo : .undo, via: .standardAction) ?? false
        }

        override var canBecomeFirstResponder: Bool { true }
        override var undoManager: UndoManager? { engineUndo }
        /// No on-screen keyboard of its own (Photos' host: a menu presented while it holds the keys could raise one).
        private let noKeyboard = UIView(frame: .zero)
        override var inputView: UIView? { noKeyboard }

        override init(frame: CGRect) {
            super.init(frame: frame)
            inputAssistantItem.leadingBarButtonGroups = []
            inputAssistantItem.trailingBarButtonGroups = []
            // A field's on-screen keyboard went away: take the keys back unless a field on screen keeps them.
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidHide),
                                                   name: UIResponder.keyboardDidHideNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        @objc private func keyboardDidHide() {
            if window != nil { reclaim() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { reclaim() }
        }

        /// Something is taking the first responder (a text field): look again once it has settled.
        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned, window != nil { reclaim(after: 0.3) }
            return resigned
        }

        // MARK: Keys

        override var keyCommands: [UIKeyCommand]? { textInputHasTheKeys ? [] : Self.shortcutKeyCommands() }

        /// One UIKeyCommand per key of the table but ⌦ (no key command names forward delete; `pressesBegan` reads it):
        /// localized title and discoverability title (hidden alternates have none), `propertyList` = the action's id.
        static func shortcutKeyCommands() -> [UIKeyCommand] {
            VideoShortcuts.all.flatMap { item in
                item.keys.enumerated().compactMap { index, key -> UIKeyCommand? in
                    guard key.key != "delete" else { return nil }
                    let hidden = VideoShortcuts.isHidden(key, index: index)
                    let title = hidden ? "" : String(localized: String.LocalizationValue(item.title))
                    let command = UIKeyCommand(title: title, action: #selector(performVideoShortcut(_:)), input: input(key.key),
                                               modifierFlags: OfficeKeyCommands.flags(key.modifiers), propertyList: item.action.rawValue,
                                               attributes: hidden ? [.hidden] : [])
                    command.discoverabilityTitle = hidden ? nil : title
                    command.wantsPriorityOverSystemBehavior = true
                    command.repeatBehavior = item.action.repeats ? .repeatable : .nonRepeatable
                    return command
                }
            }
        }

        /// The key command input for a table key name: Space is " " (Photos' rule), the rest Sheets' mapping.
        static func input(_ key: String) -> String { key == "space" ? " " : SheetGridView.input(key) }

        private var textInputHasTheKeys: Bool {
            guard let current = SlidesFirstResponder.current, current !== self, current is UIKeyInput else { return false }
            return SlidesKeyCommandHost.holder(current, host: self, window: window) == .onScreen
        }

        func outcome(_ action: VideoShortcutAction) -> VideoKeyOutcome {
            guard let model else { return .pass }
            return model.shortcutOutcome(action, typing: textInputHasTheKeys)
        }

        /// How an action reached the host: its key command (or a raw press), or a standard action (the iPadOS main
        /// menu's Edit › Undo / Redo / Delete, which may deliver the same press a second time).
        enum Path: Equatable { case keyCommand, standardAction }

        /// The same press arriving again by the other path within 0.25 s (Slides' ruling: one press runs once).
        static func isSecondDelivery(_ action: VideoShortcutAction, via path: Path,
                                     last: (action: VideoShortcutAction, path: Path, time: TimeInterval)?, now: TimeInterval) -> Bool {
            guard let last, last.path != path, last.action == action else { return false }
            return now - last.time < 0.25
        }

        private var lastRun: (action: VideoShortcutAction, path: Path, time: TimeInterval)?

        /// Runs `action` as its outcome says; true when the key is taken (run, a second delivery, or swallowed).
        @discardableResult func perform(_ action: VideoShortcutAction, via path: Path = .keyCommand) -> Bool {
            let outcome = outcome(action)
            guard outcome != .pass else { return false }
            let now = ProcessInfo.processInfo.systemUptime
            if Self.isSecondDelivery(action, via: path, last: lastRun, now: now) { return true }
            lastRun = (action, path, now)
            if outcome == .run { model?.performShortcut(action) }
            return true
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(performVideoShortcut(_:)) {
                guard let raw = (sender as? UICommand)?.propertyList as? String, let item = VideoShortcutAction(rawValue: raw) else { return false }
                return outcome(item) != .pass
            }
            if let item = Self.action(forStandardAction: action) { return outcome(item) != .pass }
            return super.canPerformAction(action, withSender: sender)
        }

        /// Undo and Redo stop here while the host has the keys: with nothing to undo the menu item is disabled instead of
        /// walking on to a responder that would offer the window's undo stack.
        override func target(forAction action: Selector, withSender sender: Any?) -> Any? {
            if let item = Self.action(forStandardAction: action), item == .undo || item == .redo, !textInputHasTheKeys {
                return outcome(item) == .run ? self : nil
            }
            return super.target(forAction: action, withSender: sender)
        }

        /// The shortcut a standard action stands for (the iPadOS main menu's Edit items for the same keys).
        static func action(forStandardAction action: Selector) -> VideoShortcutAction? {
            switch action {
            case #selector(HostView.undo(_:)): .undo
            case #selector(HostView.redo(_:)): .redo
            case #selector(UIResponderStandardEditActions.delete(_:)): .delete
            default: nil
            }
        }

        @objc func performVideoShortcut(_ sender: Any?) {
            guard let raw = (sender as? UICommand)?.propertyList as? String, let action = VideoShortcutAction(rawValue: raw) else { return }
            perform(action)
        }

        @objc func undo(_ sender: Any?) { perform(.undo, via: .standardAction) }
        @objc func redo(_ sender: Any?) { perform(.redo, via: .standardAction) }
        override func delete(_ sender: Any?) { perform(.delete, via: .standardAction) }

        /// ⌦ (no key command can name it), and a ⌘ chord no key command claimed (the simulator can deliver ⌘Z only this
        /// way); a "+" key is read as ⌘=.
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var handled = false
            for press in presses {
                guard let key = press.key, var name = SlidesKeyCommandHost.HostView.name(key) else { continue }
                var modifiers = SlidesKeyCommandHost.HostView.modifiers(key.modifierFlags)
                if name == "+" { name = "="; modifiers.remove(.shift) }
                guard modifiers.contains(.primary) || (name == "delete" && modifiers.isEmpty),
                      let action = VideoShortcuts.match(key: name, modifiers: modifiers) else { continue }
                handled = perform(action) || handled
            }
            if !handled { super.pressesBegan(presses, with: event) }
        }

        // MARK: Reclaim

        /// Takes the first responder after `delay` once nothing is presented over the editor (Slides' rule); while
        /// something is, it looks again `tries` more times, 0.1 s apart. A text input on screen keeps the keys.
        /// A title being typed (inline or in the Title panel) keeps the keys: no reclaim until the session ends (its end
        /// changes the editor's reclaim key and calls this again).
        func reclaim(after delay: TimeInterval = 0.1, tries: Int = 10) {
            guard model?.titleEditing == nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let window, self.model?.titleEditing == nil else { return }
                let current = SlidesFirstResponder.current
                let textInput: SlidesKeyCommandHost.Holder = current is UIKeyInput && current !== self
                    ? SlidesKeyCommandHost.holder(current, host: self, window: window) : .none
                switch SlidesKeyCommandHost.step(isFirstResponder: isFirstResponder, textInput: textInput,
                                                 presented: SlidesKeyCommandHost.blocks(hostingController?.presentedViewController),
                                                 keyWindow: window.isKeyWindow) {
                case .wait: if tries > 0 { reclaim(tries: tries - 1) }
                case .stop, .focus: return
                case .become: _ = becomeFirstResponder()
                }
            }
        }

        private var hostingController: UIViewController? {
            var responder: UIResponder? = self
            while let next = responder?.next {
                if let controller = next as? UIViewController { return controller }
                responder = next
            }
            return nil
        }
    }
}

// MARK: Ruler marks

/// The in and out points on the ruler: a 2-point ember flag at each, with a 12 % ember band between them when both are
/// set. `x` places a frame on the ruler; never takes touches (the ruler scrubs under it).
struct VideoInOutMarks: View {
    let marks: (in: Int64?, out: Int64?)
    let height: CGFloat
    let x: (Int64) -> CGFloat
    let timecode: (Int64) -> String

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let start = marks.in, let end = marks.out, end > start {
                Rectangle().fill(SenkoColor.ember.opacity(0.12))
                    .frame(width: max(1, x(end) - x(start)), height: height)
                    .offset(x: x(start))
                    .accessibilityHidden(true)
            }
            if let start = marks.in { flag(start, title: "In point", id: "videos.timeline.in") }
            if let end = marks.out { flag(end, title: "Out point", id: "videos.timeline.out") }
        }
        .frame(height: height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func flag(_ frame: Int64, title: LocalizedStringKey, id: String) -> some View {
        Rectangle().fill(SenkoColor.ember).frame(width: 2, height: height)
            .offset(x: x(frame) - 1)
            .accessibilityElement()
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(verbatim: timecode(frame)))
            .accessibilityIdentifier(id)
    }
}
