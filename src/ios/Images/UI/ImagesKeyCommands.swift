import SwiftUI
import UIKit

/// What a Photos keyboard shortcut does. Raw values are src/shared/images/shortcuts/cases.json's `action`s.
enum ImagesShortcutAction: String, CaseIterable, Sendable {
    case toolMove = "tool.move", toolSelection = "tool.selection", toolCrop = "tool.crop", toolPaint = "tool.paint"
    case toolErase = "tool.erase", toolText = "tool.text", toolPaths = "tool.paths"
    case swapColors = "colors.swap"
    case undo = "edit.undo", redo = "edit.redo"
    case zoomFit = "zoom.fit", zoomActual = "zoom.actual", zoomIn = "zoom.in", zoomOut = "zoom.out"
    case deleteLayer = "layer.delete", duplicateLayer = "layer.duplicate"
    case deselect = "select.deselect", selectAll = "select.all"

    /// An edit of the document: swallowed while the editor is busy (cases.json's `editing`).
    var editing: Bool {
        switch self {
        case .undo, .redo, .deleteLayer, .duplicateLayer, .deselect, .selectAll: true
        default: false
        }
    }
    /// A held key repeats (Undo, Redo and the zoom steps); every other key runs once per press.
    var repeats: Bool { [.undo, .redo, .zoomIn, .zoomOut].contains(self) }
    /// The tool a tool key opens (Erase's depends on the layout: see `performShortcut`).
    var tool: ImagesTool.Inspector? {
        switch self {
        case .toolMove: .move
        case .toolSelection: .selection
        case .toolCrop: .crop
        case .toolPaint: .paint
        case .toolErase: .erase
        case .toolText: .text
        case .toolPaths: .paths
        default: nil
        }
    }
}

/// One key of the table. `key`: the key's character, lowercase, or a name ("backspace" ⌫, "delete" ⌦); `primary` is ⌘.
/// `title`: the English catalog key of its discoverability title; `hidden`: a working alternate that isn't listed.
struct ImagesShortcut: Equatable, Sendable {
    let id: String
    let key: String
    let modifiers: Set<OfficeShortcuts.Modifier>
    let action: ImagesShortcutAction
    let title: String
    var hidden = false
    var scope = "canvas"
}

/// The Photos editor's hardware keyboard (P3 Task 10). Mirrors src/shared/images/shortcuts/cases.json
/// (ImagesKeyCommandsTests keeps them equal); docs/design/images-ios/shortcuts.md lists it. Android twin reads the JSON.
enum ImagesShortcuts {
    static let all: [ImagesShortcut] = [
        .init(id: "tool.move", key: "v", modifiers: [], action: .toolMove, title: "Move"),
        .init(id: "tool.selection", key: "m", modifiers: [], action: .toolSelection, title: "Select"),
        .init(id: "tool.crop", key: "c", modifiers: [], action: .toolCrop, title: "Crop"),
        .init(id: "tool.paint", key: "b", modifiers: [], action: .toolPaint, title: "Brush"),
        .init(id: "tool.erase", key: "e", modifiers: [], action: .toolErase, title: "Erase"),
        .init(id: "tool.text", key: "t", modifiers: [], action: .toolText, title: "Text"),
        .init(id: "tool.paths", key: "p", modifiers: [], action: .toolPaths, title: "Paths"),
        .init(id: "colors.swap", key: "x", modifiers: [], action: .swapColors, title: "Swap colors"),
        .init(id: "edit.undo", key: "z", modifiers: [.primary], action: .undo, title: "Undo"),
        .init(id: "edit.redo", key: "z", modifiers: [.primary, .shift], action: .redo, title: "Redo"),
        .init(id: "zoom.fit", key: "0", modifiers: [.primary], action: .zoomFit, title: "Fit to screen"),
        .init(id: "zoom.actual", key: "1", modifiers: [.primary], action: .zoomActual, title: "Actual size"),
        .init(id: "zoom.in", key: "=", modifiers: [.primary], action: .zoomIn, title: "Zoom in"),
        .init(id: "zoom.in.plus", key: "=", modifiers: [.primary, .shift], action: .zoomIn, title: "Zoom in", hidden: true),
        .init(id: "zoom.out", key: "-", modifiers: [.primary], action: .zoomOut, title: "Zoom out"),
        .init(id: "layer.delete", key: "backspace", modifiers: [], action: .deleteLayer, title: "Delete layer"),
        .init(id: "layer.delete.forward", key: "delete", modifiers: [], action: .deleteLayer, title: "Delete layer", hidden: true),
        .init(id: "layer.duplicate", key: "j", modifiers: [.primary], action: .duplicateLayer, title: "Duplicate layer"),
        .init(id: "select.deselect", key: "d", modifiers: [.primary], action: .deselect, title: "Deselect"),
        .init(id: "select.all", key: "a", modifiers: [.primary], action: .selectAll, title: "Select all")
    ]

    /// The action a press names (a key name as the table spells it), if any.
    static func match(key: String, modifiers: Set<OfficeShortcuts.Modifier>) -> ImagesShortcutAction? {
        all.first { $0.key == key && $0.modifiers == modifiers }?.action
    }
}

// MARK: Outcome and actions

/// What a key does now: nothing (it goes on to the system or the field), taken but running nothing, or run.
enum ImagesKeyOutcome: Equatable, Sendable { case pass, swallow, run }

extension ImagesEditorModel {
    /// Whether the engine's registry offers `id` and enables it now.
    func registryEnabled(_ id: String) -> Bool { commands.first { $0.id == id }?.enabled ?? false }

    /// What `action` does now. `typing`: a text input has the keys (a layer rename, or any field on screen as first
    /// responder) — every key is its own then, so tool letters type and ⌘Z undoes the text. A busy editor swallows its
    /// editing keys; tools, zoom and the colour swap are view state and still run. An open command swallows them too (they
    /// would leave its settings behind), except Undo and Redo; those and the tool keys wait too once the settings hold a change.
    func shortcutOutcome(_ action: ImagesShortcutAction, typing: Bool) -> ImagesKeyOutcome {
        if typing || textEditing { return .pass }
        if action.editing, busy { return .swallow }
        if action.editing, commandSettings != nil, action != .undo, action != .redo { return .swallow }
        if action.tool != nil, formChangeWaits { return .swallow }
        switch action {
        // Undo also clears Adjust's pending values; Redo waits while they are pending.
        case .undo: return canUndoNow ? .run : .pass
        case .redo: return canRedoNow ? .run : .pass
        case .deleteLayer: return deleteTarget == nil ? .pass : .run
        case .duplicateLayer: return menuEnabled(.duplicate) ? .run : .pass
        case .selectAll: return registryEnabled(action.rawValue) ? .run : .pass
        // ⌘D is the system menu's Duplicate too: with nothing to deselect it is still taken (and does nothing), so it
        // never duplicates the layer behind the person's back.
        case .deselect: return registryEnabled(action.rawValue) ? .run : .swallow
        default: return .run
        }
    }

    /// What Delete acts on: a selection's pixels (`edit.clear`, only when the registry has it); else, in Move or the
    /// Layers panel, the active layer (the canvas menu's Delete, which never takes the last layer).
    private enum DeleteTarget { case pixels, layer }
    private var deleteTarget: DeleteTarget? {
        if snapshot.document?.hasSelection == true { return registryEnabled("edit.clear") ? .pixels : nil }
        guard selectedTool == .move || selectedTool == .layers, menuEnabled(.delete) else { return nil }
        return .layer
    }

    /// Runs `action` (its outcome already `.run`). View actions apply at once; engine edits start a task.
    func performShortcut(_ action: ImagesShortcutAction) {
        switch action {
        case .toolErase:
            if layoutMode == .wide {
                if selectedTool != .erase { openTool(.erase) }
            } else if selectedTool == .paint {
                // No Erase tool on compact or tabletop: E toggles Brush's Paint/Erase.
                erasing.toggle()
            } else {
                openTool(.paint)
                erasing = true
            }
        case .toolPaint:
            if selectedTool != .paint { openTool(.paint) }
            erasing = false
        case .toolMove, .toolSelection, .toolCrop, .toolText, .toolPaths:
            if let tool = action.tool, selectedTool != tool { openTool(tool) }
        case .swapColors: swapColors()
        case .zoomFit: zoom = 1; pan = .zero
        case .zoomActual: zoom = ImagesCanvasTools.zoom(after: .percent100, from: zoom, fitScale: fitScale)
        case .zoomIn: zoom = ImagesCanvasTools.zoom(after: .zoomIn, from: zoom, fitScale: fitScale)
        case .zoomOut: zoom = ImagesCanvasTools.zoom(after: .zoomOut, from: zoom, fitScale: fitScale)
        case .undo, .redo, .deleteLayer, .duplicateLayer, .deselect, .selectAll:
            Task { await runShortcut(action) }
        }
    }

    /// The engine edits a shortcut runs, as the bar's Undo / Redo and the canvas menu run them.
    func runShortcut(_ action: ImagesShortcutAction) async {
        switch action {
        case .undo: agentNotice = false; await apply(.undo)
        case .redo: await apply(.redo)
        case .deleteLayer:
            switch deleteTarget {
            case .pixels: await run("edit.clear")
            case .layer: await menuAction(.delete)
            case nil: return
            }
        case .duplicateLayer: await menuAction(.duplicate)
        case .deselect, .selectAll: await run(action.rawValue)
        default: performShortcut(action)
        }
    }
}

// MARK: Host

/// The invisible first responder behind the editor that takes the table's keys (modelled on Slides'
/// `SlidesKeyCommandHost`, whose reclaim rule, presentation check and first-responder lookup it reuses). It never takes
/// the keys from a text input on screen, and offers no key commands while one has them. Return and Esc are left to the
/// open bar (Move's and Crop's apply / cancel, the eyedropper's cancel: P2's `.keyboardShortcut`s).
struct ImagesKeyCommandHost: UIViewRepresentable {
    let model: ImagesEditorModel
    /// A counter the editor bumps when the host may have lost the first responder (a sheet closed, a rename ended,
    /// the scene became active, the canvas was touched).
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
        var model: ImagesEditorModel?
        var reclaimed = 0
        /// Edit › Undo / Redo and ⌘Z reach the engine's history through this, never the window's undo stack (whose
        /// stale text-field actions would otherwise enable Undo or be undone when the engine has nothing to undo).
        private lazy var engineUndo = EngineUndoManager(enabled: { [weak self] id in
            guard let model = self?.model else { return false }
            return id == "edit.redo" ? model.canRedoNow : model.canUndoNow
        }) { [weak self] id in
            self?.perform(id == "edit.redo" ? .redo : .undo, via: .standardAction) ?? false
        }

        override var canBecomeFirstResponder: Bool { true }
        override var undoManager: UndoManager? { engineUndo }
        /// No on-screen keyboard of its own. On iOS 27, presenting a SwiftUI Menu (the Layers panel's Blend, its +) while
        /// this view holds the keys made UIKit raise the software keyboard, though the view is no text input and offers no
        /// input view: probes showed it stays first responder throughout (no resign, become or reclaim) with nil input
        /// views, so the trigger is inside UIKit's keyboard placement. An empty input view keeps that keyboard down;
        /// hardware keys (keyCommands, pressesBegan) don't depend on it. Images only: Slides' host was not seen doing it.
        private let noKeyboard = UIView(frame: .zero)
        override var inputView: UIView? { noKeyboard }

        override init(frame: CGRect) {
            super.init(frame: frame)
            // With a hardware keyboard the empty input view could still bring the shortcuts bar: it has nothing to show.
            inputAssistantItem.leadingBarButtonGroups = []
            inputAssistantItem.trailingBarButtonGroups = []
            // The Text panel's (or any) on-screen keyboard went away: take the keys back unless a field on screen keeps them.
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

        override var keyCommands: [UIKeyCommand]? { typing ? [] : Self.shortcutKeyCommands() }

        /// One UIKeyCommand per key of the table but ⌦ (UIKit's inputDelete is ⌫'s "\u{8}", so no key command names
        /// forward delete; `pressesBegan` reads it): localized title and discoverabilityTitle (alternates are hidden and
        /// have none), `propertyList` = the action's raw value.
        static func shortcutKeyCommands() -> [UIKeyCommand] {
            ImagesShortcuts.all.filter { $0.key != "delete" }.map { item in
                let title = item.hidden ? "" : String(localized: String.LocalizationValue(item.title))
                let command = UIKeyCommand(title: title, action: #selector(performImagesShortcut(_:)), input: input(item.key),
                                           modifierFlags: OfficeKeyCommands.flags(item.modifiers), propertyList: item.action.rawValue,
                                           attributes: item.hidden ? [.hidden] : [])
                command.discoverabilityTitle = item.hidden ? nil : title
                command.wantsPriorityOverSystemBehavior = true
                command.repeatBehavior = item.action.repeats ? .repeatable : .nonRepeatable
                return command
            }
        }

        /// The key command input for a table key name (Sheets' mapping: "backspace" is ⌫).
        static func input(_ key: String) -> String { SheetGridView.input(key) }

        /// A text input has the keys: the model's (a layer rename) or any text input on screen as first responder.
        private var typing: Bool { model?.textEditing == true || textInputHasTheKeys }

        private var textInputHasTheKeys: Bool {
            guard let current = SlidesFirstResponder.current, current !== self, current is UIKeyInput else { return false }
            return SlidesKeyCommandHost.holder(current, host: self, window: window) == .onScreen
        }

        func outcome(_ action: ImagesShortcutAction) -> ImagesKeyOutcome {
            guard let model else { return .pass }
            return model.shortcutOutcome(action, typing: textInputHasTheKeys)
        }

        /// How an action reached the host: its key command (or a raw press), or a standard action (the iPadOS main
        /// menu's Edit items, which may deliver the same press a second time).
        enum Path: Equatable { case keyCommand, standardAction }

        /// Whether a delivery is the same press arriving again by the other path (Slides' ruling: one press runs once).
        static func isSecondDelivery(_ action: ImagesShortcutAction, via path: Path,
                                     last: (action: ImagesShortcutAction, path: Path, time: TimeInterval)?, now: TimeInterval) -> Bool {
            guard let last, last.path != path, sharesKey(last.action, action) else { return false }
            return now - last.time < 0.25
        }

        /// Two actions one press can deliver: the same action, or ⌘D's Deselect (its key command) and the system menu's
        /// Duplicate (its standard action, also ⌘D).
        static func sharesKey(_ a: ImagesShortcutAction, _ b: ImagesShortcutAction) -> Bool {
            a == b || Set([a, b]) == [.deselect, .duplicateLayer]
        }

        private var lastRun: (action: ImagesShortcutAction, path: Path, time: TimeInterval)?

        /// Runs `action` as `outcome` says; true when the key is taken (run, dropped as a second delivery, or swallowed
        /// while busy).
        @discardableResult func perform(_ action: ImagesShortcutAction, via path: Path = .keyCommand) -> Bool {
            let outcome = outcome(action)
            guard outcome != .pass else { return false }
            // A swallowed press counts too: ⌘D taken with nothing to deselect must not come back as the menu's Duplicate.
            let now = ProcessInfo.processInfo.systemUptime
            if Self.isSecondDelivery(action, via: path, last: lastRun, now: now) { return true }
            lastRun = (action, path, now)
            if outcome == .run { model?.performShortcut(action) }
            return true
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(performImagesShortcut(_:)) {
                guard let raw = (sender as? UICommand)?.propertyList as? String, let item = ImagesShortcutAction(rawValue: raw) else { return false }
                return outcome(item) != .pass
            }
            if let item = Self.action(forStandardAction: action) { return outcome(item) != .pass }
            return super.canPerformAction(action, withSender: sender)
        }

        /// Undo and Redo stop here while the host has the keys: with nothing to undo the search ends (the menu item is
        /// disabled) instead of walking on to a responder that would offer the window's undo stack.
        override func target(forAction action: Selector, withSender sender: Any?) -> Any? {
            if let item = Self.action(forStandardAction: action), item == .undo || item == .redo, model?.textEditing != true {
                return outcome(item) == .pass ? nil : self
            }
            return super.target(forAction: action, withSender: sender)
        }

        /// The shortcut a standard action stands for (the iPadOS main menu's Edit items for the same keys).
        static func action(forStandardAction action: Selector) -> ImagesShortcutAction? {
            switch action {
            case #selector(HostView.undo(_:)): .undo
            case #selector(HostView.redo(_:)): .redo
            case #selector(UIResponderStandardEditActions.selectAll(_:)): .selectAll
            case #selector(UIResponderStandardEditActions.delete(_:)): .deleteLayer
            // The system menu's Edit › Duplicate (⌘D there): the layer, never Deselect (⌘D's key command here).
            case #selector(UIResponderStandardEditActions.duplicate(_:)): .duplicateLayer
            default: nil
            }
        }

        @objc func performImagesShortcut(_ sender: Any?) {
            guard let raw = (sender as? UICommand)?.propertyList as? String, let action = ImagesShortcutAction(rawValue: raw) else { return }
            perform(action)
        }

        // Edit › Undo / Redo / Select All / Delete, answered here before SwiftUI's hosting view offers its own.
        @objc func undo(_ sender: Any?) { perform(.undo, via: .standardAction) }
        @objc func redo(_ sender: Any?) { perform(.redo, via: .standardAction) }
        override func selectAll(_ sender: Any?) { perform(.selectAll, via: .standardAction) }
        override func delete(_ sender: Any?) { perform(.deleteLayer, via: .standardAction) }
        override func duplicate(_ sender: Any?) { perform(.duplicateLayer, via: .standardAction) }

        /// ⌦ (no key command can name it), and a ⌘ chord no key command claimed (the simulator can deliver ⌘Z only
        /// this way).
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var handled = false
            for press in presses {
                guard let key = press.key, var name = SlidesKeyCommandHost.HostView.name(key) else { continue }
                var modifiers = SlidesKeyCommandHost.HostView.modifiers(key.modifierFlags)
                // ⌘+ is ⇧⌘= on the keyboards that type + with Shift (the table's spelling).
                if name == "+" { name = "="; modifiers.insert(.shift) }
                guard modifiers.contains(.primary) || (name == "delete" && modifiers.isEmpty),
                      let action = ImagesShortcuts.match(key: name, modifiers: modifiers) else { continue }
                handled = perform(action) || handled
            }
            if !handled { super.pressesBegan(presses, with: event) }
        }

        // MARK: Reclaim

        /// Takes the first responder after `delay` once nothing is presented over the editor (Slides' rule); while
        /// something is, it looks again `tries` more times, 0.1 s apart. A text input on screen keeps the keys.
        func reclaim(after delay: TimeInterval = 0.1, tries: Int = 10) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let window else { return }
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

extension EnvironmentValues {
    /// Asks the Photos key host to take the keys back (the editor bumps its reclaim counter); the canvas calls it on a touch.
    @Entry var imagesReclaimKeys: () -> Void = {}
}
