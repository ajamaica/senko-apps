import SwiftUI

/// Reuse Slides (Home › Slides, the phone Slide tab): the picked file's slides as a checklist; Insert Slides adds the
/// ticked ones after the current slide (import id `slide.reuse`). Android twin: SlidesReuseSheet.kt.
struct SlidesReuseSheet: View {
    @Bindable var model: DeckModel
    let source: SlideReuse.Source
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int> = []
    @State private var keepFormatting = false
    @State private var failure: String?

    var body: some View {
        SenkoSheetScaffold(title: "Reuse Slides", // l10n-keys
                           closeID: "slides.reuse.close", close: { dismiss() }) {
            SlidesSheetFailure(model: model, failure: $failure, owner: "slides.reuse")
            Label { Text(verbatim: source.name).lineLimit(2) } icon: { Image(systemName: "doc.richtext") }
                .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                .accessibilityIdentifier("slides.reuse.file")
            Toggle(isOn: $keepFormatting) { Text("Keep source formatting").senkoType(.body) }
                .frame(minHeight: SenkoControl.hitArea)
                .accessibilityIdentifier("slides.reuse.keepFormatting")
            if source.slides.isEmpty {
                SenkoSectionEmpty("No items", systemImage: "rectangle.on.rectangle.slash")
            } else {
                HStack(spacing: SenkoSpace.s8) {
                    Button { selected = Set(source.slides.map(\.index)) } label: { Label("Select All", systemImage: "checkmark.circle") }
                        .accessibilityIdentifier("slides.reuse.all")
                    Button { selected = [] } label: { Label("Select None", systemImage: "circle") }
                        .accessibilityIdentifier("slides.reuse.none")
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                LazyVStack(spacing: SenkoSpace.s8) {
                    ForEach(source.slides) { slide in row(slide) }
                }
            }
        } footer: {
            Button { insert() } label: {
                Label("Insert Slides", systemImage: "plus.rectangle.on.rectangle").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .disabled(selected.isEmpty || model.busy)
            .accessibilityIdentifier("slides.reuse.insert")
        }
        .interactiveDismissDisabled(model.busy)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.reuse")
    }

    private func row(_ slide: SlideReuse.Slide) -> some View {
        let on = selected.contains(slide.index)
        return Button {
            if on { selected.remove(slide.index) } else { selected.insert(slide.index) }
        } label: {
            HStack(spacing: SenkoSpace.s12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").senkoIcon(SenkoIconSize.large)
                    .foregroundStyle(on ? SenkoColor.ember : SenkoColor.secondary)
                Text(verbatim: SlideReuse.label(slide)).senkoType(.body).foregroundStyle(SenkoColor.ink)
                    .multilineTextAlignment(.leading).lineLimit(2)
                Spacer(minLength: SenkoSpace.s8)
                if slide.hidden { Text("Hidden").senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
            }
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, alignment: .leading)
            .padding(.horizontal, SenkoSpace.s12)
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("slides.reuse.slide.\(slide.index)")
    }

    /// Sends the import and closes; a failure (the file changed, the deck moved on) stays in the sheet.
    private func insert() {
        guard !selected.isEmpty else { return }
        let params = SlideReuse.importParams(selected, keepFormatting: keepFormatting)
        Task {
            switch await SlidesOneShot.run(busy: model.busy, error: { model.error }, {
                await model.importFile(source.bytes, name: source.name, id: "slide.reuse", params: params)
            }) {
            case .skipped: break
            case .succeeded: dismiss()
            case .failed(let message): failure = message
            }
        }
    }
}

/// Compare (Review › Compare, the Document menu): the differences with the picked file (`review.revisions`), each
/// accepted or rejected on its own or all at once; End Review closes the comparison. Android twin: SlidesCompareSheet.kt.
struct SlidesCompareSheet: View {
    @Bindable var model: DeckModel
    /// Opened on a review that was already running: offers Compare Another File.
    let offersAnother: Bool
    /// Closes the sheet and opens the file picker for another comparison.
    let another: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var changes: [SlideCompare.Change] = []
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        SenkoSheetScaffold(title: "Compare", // l10n-keys
                           closeID: "slides.compare.close", close: { dismiss() }) {
            SlidesSheetFailure(model: model, failure: $failure, owner: "slides.compare")
            if !loaded {
                SenkoSpinner().frame(maxWidth: .infinity, minHeight: 88)
            } else if changes.isEmpty {
                SenkoSectionEmpty("No more changes", systemImage: "checkmark.circle")
                    .accessibilityIdentifier("slides.compare.empty")
            } else {
                HStack(spacing: SenkoSpace.s8) {
                    Button { run("review.accept", nil) } label: { Label("Accept All", systemImage: "checkmark.circle") }
                        .accessibilityIdentifier("slides.compare.acceptAll")
                    Button { run("review.reject", nil) } label: { Label("Reject All", systemImage: "xmark.circle") }
                        .accessibilityIdentifier("slides.compare.rejectAll")
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .disabled(model.busy)
                LazyVStack(spacing: SenkoSpace.s8) {
                    ForEach(changes) { change in row(change) }
                }
            }
        } footer: {
            VStack(spacing: SenkoSpace.s8) {
                if offersAnother, !changes.isEmpty {
                    Button(action: another) {
                        Label("Compare Another File", systemImage: "doc.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.senko(.secondary))
                    .accessibilityIdentifier("slides.compare.another")
                }
                Button { end() } label: {
                    Label("End Review", systemImage: "flag.checkered").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                .accessibilityIdentifier("slides.compare.end")
            }
            .disabled(model.busy)
        }
        .task { await reload() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.compare")
    }

    private func row(_ change: SlideCompare.Change) -> some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            Button {
                Task { await model.command("slide.go", ["index": .number(Double(change.slide))]) }
            } label: {
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    Text("Slide \(change.number)").senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    Text(SlideCompare.words(change.kind)).senkoType(.body).foregroundStyle(SenkoColor.ink)
                    ForEach(Array(change.details.enumerated()), id: \.offset) { _, detail in
                        Text(verbatim: detail).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                            .multilineTextAlignment(.leading).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("slides.compare.change.\(change.id)")
            HStack(spacing: SenkoSpace.s8) {
                Button { run("review.accept", change) } label: { Label("Accept", systemImage: "checkmark") }
                    .accessibilityIdentifier("slides.compare.accept.\(change.id)")
                Button { run("review.reject", change) } label: { Label("Reject", systemImage: "xmark") }
                    .accessibilityIdentifier("slides.compare.reject.\(change.id)")
            }
            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
            .disabled(model.busy)
        }
        .padding(SenkoSpace.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
    }

    private func reload() async {
        changes = await model.compareChanges()
        loaded = true
    }

    /// Accepts or rejects one change (or all with nil), then reads the list again.
    private func run(_ id: String, _ change: SlideCompare.Change?) {
        Task {
            switch await SlidesOneShot.run(busy: model.busy, error: { model.error }, { await model.command(id, SlideCompare.params(change)) }) {
            case .skipped: return
            case .succeeded: failure = nil
            case .failed(let message): failure = message
            }
            await reload()
        }
    }

    private func end() {
        Task {
            switch await SlidesOneShot.run(busy: model.busy, error: { model.error }, { await model.command("review.endCompare") }) {
            case .skipped: break
            case .succeeded: dismiss()
            case .failed(let message): failure = message
            }
        }
    }
}
