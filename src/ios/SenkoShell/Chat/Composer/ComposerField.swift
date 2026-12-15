import SwiftUI
import UIKit

/// The composer's text field for SwiftUI: the chat, the Office draft card and tests.
///
/// Every callback and binding is read from the latest render when it fires:
/// the coordinator's copy of this value is replaced at the start of each update.
struct PastableTextView: View {
    @ObservedObject var fontSettings: FontSettings
    @Binding var text: String
    @Binding var isFocused: Bool
    @Binding var hasSelection: Bool
    @Binding var isScrollable: Bool
    @Binding var isAtScrollBottom: Bool
    let placeholder: String
    let onPasteImage: (UIImage) -> Void
    let onPasteFile: (URL) -> Void
    let onReturnKey: (() -> Void)?
    let onArrowUp: (() -> Bool)?
    let onArrowDown: (() -> Bool)?
    let onTab: (() -> Bool)?
    /// The caret's UTF-16 offset, after every edit and selection change.
    let onCaretChange: ((Int) -> Void)?
    /// A selection replaced by typed text: (what was selected, what replaced it). Observational only.
    let onSelectionReplace: ((String, String) -> Void)?
    /// A caret position to apply once (after a mention is inserted).
    let desiredCaret: Int?
    let maxHeightOverride: CGFloat?
    let placeholderLines: Int
    let isEditable: Bool
    let fieldIdentifier: String?
    /// What VoiceOver calls the text view (the chat: "Message"). Nil leaves it to the caller's own label.
    let fieldLabel: String?

    init(fontSettings: FontSettings = .shared,
         text: Binding<String>,
         isFocused: Binding<Bool>,
         hasSelection: Binding<Bool>,
         isScrollable: Binding<Bool>,
         isAtScrollBottom: Binding<Bool>,
         placeholder: String,
         onPasteImage: @escaping (UIImage) -> Void,
         onPasteFile: @escaping (URL) -> Void,
         onReturnKey: (() -> Void)? = nil,
         onArrowUp: (() -> Bool)? = nil,
         onArrowDown: (() -> Bool)? = nil,
         onTab: (() -> Bool)? = nil,
         onCaretChange: ((Int) -> Void)? = nil,
         onSelectionReplace: ((String, String) -> Void)? = nil,
         desiredCaret: Int? = nil,
         maxHeightOverride: CGFloat? = nil,
         placeholderLines: Int = 2,
         isEditable: Bool = true,
         accessibilityIdentifier: String? = nil,
         accessibilityLabel: String? = nil) {
        _fontSettings = ObservedObject(wrappedValue: fontSettings)
        _text = text
        _isFocused = isFocused
        _hasSelection = hasSelection
        _isScrollable = isScrollable
        _isAtScrollBottom = isAtScrollBottom
        self.placeholder = placeholder
        self.onPasteImage = onPasteImage
        self.onPasteFile = onPasteFile
        self.onReturnKey = onReturnKey
        self.onArrowUp = onArrowUp
        self.onArrowDown = onArrowDown
        self.onTab = onTab
        self.onCaretChange = onCaretChange
        self.onSelectionReplace = onSelectionReplace
        self.desiredCaret = desiredCaret
        self.maxHeightOverride = maxHeightOverride
        self.placeholderLines = placeholderLines
        self.isEditable = isEditable
        self.fieldIdentifier = accessibilityIdentifier
        self.fieldLabel = accessibilityLabel
    }

    /// The font size is read here, so a font change gives the text view new
    /// inputs and SwiftUI measures it again (an observed object alone only updates it).
    var body: some View {
        ComposerFieldRepresentable(field: self, fontSize: fontSettings.scaledChatInput(16.5))
    }
}

/// The UIKit side of `PastableTextView`.
private struct ComposerFieldRepresentable: UIViewRepresentable {
    let field: PastableTextView
    let fontSize: CGFloat

    func makeCoordinator() -> ComposerFieldCoordinator { ComposerFieldCoordinator(field: field) }

    func makeUIView(context: Context) -> PastableUITextView {
        let view = PastableUITextView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: PastableUITextView, context: Context) {
        // First, before anything below can call back into the coordinator.
        context.coordinator.field = field
        context.coordinator.update(view, fontSize: fontSize)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PastableUITextView, context: Context) -> CGSize? {
        // SwiftUI can measure before it updates: what the height depends on is applied first.
        context.coordinator.applyMeasuringInputs(view, field: field, fontSize: fontSize)
        let width = view.measuringWidth(for: proposal.width)
        let height = view.preferredHeight(forWidth: width)
        return CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? width, height: height)
    }

    static func dismantleUIView(_ view: PastableUITextView, coordinator: ComposerFieldCoordinator) {
        coordinator.detach()
    }
}

/// Keeps the text view and the bindings in step without loops: a binding is
/// written only when its value changes, and writes that happen during a
/// SwiftUI update wait for the next main-queue turn.
@MainActor
final class ComposerFieldCoordinator: NSObject, UITextViewDelegate {
    var field: PastableTextView
    private weak var view: PastableUITextView?
    private var isUpdating = false
    private var isSyncingFocus = false
    private var isReplacingText = false
    private var detached = false
    /// The text last seen on both sides, so an update with the same draft skips reading the view.
    private var syncedText: String?
    private var lastDesiredCaret: Int?
    private var lastCaretReport: (location: Int, revision: Int)?
    private var flagsScheduled = false
    private var focusScheduled = false

    init(field: PastableTextView) {
        self.field = field
    }

    func attach(to view: PastableUITextView) {
        self.view = view
        view.delegate = self
        view.onPasteImage = { [weak self] in self?.field.onPasteImage($0) }
        view.onPasteFile = { [weak self] in self?.field.onPasteFile($0) }
        view.onReturnKey = { [weak self] in self?.field.onReturnKey?() }
        view.onArrowUp = { [weak self] in self?.field.onArrowUp?() ?? false }
        view.onArrowDown = { [weak self] in self?.field.onArrowDown?() ?? false }
        view.onTab = { [weak self] in self?.field.onTab?() ?? false }
        view.onLayoutStateChange = { [weak self] in self?.scheduleFlags() }
    }

    /// The field left the screen. Its handlers go too, so an import that finishes
    /// later on a retained view deletes its copy instead of attaching it.
    func detach() {
        detached = true
        guard let view else { return }
        view.onLayoutStateChange = nil
        view.onPasteFile = nil
        view.onPasteImage = nil
        view.onReturnKey = nil
        view.onArrowUp = nil
        view.onArrowDown = nil
        view.onTab = nil
    }

    // MARK: SwiftUI → UIKit

    func update(_ view: PastableUITextView, fontSize: CGFloat) {
        isUpdating = true
        defer { isUpdating = false }

        applyMeasuringInputs(view, field: field, fontSize: fontSize)
        if view.isEditable != field.isEditable {
            view.isEditable = field.isEditable
            view.isSelectable = field.isEditable
        }
        if view.accessibilityIdentifier != field.fieldIdentifier { view.accessibilityIdentifier = field.fieldIdentifier }
        if let label = field.fieldLabel, view.accessibilityLabel != label { view.accessibilityLabel = label }
        let returnKey: UIReturnKeyType = PastableUITextView.returnSends ? .send : .default
        if view.returnKeyType != returnKey {
            view.returnKeyType = returnKey
            if view.isFirstResponder { view.reloadInputViews() }
        }
        let assigned = syncText(into: view)
        applyDesiredCaret(view, textAssigned: assigned)
        // New text moves the caret without a selection callback; the chat's pending caret
        // clears only once the caret is reported.
        if assigned { reportCaret(view) }
        if field.isFocused != view.isFirstResponder { scheduleFocus() }
        if assigned { scheduleFlags() }
    }

    /// The inputs the field's height depends on: font, placeholder, pinned height.
    func applyMeasuringInputs(_ view: PastableUITextView, field: PastableTextView, fontSize: CGFloat) {
        if view.font?.pointSize != fontSize { view.applyFont(size: fontSize) }
        view.setPlaceholder(field.placeholder, lines: field.placeholderLines)
        view.heightOverride = field.maxHeightOverride
    }

    /// Assigns the binding's text when it differs, unless a composition is in
    /// progress (an empty value still clears it).
    private func syncText(into view: PastableUITextView) -> Bool {
        let wanted = field.text
        if let syncedText, syncedText == wanted { return false }
        guard wanted != view.text else {
            syncedText = wanted
            return false
        }
        guard view.markedTextRange == nil || wanted.isEmpty else { return false }
        isReplacingText = true
        view.replaceText(with: wanted)
        isReplacingText = false
        syncedText = wanted
        return true
    }

    /// Moves the caret when a new position is asked for (or new text arrived with
    /// one), and only if it isn't already there, so it never fights the user.
    private func applyDesiredCaret(_ view: PastableUITextView, textAssigned: Bool) {
        let desired = field.desiredCaret
        defer { lastDesiredCaret = desired }
        guard let desired, desired != lastDesiredCaret || textAssigned else { return }
        let length = (view.text as NSString).length
        let target = NSRange(location: min(max(desired, 0), length), length: 0)
        if view.selectedRange != target { view.selectedRange = target }
    }

    // MARK: Focus

    private func scheduleFocus() {
        guard !focusScheduled else { return }
        focusScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.focusScheduled = false
            self?.syncFocus()
        }
    }

    /// Applies the binding to first-responder status. A request that can't be
    /// met now (no host yet, or a sheet covering it) stays pending for the next update.
    private func syncFocus() {
        guard !detached, let view, view.window != nil else { return }
        let wanted = field.isFocused
        guard wanted != view.isFirstResponder else { return }
        isSyncingFocus = true
        defer { isSyncingFocus = false }
        if wanted {
            guard view.hostingController != nil, !view.isCoveredByModal else { return }
            view.allowsFirstResponder = true
            if !view.becomeFirstResponder() { view.allowsFirstResponder = false }
        } else {
            _ = view.resignFirstResponder()
            // The height measured while the keyboard was up can outlive it.
            view.layoutStateChanged()
        }
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        guard !isSyncingFocus else { return }
        write { coordinator in
            if coordinator.view?.isFirstResponder == true, !coordinator.field.isFocused { coordinator.field.isFocused = true }
        }
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        (textView as? PastableUITextView)?.layoutStateChanged()
        guard !isSyncingFocus else { return }
        write { coordinator in
            if coordinator.view?.isFirstResponder != true, coordinator.field.isFocused { coordinator.field.isFocused = false }
        }
    }

    // MARK: UIKit → SwiftUI

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let composing = textView.markedTextRange != nil
        if text == "\n", !composing, PastableUITextView.returnSends {
            field.onReturnKey?()
            return false
        }
        if range.length > 0, !text.isEmpty, !composing {
            let current = textView.text as NSString
            if NSMaxRange(range) <= current.length {
                field.onSelectionReplace?(current.substring(with: range), text)
            }
        }
        return true
    }

    func textViewDidChange(_ textView: UITextView) {
        guard !isReplacingText, !detached, let view = textView as? PastableUITextView else { return }
        let current = view.text ?? ""
        syncedText = current
        write { coordinator in
            let live = coordinator.view?.text ?? current
            if coordinator.field.text != live { coordinator.field.text = live }
        }
        view.editedByUser()
        scheduleFlags()
        reportCaret(view)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !detached, let view = textView as? PastableUITextView else { return }
        let selected = view.selectedRange.length > 0
        if field.hasSelection != selected {
            write { coordinator in
                let live = (coordinator.view?.selectedRange.length ?? 0) > 0
                if coordinator.field.hasSelection != live { coordinator.field.hasSelection = live }
            }
        }
        reportCaret(view)
    }

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                  suggestedActions: [UIMenuElement]) -> UIMenu? {
        (textView as? PastableUITextView)?.editMenu(suggested: suggestedActions)
    }

    /// The caret once per position and edit, in UTF-16 units (the mention detector counts in them).
    /// A report deferred past a SwiftUI update reads the caret when it runs, so
    /// it can never land after, and undo, a newer one.
    private func reportCaret(_ view: PastableUITextView) {
        if isUpdating {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, !self.detached else { return }
                self.reportCaretNow(view)
            }
        } else {
            reportCaretNow(view)
        }
    }

    private func reportCaretNow(_ view: PastableUITextView) {
        let location = view.selectedRange.location
        if let last = lastCaretReport, last.location == location, last.revision == view.contentRevision { return }
        lastCaretReport = (location, view.contentRevision)
        field.onCaretChange?(location)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { scheduleFlags() }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { scheduleFlags() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { scheduleFlags() }
    }

    // MARK: Writes

    /// Runs a write now, or on the next main-queue turn when SwiftUI is mid-update.
    private func write(_ body: @escaping @MainActor (ComposerFieldCoordinator) -> Void) {
        guard !detached else { return }
        if isUpdating {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.detached else { return }
                body(self)
            }
        } else {
            body(self)
        }
    }

    /// Republishes `isScrollable` and `isAtScrollBottom` from the view as it is
    /// on the next turn, once however many changes asked for it.
    private func scheduleFlags() {
        guard !flagsScheduled, !detached else { return }
        flagsScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.flagsScheduled = false
            self.publishFlags()
        }
    }

    private func publishFlags() {
        guard !detached, let view else { return }
        let scrollable = view.isScrollEnabled
        let atBottom = view.isAtScrollBottom
        if field.isScrollable != scrollable { field.isScrollable = scrollable }
        if field.isAtScrollBottom != atBottom { field.isAtScrollBottom = atBottom }
    }
}
