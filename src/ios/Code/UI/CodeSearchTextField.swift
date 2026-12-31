import SwiftUI
import UIKit

// MARK: The field

/// The find and search fields: a text field that keeps Senko Code's shortcuts while it has the keys (⌘F again, ⌘P,
/// ⇧⌘F…; not the arrow chords, which move in the field), with Return / Shift+Return (next / previous) and Escape (close).
/// Only committed text reaches `onText`: an IME composition stays in the field until it is committed, so a
/// half-converted query or replacement never reaches the engine.
final class CodeSearchTextField: UITextField, UITextFieldDelegate {
    weak var commands: CodeCommands?
    var onText: (String) -> Void = { _ in }
    var onReturn: (_ shift: Bool) -> Void = { _ in }
    var onEscape: () -> Void = {}
    var onFocus: (Bool) -> Void = { _ in }
    /// Return also puts the keyboard away (project search: the results show), and the workspace gets the keys back.
    var dismissOnReturn = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        autocorrectionType = .no
        autocapitalizationType = .none
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        returnKeyType = .search
        clearButtonMode = .never
        addTarget(self, action: #selector(edited), for: .editingChanged)
    }

    required init?(coder: NSCoder) { fatalError("not used from a coder") }

    /// Asked for the keys before it was in a window: it takes them once it is.
    private var wantsFocus = false

    /// Takes the keys now, or as soon as the field is in a window.
    func requestFocus() {
        guard window != nil else { wantsFocus = true; return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !self.becomeFirstResponder() { self.wantsFocus = true }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard wantsFocus, window != nil else { return }
        wantsFocus = false
        DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
    }

    @objc private func edited() {
        guard markedTextRange == nil else { return }
        onText(text ?? "")
    }

    override func insertText(_ text: String) {
        super.insertText(text)
        edited()
    }

    override func deleteBackward() {
        super.deleteBackward()
        edited()
    }

    override func unmarkText() {
        super.unmarkText()
        edited()
    }

    override var keyCommands: [UIKeyCommand]? {
        var keys = super.keyCommands ?? []
        if let commands {
            let arrows: Set<String> = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow,
                                       UIKeyCommand.inputRightArrow]
            keys += CodeKeyCommands.commands(for: commands).filter { !arrows.contains($0.input ?? "") && $0.input != UIKeyCommand.inputEscape }
        }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(performCodeShortcut(_:)))
        let back = UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(performCodeShortcut(_:)))
        for key in [escape, back] { key.wantsPriorityOverSystemBehavior = true }
        return keys + [escape, back]
    }

    /// A key command from the field: Escape and Shift+Return are its own; the rest run as in the editor. A
    /// composition still open is dropped first.
    @objc func performCodeShortcut(_ sender: UIKeyCommand) {
        if let marked = markedTextRange { replace(marked, withText: "") }
        switch (sender.input, sender.modifierFlags) {
        case (UIKeyCommand.inputEscape, _): onEscape()
        case ("\r", .shift): onReturn(true)
        default:
            guard let id = CodeKeyCommands.command(of: sender) else { return }
            commands?.runKey(id, input: sender.input ?? "")
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        commands?.keyReleased()
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        commands?.keyReleased()
        super.pressesCancelled(presses, with: event)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        onReturn(false)
        if dismissOnReturn, resignFirstResponder() { commands?.reclaimKeys() }
        return false
    }

    func textFieldDidBeginEditing(_ textField: UITextField) { onFocus(true) }

    func textFieldDidEndEditing(_ textField: UITextField) { onFocus(false) }
}

/// `CodeSearchTextField` in SwiftUI. A new `focusRequest` puts the keys in it.
struct CodeSearchField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    let accessibilityID: String
    var commands: CodeCommands?
    var focusRequest = 0
    var onReturn: (Bool) -> Void = { _ in }
    var onEscape: () -> Void = {}
    var onFocus: (Bool) -> Void = { _ in }
    var dismissOnReturn = false

    final class Coordinator { var focusRequest = 0 }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CodeSearchTextField {
        let field = CodeSearchTextField(frame: .zero)
        field.font = SenkoType.body.uiFont(monospaced: true)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = UIColor(SenkoColor.ink)
        field.tintColor = UIColor(SenkoColor.ember)
        field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [.foregroundColor: UIColor(SenkoColor.secondary)])
        field.accessibilityIdentifier = accessibilityID
        field.accessibilityLabel = placeholder
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // One line tall, always: without this the field shares the editor's spare height (a find bar twice as tall
        // whenever the keyboard is down).
        field.setContentHuggingPriority(.required, for: .vertical)
        field.text = text
        return field
    }

    func updateUIView(_ field: CodeSearchTextField, context: Context) {
        if field.text != text, field.markedTextRange == nil { field.text = text }
        field.commands = commands
        field.onText = { text = $0 }
        field.onReturn = onReturn
        field.onEscape = onEscape
        field.onFocus = onFocus
        field.dismissOnReturn = dismissOnReturn
        if focusRequest != context.coordinator.focusRequest {
            context.coordinator.focusRequest = focusRequest
            field.requestFocus()
        }
    }
}
