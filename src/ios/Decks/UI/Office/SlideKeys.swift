import Foundation

/// What each Slides shortcut does (spec §5.3; S3 plan rulings 3–7, 21, 22): the catalog command and its params for the
/// selection; swallowed while a task runs; or not taken when the key does nothing now (an arrow keeps moving the keyboard
/// focus). `enabled` is the engine's enabled command ids in the last snapshot (`DeckModel.enabledCommands`), `busy`
/// whether a task runs. Pure; pinned by src/shared/decks/ui/shortcuts.json `perform` and `deliveries`.
/// Android twin: decks/office/SlideKeys.kt.
enum SlideKeys {
    enum Action: Equatable {
        /// `DeckModel.command(id, params)`.
        case run(String, [String: DeckValue])
        /// Play from Start (`DeckModel.show("start")`).
        case play
    }

    /// What a key does now.
    enum Outcome: Equatable {
        case run(Action)
        /// Taken and dropped: it would run something, but a task is running (ruling 22). It never reaches the focus
        /// system or the system's own shortcuts.
        case swallow
        /// Not taken: the key does nothing now, so it keeps its system meaning.
        case pass
    }

    /// Points per nudge: an arrow 1, with Shift 10 (ruling 3).
    static let nudge = 1.0
    static let farNudge = 10.0

    /// Seconds within which a second, non-repeat delivery of the same command is the same press (ruling 21).
    static let duplicateWindow: TimeInterval = 0.05

    /// The selections whose text state the ribbon shows: B / I / U format these only (ruling 7).
    private static let formats: Set<SlideSelectionFormat.Kind> = [.text, .shape, .table]

    /// What `command` would run for the selection, whatever the engine has enabled (the catalog test reads this).
    static func intent(_ command: OfficeShortcuts.SlideCommand, format: SlideSelectionFormat, slide: Int) -> Action? {
        let object = format.kind != .none
        switch command {
        case .bold: return formats.contains(format.kind) ? .run("format.bold", ["on": .bool(!format.bold)]) : nil
        case .italic: return formats.contains(format.kind) ? .run("format.italic", ["on": .bool(!format.italic)]) : nil
        case .underline: return formats.contains(format.kind) ? .run("format.underline", ["on": .bool(!format.underline)]) : nil
        case .cut: return .run("edit.cut", [:])
        case .copy: return .run("edit.copy", [:])
        case .paste: return .run("edit.paste", [:])
        case .duplicate: return .run(object ? "edit.duplicate" : "slide.duplicate", [:])
        case .undo: return .run("edit.undo", [:])
        case .redo: return .run("edit.redo", [:])
        case .selectAll: return .run("edit.selectAll", [:])
        case .delete: return object ? .run("edit.delete", [:]) : nil
        case .nudgeLeft, .nudgeRight, .nudgeUp, .nudgeDown, .nudgeLeftFar, .nudgeRightFar, .nudgeUpFar, .nudgeDownFar:
            guard object, format.kind != .text, let step = offset(command) else { return nil }
            return .run("arrange.nudge", ["dx": .number(step.dx), "dy": .number(step.dy)])
        case .group: return .run("arrange.group", [:])
        case .ungroup: return .run("arrange.ungroup", [:])
        case .newSlide: return .run("slide.new", ["at": .number(Double(slide + 1))])
        case .play: return .play
        }
    }

    /// `intent` when the engine has its command enabled (Play needs nothing); nil otherwise.
    static func action(_ command: OfficeShortcuts.SlideCommand, format: SlideSelectionFormat, slide: Int, enabled: Set<String>) -> Action? {
        switch intent(command, format: format, slide: slide) {
        case .run(let id, let params)?: enabled.contains(id) ? .run(id, params) : nil
        case .play?: .play
        case nil: nil
        }
    }

    /// Run it; swallow it while a task runs (it would run when idle); or pass it on (ruling 22).
    static func outcome(_ command: OfficeShortcuts.SlideCommand, format: SlideSelectionFormat, slide: Int, enabled: Set<String>, busy: Bool) -> Outcome {
        guard let action = action(command, format: format, slide: slide, enabled: enabled) else { return .pass }
        return busy ? .swallow : .run(action)
    }

    /// A nudge's step in points; nil for every other command.
    static func offset(_ command: OfficeShortcuts.SlideCommand) -> (dx: Double, dy: Double)? {
        switch command {
        case .nudgeLeft: (-nudge, 0)
        case .nudgeRight: (nudge, 0)
        case .nudgeUp: (0, -nudge)
        case .nudgeDown: (0, nudge)
        case .nudgeLeftFar: (-farNudge, 0)
        case .nudgeRightFar: (farNudge, 0)
        case .nudgeUpFar: (0, -farNudge)
        case .nudgeDownFar: (0, farNudge)
        default: nil
        }
    }

    /// A held key repeats only for the nudges, Undo and Redo (Sheets' rule); the rest run once per press.
    static func repeats(_ command: OfficeShortcuts.SlideCommand) -> Bool {
        offset(command) != nil || command == .undo || command == .redo
    }

    /// Whether one delivery of `command` runs (ruling 21; Docs' OfficeKeyCommands.run never drops a held ⌘Z). A held
    /// key's repeat runs only for a repeating command and is never taken for a duplicate. A delivery that isn't a repeat,
    /// within `duplicateWindow` of the last run of the same command, is the same press arriving by a second path (the key
    /// command and the main menu's action) and is dropped. `sinceLast`: seconds since `command` last ran; nil if it hasn't.
    static func runs(_ command: OfficeShortcuts.SlideCommand, repeat isRepeat: Bool, sinceLast: TimeInterval?) -> Bool {
        if isRepeat { return repeats(command) }
        guard let sinceLast else { return true }
        return sinceLast >= duplicateWindow
    }

    /// The localized title (the ⌘-hold overlay): the menu item's or button's own word where there is one.
    static func title(_ command: OfficeShortcuts.SlideCommand) -> String {
        switch command {
        case .bold: AppLocalized("Bold")
        case .italic: AppLocalized("Italic")
        case .underline: AppLocalized("Underline")
        case .cut: AppLocalized("Cut")
        case .copy: AppLocalized("Copy")
        case .paste: AppLocalized("Paste")
        case .duplicate: AppLocalized("Duplicate (object)")
        case .undo: AppLocalized("Undo")
        case .redo: AppLocalized("Redo")
        case .selectAll: AppLocalized("Select All")
        case .delete: AppLocalized("Delete")
        case .nudgeLeft: AppLocalized("Nudge Left")
        case .nudgeRight: AppLocalized("Nudge Right")
        case .nudgeUp: AppLocalized("Nudge Up")
        case .nudgeDown: AppLocalized("Nudge Down")
        case .nudgeLeftFar: AppLocalized("Nudge Left ×10")
        case .nudgeRightFar: AppLocalized("Nudge Right ×10")
        case .nudgeUpFar: AppLocalized("Nudge Up ×10")
        case .nudgeDownFar: AppLocalized("Nudge Down ×10")
        case .group: AppLocalized("Group (arrange)")
        case .ungroup: AppLocalized("Ungroup")
        case .newSlide: AppLocalized("New Slide")
        case .play: AppLocalized("Play from Start")
        }
    }
}
