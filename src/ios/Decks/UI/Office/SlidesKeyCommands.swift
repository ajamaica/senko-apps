import SwiftUI
import UIKit

/// The Slides editor's hardware keyboard (spec §5.3; S3 rulings 1–7, 14, 21, 22): the SlideCommand table
/// (`OfficeShortcuts.slides`) as key commands on an invisible first responder behind the canvas, listed in the iPad's ⌘-hold
/// overlay. The keys the iPadOS main menu also binds (⌘C/X/V/A/D, ⌫, ⌘B/I/U, ⌘Z/⇧⌘Z) can arrive as its standard actions,
/// which the host answers too; one press runs once, a held ⌘Z or arrow repeats (`SlideKeys.runs`), and while a task runs a
/// key the editor would take is swallowed (`SlideKeys.outcome`).
///
/// No timer (S2 carry): the host takes the first responder when the editor appears and looks again whenever something may
/// have taken it — DeckScreen bumps `reclaim` when a presentation closes, a revision lands, the scene becomes active or the
/// canvas is touched while something else holds the keys, and the host looks 0.3 s after it is asked to resign. It never
/// takes the keys from a text input on screen (speaker notes, a rename field), treats one off screen as free, and waits
/// while a presentation blocks the editor (`blocks`: a sheet still leaving gets 10 looks, 0.1 s apart;
/// the phone's Aa at its undimmed detent doesn't block). The keyboard focus belongs to the user: the host moves it to
/// itself only from nothing or from an item off screen, so with Full Keyboard Access the control UIKit gives the focus
/// back to after a sheet keeps it.
struct SlidesKeyCommandHost: UIViewRepresentable {
    let model: DeckModel
    /// A counter DeckScreen bumps when the editor may have lost the first responder.
    var reclaim: Int
    /// A reclaim looked and nothing at all is presented over the editor (DeckScreen's backstop for the Aa sheet's flag).
    var nothingPresented: () -> Void = {}

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.model = model
        view.nothingPresented = nothingPresented
        view.isAccessibilityElement = false
        view.reclaimed = reclaim
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        view.model = model
        view.nothingPresented = nothingPresented
        if view.reclaimed != reclaim {
            view.reclaimed = reclaim
            view.reclaim()
        }
    }

    /// Where whatever holds the keys (the first responder) or the focus is.
    enum Holder: Equatable { case none, host, onScreen, offScreen }

    /// One look of a reclaim.
    enum Step: Equatable {
        /// Something is presented over the editor (a sheet still leaving) or the window isn't key: look again shortly.
        case wait
        /// A text input on screen has the keys: leave them.
        case stop
        /// Take the first responder, then the focus as `wantsFocus` allows.
        case become
        /// The host has the first responder: the focus as `wantsFocus` allows.
        case focus
    }

    /// The reclaim rule (S2 final review N2). `textInput`: where the first responder is when it's a text input other than
    /// the host, else `.none`.
    static func step(isFirstResponder: Bool, textInput: Holder, presented: Bool, keyWindow: Bool) -> Step {
        if presented || !keyWindow { return .wait }
        if isFirstResponder { return .focus }
        return textInput == .onScreen ? .stop : .become
    }

    /// Whether what is presented over the editor keeps the keys from it (ruling 14; pre-flight D12): anything modal, or a
    /// presentation still coming or going. A sheet resting at its largest undimmed detent (the phone's Aa at 360 pt,
    /// `.presentationBackgroundInteraction(.enabled(upThrough:))`) leaves the canvas usable, so it doesn't.
    static func blocks(_ presented: UIViewController?) -> Bool {
        guard let presented else { return false }
        if presented.isBeingPresented || presented.isBeingDismissed { return true }
        guard let sheet = presented.sheetPresentationController, let undimmed = sheet.largestUndimmedDetentIdentifier else { return true }
        return (sheet.selectedDetentIdentifier ?? sheet.detents.first?.identifier) != undimmed
    }

    /// The host takes the keyboard focus only from nothing or an item off screen (Full Keyboard Access, S2 carry).
    static func wantsFocus(_ focused: Holder) -> Bool { focused == .none || focused == .offScreen }

    /// Where `item` is: nothing, the host, a view visible in `window`, or anything else (off screen, hidden, in another
    /// window). A focus item that isn't a view (SwiftUI's) counts as on screen: the user chose it.
    static func holder(_ item: AnyObject?, host: UIView, window: UIWindow?) -> Holder {
        guard let item else { return .none }
        if item === host { return .host }
        guard let view = item as? UIView else { return .onScreen }
        guard let window, view.window === window, !view.isHidden, view.alpha > 0.01 else { return .offScreen }
        return view.convert(view.bounds, to: window).intersects(window.bounds) ? .onScreen : .offScreen
    }

    final class HostView: UIView {
        var model: DeckModel?
        var reclaimed = 0
        /// Called when a reclaim looks and nothing at all is presented over the editor (DeckScreen's Aa backstop).
        var nothingPresented: () -> Void = {}
        /// Edit › Undo / Redo reach the deck's undo manager as the main menu's path.
        private lazy var deckUndo = EngineUndoManager(enabled: { [weak self] id in self?.model?.enabled(id) == true }) { [weak self] id in
            self?.perform(id == "edit.redo" ? .redo : .undo, via: .standardAction) ?? false
        }
        /// Set while the host asks for the focus itself, so `canBecomeFocused` lets it take it from an off-screen item.
        private var claimingFocus = false

        override var canBecomeFirstResponder: Bool { true }
        override var undoManager: UndoManager? { deckUndo }
        /// The focus system's item too (iPadOS sends menu shortcuts to the focused item's chain first), but only while
        /// nothing else has the focus or the host is claiming it: Tab never lands on this invisible view.
        override var canBecomeFocused: Bool {
            guard let focus = UIFocusSystem.focusSystem(for: self) else { return true }
            return Self.canFocus(focused: focus.focusedItem, host: self, claiming: claimingFocus)
        }

        /// `canBecomeFocused`'s rule, given what the focus system has.
        static func canFocus(focused: AnyObject?, host: AnyObject, claiming: Bool) -> Bool {
            claiming || focused == nil || focused === host
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            focusEffect = nil
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { reclaim() }
        }

        /// Something is taking the first responder (a text field, a web view): look again once it has settled.
        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned, window != nil { reclaim(after: 0.3) }
            return resigned
        }

        // MARK: Keys

        override var keyCommands: [UIKeyCommand]? { Self.slideKeyCommands() }

        /// One UIKeyCommand per iOS key of the table: localized title and discoverabilityTitle (hidden alternates have
        /// none), `propertyList` = the command's raw value; held keys repeat only for nudges, Undo and Redo.
        static func slideKeyCommands() -> [UIKeyCommand] {
            // UIKit's inputDelete is "\u{8}", ⌫'s own input, so the table's hidden "delete" alternate would repeat ⌫'s key
            // command; it is dropped here. ⌦ (forward delete) reaches the host through `pressesBegan` instead (S4 carry;
            // ruling 15).
            var seen = Set<String>()
            return OfficeShortcuts.slides.flatMap { shortcut in
                shortcut.keys.filter { $0.platforms.contains("ios") }.map { key in
                    let title = key.hidden ? "" : SlideKeys.title(shortcut.command)
                    let command = UIKeyCommand(title: title, action: action(for: shortcut.command), input: input(key.key),
                                               modifierFlags: OfficeKeyCommands.flags(key.modifiers), propertyList: shortcut.command.rawValue,
                                               attributes: key.hidden ? [.hidden] : [])
                    command.discoverabilityTitle = key.hidden ? nil : title
                    command.wantsPriorityOverSystemBehavior = true
                    command.repeatBehavior = SlideKeys.repeats(shortcut.command) ? .repeatable : .nonRepeatable
                    return command
                }
            }.filter { seen.insert("\($0.input ?? "") \($0.modifierFlags.rawValue)").inserted }
        }

        /// The key command input for a table key name: Sheets' mapping (`SheetGridView.input`: enter, delete, backspace,
        /// the arrows), plus F5, which only Slides uses (pre-flight D6: one mapping, not a copy).
        static func input(_ key: String) -> String { key == "f5" ? UIKeyCommand.f5 : SheetGridView.input(key) }

        /// The clipboard keys and ⌘A use the standard actions, as Sheets' grid does (a paste the system starts reads the
        /// clipboard without the Allow Paste question).
        private static func action(for command: OfficeShortcuts.SlideCommand) -> Selector {
            switch command {
            case .cut: #selector(UIResponderStandardEditActions.cut(_:))
            case .copy: #selector(UIResponderStandardEditActions.copy(_:))
            case .paste: #selector(UIResponderStandardEditActions.paste(_:))
            case .selectAll: #selector(UIResponderStandardEditActions.selectAll(_:))
            default: #selector(performSlideShortcut(_:))
            }
        }

        /// The command a standard action stands for (the main menu's Edit and Format items, a context menu's Paste).
        static func command(forStandardAction action: Selector) -> OfficeShortcuts.SlideCommand? {
            switch action {
            case #selector(UIResponderStandardEditActions.cut(_:)): .cut
            case #selector(UIResponderStandardEditActions.copy(_:)): .copy
            case #selector(UIResponderStandardEditActions.paste(_:)): .paste
            case #selector(UIResponderStandardEditActions.selectAll(_:)): .selectAll
            case #selector(UIResponderStandardEditActions.delete(_:)): .delete
            case #selector(UIResponderStandardEditActions.duplicate(_:)): .duplicate
            case #selector(UIResponderStandardEditActions.toggleBoldface(_:)): .bold
            case #selector(UIResponderStandardEditActions.toggleItalics(_:)): .italic
            case #selector(UIResponderStandardEditActions.toggleUnderline(_:)): .underline
            case #selector(HostView.undo(_:)): .undo
            case #selector(HostView.redo(_:)): .redo
            default: nil
            }
        }

        /// A press's table name for `pressesBegan`: a ⌘ chord by its character, Return as "enter", and ⌦ (forward delete)
        /// as "delete". UIKit's inputDelete is ⌫'s "\u{8}", so no key command can name ⌦ (S4 carry; ruling 15).
        static func pressName(keyCode: UIKeyboardHIDUsage, characters: String) -> String? {
            if keyCode == .keyboardReturnOrEnter || keyCode == .keypadEnter { return "enter" }
            if keyCode == .keyboardDeleteForward { return "delete" }
            let characters = characters.lowercased()
            return characters.isEmpty ? nil : characters
        }

        static func name(_ key: UIKey) -> String? { pressName(keyCode: key.keyCode, characters: key.charactersIgnoringModifiers) }

        /// One press `pressesBegan` read: a ⌘ chord, or an unmodified ⌦, runs its table command as its key command would.
        @discardableResult func press(_ name: String, _ modifiers: Set<OfficeShortcuts.Modifier>) -> Bool {
            guard modifiers.contains(.primary) || (name == "delete" && modifiers.isEmpty),
                  let command = OfficeShortcuts.matchSlide(key: name, modifiers: modifiers, platform: "ios") else { return false }
            return perform(command, via: .keyCommand)
        }

        /// The table modifiers for UIKit's flags: the inverse of `OfficeKeyCommands.flags`, derived from it (pre-flight D6).
        static func modifiers(_ flags: UIKeyModifierFlags) -> Set<OfficeShortcuts.Modifier> {
            Set([OfficeShortcuts.Modifier.primary, .shift, .alt, .control].filter { flags.contains(OfficeKeyCommands.flags([$0])) })
        }

        /// How a command reached the host: its key command (a held key repeats this way; a raw ⌘ press counts as one too),
        /// or a standard action (the main menu, Edit › Undo through the undo manager, a context menu's Paste).
        enum Path: Equatable { case keyCommand, standardAction }

        /// Whether a delivery is a held key's repeat (ruling 21). UIKit doesn't mark repeats, so: a repeating command (the
        /// nudges, Undo, Redo) arriving by its key command again right after its key command ran is the key still held. A
        /// delivery by the other path is the same press's second delivery. One-shot key commands are `.nonRepeatable`, so
        /// UIKit never repeats them, and a second one is a new press.
        static func isRepeat(_ command: OfficeShortcuts.SlideCommand, via path: Path,
                             last: (command: OfficeShortcuts.SlideCommand, path: Path)?) -> Bool {
            SlideKeys.repeats(command) && path == .keyCommand && last?.command == command && last?.path == .keyCommand
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(performSlideShortcut(_:)) {
                guard let raw = (sender as? UICommand)?.propertyList as? String, let command = OfficeShortcuts.SlideCommand(rawValue: raw) else { return false }
                return outcome(command) != .pass
            }
            if let command = Self.command(forStandardAction: action) { return outcome(command) != .pass }
            return super.canPerformAction(action, withSender: sender)
        }

        @objc func performSlideShortcut(_ sender: Any?) {
            guard let raw = (sender as? UICommand)?.propertyList as? String, let command = OfficeShortcuts.SlideCommand(rawValue: raw) else { return }
            perform(command, via: .keyCommand)
        }

        override func cut(_ sender: Any?) { perform(.cut, via: .standardAction) }
        override func copy(_ sender: Any?) { perform(.copy, via: .standardAction) }
        override func paste(_ sender: Any?) { perform(.paste, via: .standardAction) }
        override func selectAll(_ sender: Any?) { perform(.selectAll, via: .standardAction) }
        override func delete(_ sender: Any?) { perform(.delete, via: .standardAction) }
        override func duplicate(_ sender: Any?) { perform(.duplicate, via: .standardAction) }
        override func toggleBoldface(_ sender: Any?) { perform(.bold, via: .standardAction) }
        override func toggleItalics(_ sender: Any?) { perform(.italic, via: .standardAction) }
        override func toggleUnderline(_ sender: Any?) { perform(.underline, via: .standardAction) }
        // Edit › Undo / Redo's actions, answered here before SwiftUI's hosting view offers the window's undo manager.
        @objc func undo(_ sender: Any?) { perform(.undo, via: .standardAction) }
        @objc func redo(_ sender: Any?) { perform(.redo, via: .standardAction) }

        /// A ⌘ chord no key command or menu claimed (the iPad simulator can deliver ⌘Z only this way), or ⌦. Arrows and ⌫
        /// always come as key commands.
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var handled = false
            for press in presses {
                guard let key = press.key, let name = Self.name(key) else { continue }
                handled = self.press(name, Self.modifiers(key.modifierFlags)) || handled
            }
            if !handled { super.pressesBegan(presses, with: event) }
        }

        /// What `command` does now: SlideKeys.outcome with the model's selection, enabled commands and busy flag. While a
        /// text input on screen is being edited (the text editor, the speaker notes) every key is its own, so ⌫ deletes
        /// text and never the selected box (ruling 14; Task 1 review carry), even if a key reaches the host by the focus
        /// system's chain. F5, ⌘↩ and ⌘⇧↩ pass too: while typing, the field and the system own every chord (ruling (c)).
        func outcome(_ command: OfficeShortcuts.SlideCommand) -> SlideKeys.Outcome {
            guard let model, !textInputHasTheKeys else { return .pass }
            return SlideKeys.outcome(command, format: model.selectionFormat, slide: model.currentSlide,
                                     enabled: model.enabledCommands, busy: model.busy)
        }

        /// A text input other than the host is the first responder and on screen (one off screen is free).
        private var textInputHasTheKeys: Bool {
            guard let current = SlidesFirstResponder.current, current !== self, current is UIKeyInput else { return false }
            return SlidesKeyCommandHost.holder(current, host: self, window: window) == .onScreen
        }

        /// The last run, so one press delivered by two paths runs once and a held key's repeat is recognised.
        private var lastRun: (command: OfficeShortcuts.SlideCommand, path: Path, time: TimeInterval)?

        /// Runs `command` as `outcome` says; true when the key is taken (run, dropped as a second delivery, or swallowed
        /// while busy), false when it does nothing now.
        @discardableResult func perform(_ command: OfficeShortcuts.SlideCommand, via path: Path = .keyCommand) -> Bool {
            switch outcome(command) {
            case .pass: return false
            case .swallow: return true
            case .run(let action):
                guard let model else { return false }
                let now = ProcessInfo.processInfo.systemUptime
                let isRepeat = Self.isRepeat(command, via: path, last: lastRun.map { (command: $0.command, path: $0.path) })
                let sinceLast = lastRun.flatMap { $0.command == command ? now - $0.time : nil }
                guard SlideKeys.runs(command, repeat: isRepeat, sinceLast: sinceLast) else { return true }
                lastRun = (command, path, now)
                switch action {
                case .run(let id, let params): Task { await model.command(id, params) }
                case .play: Task { await model.show("start") }
                }
                return true
            }
        }

        // MARK: Reclaim

        /// Takes the first responder (and the focus as `wantsFocus` allows) after `delay`, once nothing is presented over
        /// the editor; while something is, it looks again `tries` more times, 0.1 s apart.
        func reclaim(after delay: TimeInterval = 0.1, tries: Int = 10) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let window else { return }
                if presentsNothing { nothingPresented() }
                let current = SlidesFirstResponder.current
                let textInput: SlidesKeyCommandHost.Holder = current is UIKeyInput && current !== self
                    ? SlidesKeyCommandHost.holder(current, host: self, window: window) : .none
                switch SlidesKeyCommandHost.step(isFirstResponder: isFirstResponder, textInput: textInput,
                                                 presented: SlidesKeyCommandHost.blocks(hostingController?.presentedViewController),
                                                 keyWindow: window.isKeyWindow) {
                case .wait: if tries > 0 { reclaim(tries: tries - 1) }
                case .stop: return
                case .become: if becomeFirstResponder() { takeFocus() }
                case .focus: takeFocus()
                }
            }
        }

        private func takeFocus() {
            guard let system = UIFocusSystem.focusSystem(for: self),
                  SlidesKeyCommandHost.wantsFocus(SlidesKeyCommandHost.holder(system.focusedItem, host: self, window: window)) else { return }
            claimingFocus = true
            defer { claimingFocus = false }
            system.requestFocusUpdate(to: self)
            system.updateFocusIfNeeded()
        }

        /// Nothing at all is presented over the editor: its outermost containing controller (the window's root, or the
        /// cover Documents › Slides presents) presents nothing, so no sheet is up, coming or still leaving.
        private var presentsNothing: Bool {
            guard var controller = hostingController else { return false }
            while let parent = controller.parent { controller = parent }
            return controller.presentedViewController == nil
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

/// The app's current first responder (the nil-targeted action trick).
@MainActor
enum SlidesFirstResponder {
    private static weak var found: UIResponder?

    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.slidesReportFirstResponder), to: nil, from: nil, for: nil)
        return found
    }

    fileprivate static func report(_ responder: UIResponder) { found = responder }
}

extension UIResponder {
    @objc fileprivate func slidesReportFirstResponder() { SlidesFirstResponder.report(self) }
}

extension EnvironmentValues {
    /// Asks the Slides key host to take the keys back (DeckScreen bumps its `keyReclaim`); the canvas calls it on a touch.
    @Entry var slidesReclaimKeys: () -> Void = {}
}
