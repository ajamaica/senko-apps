import SwiftUI
import UIKit

struct DeckTextEditor: View {
    @Bindable var model: DeckModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var selection = NSRange(location:0,length:0)
    @State private var composing = false
    @State private var loaded = false
    @State private var lastSubmitted = ""
    @State private var previousDraft = ""
    @State private var more: DeckTextControl?
    /// The selection sent with the last save or paragraph sync.
    @State private var lastSentSelection = NSRange(location:0,length:0)
    /// A hardware keyboard hides the keyboard bar (ruling 13).
    @State private var hardwareKeyboard = OfficeHardwareKeyboard()
    /// The bar's last tool, still running or done: the next one waits for it.
    @State private var running: Task<Void, Never>?
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                ScrollView(.horizontal, showsIndicators: false) { HStack {
                    Menu {
                        ForEach(Array((model.snapshot?.catalog["controls"].array ?? []).enumerated()).filter { $0.element["group"].text == "Text" }, id: \.offset) { index, control in
                            Button(SlideCatalogNames.command(control)) { Task { await save(); if model.error == nil { more = DeckTextControl(id:index,value:control) } } }
                        }
                    } label: { Label("More", systemImage: "ellipsis.circle") }
                    .menuStyle(.button).buttonStyle(.senko(.secondary, emberLabel: true))
                    .frame(minHeight:48).disabled(model.busy || composing)
                }.padding(.horizontal,12) }
                DeckNativeText(text:$text,selection:$selection,composing:$composing,runs:model.textDraft["runs"],version:model.textDraft["revision"].number,
                               format: model.selectionFormat, enabled: !model.busy && !composing, hardwareKeyboard: hardwareKeyboard.attached,
                               cluster: .init(dropped: model.sheetRailTools, model: model),
                               onTool: run,
                               onFormat: { id, on in guard !composing, !model.busy else { return }; await save(format: id, on: on) }).padding(12)
                if let error=model.error {Text(SlidesMessages.shown(error)).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.error).padding(SenkoSpace.s12)}
                Text("Select text to format it. Changes save on this device as you type.").senkoType(.caption).foregroundStyle(SenkoColor.secondary).padding(SenkoSpace.s12)
            }.background(SenkoColor.paper).senkoNavigationTitle(Text("Edit text"))
                .toolbar {
                    // style: exception (System alerts, menus and lists: Close in the Edit text sheet's own navigation bar, not the editor's)
                    ToolbarItem(placement:.cancellationAction) { Button("Close") { Task { await save(); if model.error == nil {await model.command("text.exit"); dismiss()} } }.disabled(model.busy || composing) }
                    // style: exception (System alerts, menus and lists: Done in the Edit text sheet's own navigation bar, not the editor's)
                    ToolbarItem(placement:.confirmationAction) { Button("Done") {
                        Task { await save(); if model.error == nil { await model.command("text.exit"); dismiss() } }
                    }.disabled(model.busy || composing) }
                }
        }.sheet(item:$more,onDismiss:{ Task { await model.refreshText() } }) { control in DeckControlForm(model:model,control:control.value) }
        .tint(SenkoColor.ember).interactiveDismissDisabled(text != model.textDraft["text"].text || model.busy)
             .task(id: text + (composing ? "\0composing" : "")) {
                guard loaded, !composing, text != model.textDraft["text"].text else { return }
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled, !composing, !model.busy else { return }
                await save()
            }
            // B/I/U/S follow the caret from the text view itself (DeckNativeText.Coordinator). Bullets and Numbering are not in
            // the attributed text: when the caret crosses into another paragraph the engine gets the selection, so its
            // format.state has that paragraph's lists. Waits for a busy model rather than dropping the move.
            .task(id: Self.paragraphs(text, selection)) {
                guard loaded, !composing else { return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, !composing else { return }
                // Recorded only when the sync really goes out (it may wait for a busy model first): an earlier save still
                // in flight answers with its own, older selection, which must not move the caret the user has moved since.
                let sent = selection
                await model.syncTextSelection(text, sent) { lastSentSelection = sent }
            }
            .onAppear { hardwareKeyboard.start(); if !loaded { loaded=true; text=model.textDraft["text"].text; previousDraft=text; lastSentSelection=selection } }
            .onChange(of:model.textDraft["revision"]) { _,_ in
                if text == lastSubmitted || text == previousDraft { text = model.textDraft["text"].text }
                previousDraft = model.textDraft["text"].text
                // The engine's selection is the one sent with the save. If the caret moved since, the view's is newer: keep
                // it (no snap-back while the user keeps moving).
                let range = model.textDraft["nativeSelection"].array
                if range.count == 2, selection == lastSentSelection { selection = NSRange(location:Int(range[0].number),length:Int(range[1].number)) }
            }
    }
    private func save(format: String? = nil, on: Bool? = nil) async { lastSubmitted = text; lastSentSelection = selection; await model.saveText(text, selection: selection, format: format, on: on) }

    /// The keyboard bar's rail tools, one after the other: each waits for a save that is running, then saves what is typed.
    /// An undo that takes the text away closes the editor; Ask Senko opens over the slide once the sheets have gone.
    private func run(_ tool: OfficeShellRail.Tool) {
        guard !composing else { return }
        let earlier = running
        running = Task {
            await earlier?.value
            guard await model.whenFree(), model.textEditing, !composing else { return }
            await save()
            guard model.error == nil else { return }
            switch tool {
            case .undo, .redo:
                await model.command(tool == .undo ? "edit.undo" : "edit.redo")
                guard model.error == nil else { return }
                await model.refreshText()
                if model.error != nil {
                    model.error = nil
                    dismiss()
                }
            case .ask:
                await model.command("text.exit")
                model.askAfterSheets()
            }
        }
    }

    /// The paragraphs the selection starts and ends in (their indexes), so typing within one paragraph keeps the key and
    /// crossing into another changes it.
    static func paragraphs(_ text: String, _ selection: NSRange) -> [Int] {
        let units = Array(text.utf16)
        func index(_ offset: Int) -> Int {
            units.prefix(max(0, min(offset, units.count))).reduce(0) { $0 + ([10, 13, 0x2029].contains($1) ? 1 : 0) }
        }
        return [index(selection.location), index(selection.location + selection.length)]
    }
}

struct DeckNativeText: UIViewRepresentable {
    @Binding var text:String
    @Binding var selection:NSRange
    @Binding var composing:Bool
    let runs:DeckValue
    let version:Double
    /// The selection's format.state, for the bar's On/Off.
    let format: SlideSelectionFormat
    /// The bar's buttons can run (not while the model is busy or the keyboard composes).
    let enabled: Bool
    /// A hardware keyboard is attached: no bar (ruling 13, Docs' rule).
    let hardwareKeyboard: Bool
    /// The shell's rail tools the keyboard covers, in the bar meanwhile.
    var cluster = SlidesKeyboardBar.Cluster()
    var onTool: (OfficeShellRail.Tool) -> Void = { _ in }
    /// Saves the text with a format (the bar's buttons, ⌘B/⌘I/⌘U in the text view) and whether it turns On (the opposite
    /// of what the bar shows, as the ribbon and SlideKeys send it: a mixed range, shown Off, turns all On); returns when
    /// the save is done.
    let onFormat: (String, Bool) async -> Void
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeUIView(context:Context)->DeckTextView {
        let view=DeckTextView();view.delegate=context.coordinator
        // style: exception (Document and canvas content: the slide's text as edited, before its runs load)
        view.font=UIFont.preferredFont(forTextStyle:.body);view.adjustsFontForContentSizeCategory=true
        view.backgroundColor = .secondarySystemBackground
        view.accessibilityLabel=AppLocalized("Slide text");view.accessibilityIdentifier="decks.slide.text"
        view.onFormat = { [weak coordinator = context.coordinator] id in coordinator?.format(id) }
        context.coordinator.view = view
        context.coordinator.hardwareKeyboard(attached: hardwareKeyboard)
        context.coordinator.refresh()
        return view
    }
    func updateUIView(_ view:DeckTextView,context:Context) {
        context.coordinator.parent=self
        context.coordinator.hardwareKeyboard(attached: hardwareKeyboard)
        defer { context.coordinator.refresh() }
        guard view.markedTextRange == nil else {return}
        if view.text != text || context.coordinator.version != version {
            // A new revision with the same text and runs (a paragraph sync, a save of what the view shows) leaves the view
            // alone: no rebuild, so the selection, its handles and the typing attributes stay.
            if view.text != text || context.coordinator.runs != runs {
                let range=selection
                context.coordinator.updating = true
                view.attributedText=attributed()
                if view.text != text {view.text=text}
                view.selectedRange=NSRange(location:min(range.location,view.text.utf16.count),length:min(range.length,max(0,view.text.utf16.count-min(range.location,view.text.utf16.count))))
                context.coordinator.runs = runs
                context.coordinator.updating = false
            }
            context.coordinator.version=version
        }
    }

    /// Bold, italic, underline and strikethrough at the text view's selection, read from the view (no engine call): at a
    /// caret its typing attributes; over a range, On only when every character has it — a mixed range is Off, as
    /// PowerPoint shows it.
    static func textFormat(_ attributed: NSAttributedString, selection: NSRange, typing: [NSAttributedString.Key: Any])
        -> (bold: Bool, italic: Bool, underline: Bool, strike: Bool) {
        func traits(_ attributes: [NSAttributedString.Key: Any]) -> (Bool, Bool, Bool, Bool) {
            let symbolic = (attributes[.font] as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            let underline = (attributes[.underlineStyle] as? Int ?? 0) != 0
            let strike = (attributes[.strikethroughStyle] as? Int ?? 0) != 0
            return (symbolic.contains(.traitBold), symbolic.contains(.traitItalic), underline, strike)
        }
        let range = NSIntersectionRange(selection, NSRange(location: 0, length: attributed.length))
        guard selection.length > 0, range.length > 0 else {
            let t = traits(typing)
            return (t.0, t.1, t.2, t.3)
        }
        var all = (true, true, true, true)
        attributed.enumerateAttributes(in: range) { attributes, _, _ in
            let t = traits(attributes)
            all = (all.0 && t.0, all.1 && t.1, all.2 && t.2, all.3 && t.3)
        }
        return all
    }
    private func attributed()->NSAttributedString {
        let result=NSMutableAttributedString(string: "")
        for run in runs.array {
            let size=run["size"].number > 0 ? run["size"].number : 18
            // style: exception (Document and canvas content: the run's own font and size from the slide)
            var font=UIFont(name:run["family"].text,size:size) ?? UIFont.systemFont(ofSize:size)
            var traits=font.fontDescriptor.symbolicTraits
            if run["bold"].flag {traits.insert(.traitBold)}
            if run["italic"].flag {traits.insert(.traitItalic)}
            if let descriptor=font.fontDescriptor.withSymbolicTraits(traits) {font=UIFont(descriptor:descriptor,size:size)}
            // style: exception (Document and canvas content: the run's text colour in the editor)
            var attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:UIColor.label]
            if !run["underline"].text.isEmpty && run["underline"].text != "none" {attributes[.underlineStyle]=run["underline"].text == "dbl" ? NSUnderlineStyle.double.rawValue:NSUnderlineStyle.single.rawValue}
            if run["strike"] != .null && run["strike"].text != "none" {attributes[.strikethroughStyle]=NSUnderlineStyle.single.rawValue}
            result.append(NSAttributedString(string:run["text"].text,attributes:attributes))
        }
        // style: exception (Document and canvas content: the slide's text before its runs arrive)
        if result.string != text {return NSAttributedString(string:text,attributes:[.font:UIFont.preferredFont(forTextStyle:.body),.foregroundColor:UIColor.label])}
        return result
    }
    @MainActor final class Coordinator:NSObject,UITextViewDelegate {
        var parent:DeckNativeText
        var version:Double = -1
        /// The runs the view shows (a new revision with the same runs and text does not rebuild it).
        var runs:DeckValue?
        var updating = false
        weak var view:UITextView?
        /// The keyboard bar, owned here rather than only as the text view's accessory, so it comes back on detach (C3).
        let bar = SlidesKeyboardBar()
        /// A format's save is running: further taps and ⌘B/I/U wait for it, so a double tap can't toggle twice.
        private(set) var formatting = false
        init(_ parent:DeckNativeText){
            self.parent=parent
            super.init()
            bar.onHide = { [weak self] in self?.hide() }
            bar.onFormat = { [weak self] id in self?.format(id) }
            bar.onTool = { [weak self] tool in self?.parent.onTool(tool) }
        }
        /// The bar's buttons, ⌘B, ⌘I and ⌘U: one save at a time, not while busy or composing. The flag is set before the
        /// save's task starts, so a second tap in the same run-loop turn is already ignored.
        func format(_ id: String) {
            guard !formatting, parent.enabled, view?.markedTextRange == nil else { return }
            // Explicit On/Off, the opposite of what the bar shows (the engine's plain toggle follows the range's first
            // character, so a half-bold range starting bold would turn all Off while the bar shows Off).
            let on = !(SlidesKeyboardBar.Item.allCases.first { $0.command == id }?.isOn(shown()) ?? false)
            formatting = true
            refresh()
            Task { [weak self] in
                guard let self else { return }
                await self.parent.onFormat(id, on)
                self.formatting = false
                self.refresh()
            }
        }
        /// The bar's On/Off and whether the format actions run now (the bar's buttons and the Format menu's keys).
        func refresh() {
            let enabled = parent.enabled && !formatting
            bar.refresh(shown(), enabled: enabled)
            bar.cluster = parent.cluster
            (view as? DeckTextView)?.formatEnabled = enabled
        }
        /// The state the bar shows: B/I/U/S from the text view at its selection (DeckNativeText.textFormat); Bullets and
        /// Numbering from the engine's format.state, which the editor's paragraph sync keeps on the caret's paragraph.
        func shown() -> SlideSelectionFormat {
            var format = parent.format
            if let view {
                let local = DeckNativeText.textFormat(view.attributedText ?? NSAttributedString(), selection: view.selectedRange,
                                                      typing: view.typingAttributes)
                format.bold = local.bold
                format.italic = local.italic
                format.underline = local.underline
                format.strike = local.strike
            }
            return format
        }
        func textViewDidChange(_ textView:UITextView) {guard !updating else {return}; parent.text=textView.text;parent.selection=textView.selectedRange;parent.composing=textView.markedTextRange != nil; refresh()}
        func textViewDidChangeSelection(_ textView:UITextView) {guard !updating else {return}; parent.selection=textView.selectedRange;parent.composing=textView.markedTextRange != nil; refresh()}
        @objc func hide(){view?.resignFirstResponder();if let view {textViewDidChange(view)}}
        /// A hardware keyboard came or went (DeckTextEditor's OfficeHardwareKeyboard): the bar is the text view's accessory
        /// only without one (ruling 13), and the same bar comes back when it is detached.
        func hardwareKeyboard(attached: Bool) {
            guard let view else { return }
            // Ruling 13: a hardware keyboard's keys and this sheet's More menu do the bar's work, and the rail the sheet covers
            // on Duo is back when it closes, so nothing keeps the bar.
            let shows = OfficeShellRules.showsKeyboardBar(isEditingText: true, softwareKeyboardUp: !attached, dropped: [],
                                                          hasAppTools: false)
            let accessory: UIView? = shows ? bar : nil
            guard view.inputAccessoryView !== accessory else { return }
            view.inputAccessoryView = accessory
            // Not inside updateUIView: a reload there makes the hosting view render mid-update (CodeTextView.showsKeyboardBar).
            // One reload at a time; it applies whichever accessory is set by then.
            guard !reloadQueued else { return }
            reloadQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                reloadQueued = false
                if let view = self.view, view.isFirstResponder { view.reloadInputViews() }
            }
        }
        private var reloadQueued = false
    }
}

/// The editor's text view: ⌘B, ⌘I, ⌘U (the main menu's Format items) do what the keyboard bar's buttons do (ruling 13).
final class DeckTextView: UITextView {
    var onFormat: (String) -> Void = { _ in }
    /// The format keys can run now (the coordinator's `refresh`: not while busy or while a format is saving).
    var formatEnabled = true
    override func toggleBoldface(_ sender: Any?) { onFormat("format.bold") }
    override func toggleItalics(_ sender: Any?) { onFormat("format.italic") }
    override func toggleUnderline(_ sender: Any?) { onFormat("format.underline") }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:)): formatEnabled && markedTextRange == nil
        default: super.canPerformAction(action, withSender: sender)
        }
    }
}

private struct DeckTextControl: Identifiable { let id: Int; let value: DeckValue }
