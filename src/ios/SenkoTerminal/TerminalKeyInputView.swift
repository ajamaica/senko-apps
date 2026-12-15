import SwiftUI
import UIKit

/// Invisible keyboard capture for the terminal: turns software and hardware
/// keys, input-method commits and paste into bytes for the guest.
///
/// Its text document is only the current input-method composition, which is
/// kept here and never sent until committed. It reports no caret geometry, so
/// the candidate window is placed by the system.
final class TerminalKeyInputView: UIView, UITextInput {
    var onInput: ((Data) -> Void)?
    var onPaste: (() -> Void)?
    /// Text a keyboard inserts in one go that holds a line break or a control
    /// character (a third-party keyboard's clipboard, AutoFill): it goes
    /// through the host's paste path (its filter and paste brackets), never
    /// typed as keystrokes. With no host it is dropped.
    var onPasteText: ((String) -> Void)?
    /// Called when sticky Ctrl was used up by text input.
    var onCtrlConsumed: (() -> Void)?
    /// Sticky Ctrl from the accessory bar: the next letter is sent as its
    /// control code. The host owns the state: it is told through
    /// `onCtrlConsumed` and turns it off.
    var ctrlActive = false
    var applicationCursorKeys = false
    /// When set, read at key time instead of `applicationCursorKeys`.
    var cursorKeyMode: (() -> Bool)?
    /// Whether this view should hold keyboard focus. Applied when it changes
    /// and when the view joins a window.
    var wantsFocus = false {
        didSet { if wantsFocus != oldValue { applyFocus() } }
    }

    // MARK: Text traits

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .default
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var returnKeyType: UIReturnKeyType = .default

    // MARK: Composition

    private var marked: String?
    private var markedSelection = NSRange(location: 0, length: 0)
    weak var inputDelegate: UITextInputDelegate?
    lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    var markedTextStyle: [NSAttributedString.Key: Any]?

    /// Hardware keys this view handled itself, so their release is not
    /// forwarded either, and the repeat timer for a held one.
    private var handledKeys: Set<UIKeyboardHIDUsage> = []
    private var repeatTimer: Timer?
    static let repeatDelay: TimeInterval = 0.4
    static let repeatInterval: TimeInterval = 0.05

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyFocus()
        if window == nil { stopRepeat() }
    }

    private func applyFocus() {
        guard window != nil else { return }
        if wantsFocus, !isFirstResponder {
            becomeFirstResponder()
        } else if !wantsFocus, isFirstResponder {
            resignFirstResponder()
        }
    }

    /// Re-takes focus if it should have it (after another view took it).
    func refocus() {
        guard wantsFocus, window != nil, !isFirstResponder else { return }
        becomeFirstResponder()
    }

    private func send(_ bytes: [UInt8]) {
        onInput?(Data(bytes))
    }

    private var cursorKeysApplication: Bool { cursorKeyMode?() ?? applicationCursorKeys }

    // MARK: UIKeyInput

    var hasText: Bool { true }

    func insertText(_ text: String) {
        if marked != nil { clearComposition() }
        deliver(text)
    }

    /// Committed text, through sticky Ctrl.
    private func deliver(_ text: String) {
        guard !text.isEmpty else { return }
        if Self.isPastedInsertion(text) {
            onPasteText?(text)
            return
        }
        if ctrlActive {
            onCtrlConsumed?()
            if let first = text.unicodeScalars.first, let code = TerminalKeyEncoder.control(first) {
                send([code])
                return
            }
        }
        onInput?(Data(TerminalKeyEncoder.committedText(text)))
    }

    /// More than one scalar with a line break or control character among them
    /// (C0, DEL, C1, U+2028, U+2029): a keyboard pasting, not a key. The
    /// Return key alone ("\n") and plain typed text are not.
    static func isPastedInsertion(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard scalars.count > 1 else { return false }
        return scalars.contains { scalar in
            switch scalar.value {
            case 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029: true
            default: false
            }
        }
    }

    func deleteBackward() {
        if marked != nil {
            // Backspace while composing cancels the composition; nothing is sent.
            clearComposition()
            return
        }
        send(TerminalKeyEncoder.backspace)
    }

    private func clearComposition() {
        inputDelegate?.textWillChange(self)
        marked = nil
        markedSelection = NSRange(location: 0, length: 0)
        inputDelegate?.textDidChange(self)
    }

    // MARK: Key commands

    override var keyCommands: [UIKeyCommand]? { Self.commands }

    private static let commands: [UIKeyCommand] = {
        var out: [UIKeyCommand] = []
        for letter in "abcdefghijklmnopqrstuvwxyz" {
            let command = UIKeyCommand(input: String(letter), modifierFlags: .control, action: #selector(controlKey(_:)))
            // Ctrl-C is SIGINT here, not Copy.
            command.wantsPriorityOverSystemBehavior = true
            out.append(command)
        }
        for character in TerminalKeyEncoder.altCharacters {
            let command = UIKeyCommand(input: character, modifierFlags: .alternate, action: #selector(altKey(_:)))
            command.wantsPriorityOverSystemBehavior = true
            out.append(command)
        }
        return out
    }()

    @objc private func controlKey(_ command: UIKeyCommand) {
        guard let scalar = command.input?.unicodeScalars.first, let code = TerminalKeyEncoder.control(scalar) else { return }
        send([code])
    }

    @objc private func altKey(_ command: UIKeyCommand) {
        guard let input = command.input else { return }
        send(TerminalKeyEncoder.escape + Array(input.utf8))
    }

    // MARK: Hardware keys

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var forwarded = Set<UIPress>()
        for press in presses {
            guard let key = press.key, marked == nil, !key.modifierFlags.contains(.command),
                  let bytes = TerminalKeyEncoder.special(key.keyCode, modifiers: .init(key.modifierFlags),
                                                         applicationCursorKeys: cursorKeysApplication) else {
                forwarded.insert(press)
                continue
            }
            handledKeys.insert(key.keyCode)
            send(bytes)
            startRepeat(key)
        }
        if !forwarded.isEmpty { super.pressesBegan(forwarded, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let forwarded = releaseHandled(presses)
        if !forwarded.isEmpty { super.pressesEnded(forwarded, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let forwarded = releaseHandled(presses)
        if !forwarded.isEmpty { super.pressesCancelled(forwarded, with: event) }
    }

    private func releaseHandled(_ presses: Set<UIPress>) -> Set<UIPress> {
        var forwarded = Set<UIPress>()
        for press in presses {
            if let code = press.key?.keyCode, handledKeys.remove(code) != nil {
                if repeatingKey == code { stopRepeat() }
            } else {
                forwarded.insert(press)
            }
        }
        return forwarded
    }

    /// Held arrows and editing keys repeat (raw presses have no system repeat).
    private var repeatingKey: UIKeyboardHIDUsage?

    private static let repeatingKeys: Set<UIKeyboardHIDUsage> = [
        .keyboardUpArrow, .keyboardDownArrow, .keyboardLeftArrow, .keyboardRightArrow,
        .keyboardDeleteForward, .keyboardPageUp, .keyboardPageDown,
    ]

    private func startRepeat(_ key: UIKey) {
        stopRepeat()
        guard Self.repeatingKeys.contains(key.keyCode) else { return }
        let code = key.keyCode
        let modifiers = TerminalKeyEncoder.Modifiers(key.modifierFlags)
        repeatingKey = code
        let timer = Timer(fire: Date(timeIntervalSinceNow: Self.repeatDelay), interval: Self.repeatInterval,
                          repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.repeatingKey == code,
                      let bytes = TerminalKeyEncoder.special(code, modifiers: modifiers,
                                                             applicationCursorKeys: self.cursorKeysApplication)
                else { return }
                self.send(bytes)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        repeatingKey = nil
    }

    // MARK: Paste

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(paste(_:)) && UIPasteboard.general.hasStrings
    }

    override func paste(_ sender: Any?) {
        onPaste?()
    }

    // MARK: UITextInput (the composition is the whole document)

    private var document: String { marked ?? "" }
    private var documentLength: Int { document.utf16.count }

    private func position(_ offset: Int) -> TerminalTextPosition {
        TerminalTextPosition(offset: min(max(offset, 0), documentLength))
    }

    var selectedTextRange: UITextRange? {
        get {
            let start = markedSelection.location
            return TerminalTextRange(start: position(start), end: position(start + markedSelection.length))
        }
        set {
            guard let range = newValue as? TerminalTextRange else { return }
            markedSelection = NSRange(location: range.startOffset, length: max(0, range.endOffset - range.startOffset))
        }
    }

    var markedTextRange: UITextRange? {
        guard marked != nil else { return nil }
        return TerminalTextRange(start: position(0), end: position(documentLength))
    }

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        if let markedText, !markedText.isEmpty {
            marked = markedText
            let length = markedText.utf16.count
            let location = min(max(selectedRange.location, 0), length)
            markedSelection = NSRange(location: location, length: min(max(selectedRange.length, 0), length - location))
        } else {
            marked = nil
            markedSelection = NSRange(location: 0, length: 0)
        }
    }

    func setAttributedMarkedText(_ markedText: NSAttributedString?, selectedRange: NSRange) {
        setMarkedText(markedText?.string, selectedRange: selectedRange)
    }

    func unmarkText() {
        guard let committed = marked else { return }
        marked = nil
        markedSelection = NSRange(location: 0, length: 0)
        deliver(committed)
    }

    func text(in range: UITextRange) -> String? {
        guard let range = range as? TerminalTextRange else { return nil }
        let units = Array(document.utf16)
        let start = min(max(range.startOffset, 0), units.count)
        let end = min(max(range.endOffset, start), units.count)
        return String(utf16CodeUnits: Array(units[start..<end]), count: end - start)
    }

    func replace(_ range: UITextRange, withText text: String) {
        insertText(text)
    }

    var beginningOfDocument: UITextPosition { position(0) }
    var endOfDocument: UITextPosition { position(documentLength) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let from = fromPosition as? TerminalTextPosition, let to = toPosition as? TerminalTextPosition else { return nil }
        return TerminalTextRange(start: from, end: to)
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let position = position as? TerminalTextPosition else { return nil }
        let target = position.offset + offset
        guard target >= 0, target <= documentLength else { return nil }
        return self.position(target)
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left, .up: self.position(from: position, offset: -offset)
        default: self.position(from: position, offset: offset)
        }
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let a = (position as? TerminalTextPosition)?.offset ?? 0
        let b = (other as? TerminalTextPosition)?.offset ?? 0
        return a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        ((toPosition as? TerminalTextPosition)?.offset ?? 0) - ((from as? TerminalTextPosition)?.offset ?? 0)
    }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        switch direction {
        case .left, .up: range.start
        default: range.end
        }
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let position = position as? TerminalTextPosition else { return nil }
        switch direction {
        case .left, .up: return TerminalTextRange(start: self.position(0), end: position)
        default: return TerminalTextRange(start: position, end: self.position(documentLength))
        }
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        .natural
    }

    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // The hidden input draws no text, so it reports no geometry and the system places the candidate bar itself.
    func firstRect(for range: UITextRange) -> CGRect { .zero }
    func caretRect(for position: UITextPosition) -> CGRect { .zero }
    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }
    func closestPosition(to point: CGPoint) -> UITextPosition? { position(0) }
    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.start }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }
}

final class TerminalTextPosition: UITextPosition {
    let offset: Int
    init(offset: Int) { self.offset = offset }
}

final class TerminalTextRange: UITextRange {
    private let startPosition: TerminalTextPosition
    private let endPosition: TerminalTextPosition

    init(start: TerminalTextPosition, end: TerminalTextPosition) {
        if start.offset <= end.offset {
            startPosition = start
            endPosition = end
        } else {
            startPosition = end
            endPosition = start
        }
    }

    var startOffset: Int { startPosition.offset }
    var endOffset: Int { endPosition.offset }
    override var start: UITextPosition { startPosition }
    override var end: UITextPosition { endPosition }
    override var isEmpty: Bool { startPosition.offset == endPosition.offset }
}

/// Hosts the invisible capture view (1 × 1 pt, transparent) in SwiftUI.
struct TerminalKeyCapture: UIViewRepresentable {
    var focused: Bool
    /// Bump to make the capture view take focus again even if `focused` did not change.
    var focusRequest: Int
    var ctrlActive: Bool
    let cursorKeyMode: () -> Bool
    let onInput: (Data) -> Void
    let onPaste: () -> Void
    /// A keyboard's multi-line or control-bearing insertion (see `TerminalKeyInputView.onPasteText`).
    let onPasteText: (String) -> Void
    let onCtrlConsumed: () -> Void

    final class Coordinator {
        var focusRequest = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> TerminalKeyInputView {
        let view = TerminalKeyInputView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.alpha = 0
        context.coordinator.focusRequest = focusRequest
        return view
    }

    func updateUIView(_ view: TerminalKeyInputView, context: Context) {
        view.onInput = onInput
        view.onPaste = onPaste
        view.onPasteText = onPasteText
        view.onCtrlConsumed = onCtrlConsumed
        view.cursorKeyMode = cursorKeyMode
        view.ctrlActive = ctrlActive
        let refocus = context.coordinator.focusRequest != focusRequest
        context.coordinator.focusRequest = focusRequest
        // Responder changes during a SwiftUI update are deferred to the next turn.
        RunLoop.main.perform(inModes: [.common]) {
            MainActor.assumeIsolated {
                view.wantsFocus = focused
                if refocus { view.refocus() }
            }
        }
    }
}
