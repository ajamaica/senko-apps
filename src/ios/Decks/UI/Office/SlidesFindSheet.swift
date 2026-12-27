import SwiftUI

/// A command's failure inside one of the Slides sheets (the editor's own banner is hidden under the sheet): the lead
/// line, the engine's message and Dismiss, as More Tools shows it.
struct SlidesSheetFailure: View {
    @Bindable var model: DeckModel
    @Binding var failure: String?
    /// The owning sheet's id: the banner is `<owner>.error`.
    let owner: String

    var body: some View {
        if let failure {
            SenkoBanner(text: Text("Couldn't apply that change"), message: Text(verbatim: SlidesMessages.shown(failure)),
                        symbol: "exclamationmark.triangle", lines: .wrap, severity: .warning, textIdentifier: owner + ".error") {
                SenkoIconButton("xmark", label: "Dismiss", tone: .ember) {
                    model.error = SlidesOneShot.errorAfterDismiss(model.error, shown: failure)
                    self.failure = nil
                }
                .accessibilityIdentifier(owner + ".error.dismiss")
            }
        }
    }
}

/// Find and Replace (Home › Editing, Review › Proofing, the Document menu): the engine's `ui.find` matches under the
/// two fields, refreshed as the text or the toggles change and after every edit; a row goes to its slide and becomes
/// the one Replace changes. Android twin: SlidesFindSheet.kt.
struct SlidesFindSheet: View {
    @Bindable var model: DeckModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = SlideFind.Query()
    @State private var matches: [SlideFind.Match] = []
    /// The row Replace changes (the first one while nil).
    @State private var current: Int?
    /// Replace All's count, shown in the count line until the search changes.
    @State private var replaced: Int?
    @State private var failure: String?
    @FocusState private var findFocused: Bool
    @FocusState private var replaceFocused: Bool
    @State private var hardwareKeyboard = OfficeHardwareKeyboard()
    /// The keyboard bar's Ask Senko: its panel opens on the slide once this sheet has gone.
    @State private var asksSenko = false

    /// What a search depends on: the text, the toggles and the deck's revision (every edit bumps it).
    private struct Search: Equatable {
        let text: String
        let matchCase: Bool
        let wholeWords: Bool
        let revision: Double
    }

    private var search: Search {
        Search(text: query.text, matchCase: query.matchCase, wholeWords: query.wholeWords, revision: model.state["revision"].number)
    }

    var body: some View {
        SenkoSheetScaffold(title: "Find and Replace", // l10n-keys
                           closeID: "slides.find.close", close: { dismiss() }) {
            SlidesSheetFailure(model: model, failure: $failure, owner: "slides.find")
            SenkoSearchField(focused: findFocused, systemImage: "magnifyingglass") {
                TextField("Find", text: $query.text) // l10n-keys
                    .focused($findFocused)
                    .textFieldStyle(.plain)
                    .senkoType(.body)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search)
                    .accessibilityLabel(AppLocalized("Find"))
                    .accessibilityIdentifier("slides.find.text")
            }
            SenkoField("Replace with", focused: replaceFocused) { // l10n-keys
                TextField("Replace with", text: $query.with)
                    .focused($replaceFocused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("slides.find.with")
            }
            VStack(spacing: SenkoSpace.s0) {
                Toggle(isOn: $query.matchCase) { Text("Match case").senkoType(.body) }
                    .frame(minHeight: SenkoControl.hitArea)
                    .accessibilityIdentifier("slides.find.matchCase")
                Toggle(isOn: $query.wholeWords) { Text("Whole words").senkoType(.body) }
                    .frame(minHeight: SenkoControl.hitArea)
                    .accessibilityIdentifier("slides.find.wholeWords")
            }
            if !query.text.isEmpty || replaced != nil {
                Text(SlideFind.count(matches.count, replaced: replaced))
                    .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
                    .accessibilityIdentifier("slides.find.count")
            }
            LazyVStack(spacing: SenkoSpace.s8) {
                ForEach(matches) { match in row(match) }
            }
        } footer: {
            HStack(spacing: SenkoSpace.s12) {
                Button { replace(all: false) } label: {
                    Label("Replace", systemImage: "arrow.left.arrow.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.secondary))
                .accessibilityIdentifier("slides.find.replace")
                Button { replace(all: true) } label: {
                    Label("Replace All", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                .accessibilityIdentifier("slides.find.replaceAll")
            }
            .disabled(matches.isEmpty || model.busy)
        }
        // The rail's tools the keyboard covers stay in reach, as over the slide.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SlidesFieldKeyboardBar(dropped: model.sheetRailTools, commands: commands, isEditing: model.findFocused,
                                   softwareKeyboardUp: !hardwareKeyboard.attached) {
                findFocused = false
                replaceFocused = false
            }
        }
        .onAppear { hardwareKeyboard.start() }
        .onChange(of: findFocused || replaceFocused) { _, focused in model.findFocused = focused }
        .onDisappear {
            model.findFocused = false
            if asksSenko { model.openAsk(withSelection: false) }
        }
        .task(id: search) { await find() }
        .onChange(of: query.text) { _, _ in replaced = nil }
        .onChange(of: query.matchCase) { _, _ in replaced = nil }
        .onChange(of: query.wholeWords) { _, _ in replaced = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.find")
    }

    private var commands: OfficeShellCommands {
        var commands = model.shellCommands(close: {})
        commands.ask = {
            asksSenko = true
            dismiss()
        }
        return commands
    }

    private func row(_ match: SlideFind.Match) -> some View {
        let on = match.id == current
        return Button { go(match) } label: {
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                Text(SlideFind.heading(match)).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.secondary)
                Text(line(match)).senkoType(.body).foregroundStyle(SenkoColor.ink)
                    .multilineTextAlignment(.leading).lineLimit(3)
            }
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, alignment: .leading)
            .padding(.horizontal, SenkoSpace.s12).padding(.vertical, SenkoSpace.s8)
            .background(on ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay { if on { RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember, lineWidth: SenkoBorder.strong) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("slides.find.match.\(match.id)")
    }

    /// The row's line with the match semibold in the accent colour: one string, so it reads in order in either direction.
    private func line(_ match: SlideFind.Match) -> AttributedString {
        var (line, emphasis) = SlideFind.attributed(match)
        line[emphasis].font = SenkoType.body.font(emphasis: true)
        line[emphasis].foregroundColor = SenkoColor.ember
        return line
    }

    /// The debounced search: a newer text, toggle or edit cancels this one before it asks the engine.
    private func find() async {
        guard !query.text.isEmpty else { matches = []; current = nil; return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let result = (try? await model.worker.query("ui.find", SlideFind.params(query), projectID: model.snapshot?.projectID)) ?? .null
        guard !Task.isCancelled else { return }
        matches = SlideFind.matches(result)
        current = SlideFind.currentAfterReplace(current, count: matches.count)
    }

    /// Goes to the match's slide, as the slide rail does, and makes its row the current one.
    private func go(_ match: SlideFind.Match) {
        current = match.id
        guard match.slide != model.currentSlide else { return }
        Task { await model.command("slide.go", ["index": .number(Double(match.slide))]) }
    }

    /// Replace changes the current row's match (the first one when none is current); Replace All every match. The
    /// engine refuses a replace with nothing to change, so neither is sent without matches.
    private func replace(all: Bool) {
        guard !matches.isEmpty else { return }
        let target = all ? nil : SlideFind.target(matches, current: current)
        let count = matches.count
        let params = SlideFind.replace(query, at: target)
        Task {
            switch await SlidesOneShot.run(busy: model.busy, error: { model.error }, { await model.command("text.replace", params) }) {
            case .skipped: break
            case .succeeded:
                failure = nil
                replaced = all ? count : nil
            case .failed(let message): failure = message
            }
        }
    }
}
