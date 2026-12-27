import SwiftUI

/// A typed form to open (a catalog control).
struct SlidesFormRequest: Identifiable {
    let id = UUID()
    let control: DeckValue
}

/// More Tools (spec §4.4): every catalog command in Office sections, searchable, opened on the asking tab's group. An
/// entry with fields opens DeckControlForm; one without runs. Rows and headers show the catalog-name table's words in
/// the app's language (SlideCatalogNames); a section's id stays its English group, the scroll target. Android twin:
/// SlidesMoreTools.kt.
struct SlidesMoreTools: View {
    @Bindable var model: DeckModel
    let group: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var form: SlidesFormRequest?
    /// A one-shot entry's failure, shown in the sheet (the editor's banner is hidden under it).
    @State private var failure: String?

    private var catalog: DeckValue { model.snapshot?.catalog ?? .null }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(SlideMoreTools.sections(catalog, search: search), id: \.group) { section in
                        Section {
                            ForEach(section.entries, id: \.index) { entry in row(entry) }
                        } header: {
                            Text(SlideCatalogNames.word(section.group)).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
                        }
                        .id(section.group)
                    }
                }
                .listStyle(.insetGrouped)
                .environment(\.defaultMinListRowHeight, 44)
                .scrollContentBackground(.hidden)
                .background(SenkoColor.surface)
                .safeAreaInset(edge: .top) {
                    VStack(spacing: 0) {
                        SenkoSearchField(text: $search, prompt: "Find a tool") // l10n-keys
                            .submitLabel(.search)
                            .accessibilityIdentifier("slides.moretools.search")
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        if let failure { banner(failure) }
                    }
                    .background(SenkoColor.surface)
                }
                .onAppear { proxy.scrollTo(group, anchor: .top) }
            }
            .senkoNavigationTitle(Text(AppLocalized("More Tools")))
            .toolbar {
                if model.busy {
                    // style: exception (System alerts, menus and lists: the working spinner in the More Tools sheet's own navigation bar, not the editor's)
                    ToolbarItem(placement: .cancellationAction) {
                        SenkoSpinner()
                            .accessibilityLabel(AppLocalized("Editing…"))
                            .accessibilityIdentifier("slides.moretools.busy")
                    }
                }
                // style: exception (System alerts, menus and lists: Done in the More Tools sheet's own navigation bar, not the editor's)
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalized("Done")) { dismiss() }.accessibilityIdentifier("slides.moretools.done")
                }
            }
        }
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.moretools")
        .sheet(item: $form) { DeckControlForm(model: model, control: $0.control) }
    }

    private func row(_ entry: SlideMoreTools.Entry) -> some View {
        let enabled = model.enabled(entry.command)
        // The engine's reason in the app language; the ones the app has words for are written under the row.
        let raw = SlideDisabledReasons.reason(entry.command, in: model.snapshot?.commands ?? .null)
        let reason = SlideDisabledReasons.shown(raw)
        let written = !enabled && SlideDisabledReasons.known(raw)
        // Only a row that opens a form carries a chevron; Cut or Copy run at once (S4 critique #11).
        let opensForm = SlideMoreTools.showsChevron(SlideMoreTools.control(entry, in: catalog))
        return Button { open(entry) } label: {
            HStack {
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    Text(entry.label).senkoType(.headline, plain: true).foregroundStyle(enabled ? SenkoColor.ink : SenkoColor.secondary)
                    if written {
                        Text(verbatim: reason).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(entry.id + ".reason")
                    }
                }
                .padding(.vertical, written ? SenkoSpace.s8 : SenkoSpace.s0)
                Spacer(minLength: 8)
                if opensForm { Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.secondary) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || model.busy)
        .hoverEffect(.highlight)
        // Docs-tight rows: the 44-point target without the inset list's extra padding.
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowBackground(SenkoColor.raised)
        .accessibilityHint(enabled || written ? "" : reason)
        .accessibilityIdentifier(entry.id)
    }

    private func open(_ entry: SlideMoreTools.Entry) {
        let control = SlideMoreTools.control(entry, in: catalog)
        if SlideMoreTools.needsForm(control) {
            form = SlidesFormRequest(control: control)
        } else {
            var params: [String: DeckValue] = [:]
            if case .object(let preset) = control["params"] { params = preset }
            Task {
                // A busy-skipped tap changes nothing: no run, so no failure (or clear) of its own to show.
                switch await SlidesOneShot.run(busy: model.busy, error: { model.error }, { await model.command(entry.command, params) }) {
                case .skipped: break
                case .succeeded: failure = nil
                case .failed(let message): failure = message
                }
            }
        }
    }

    /// The editor's error banner (DeckScreen), inside the sheet: a localized lead line, the engine's message, Dismiss.
    /// The sheet stays open, as DeckControlForm does on a failed Apply.
    private func banner(_ error: String) -> some View {
        SenkoBanner(text: Text("Couldn't apply that change"), message: Text(verbatim: SlidesMessages.shown(error)),
                    symbol: "exclamationmark.triangle", lines: .wrap, severity: .warning, textIdentifier: "slides.moretools.error") {
            SenkoIconButton("xmark", label: "Dismiss", tone: .ember) {
                model.error = SlidesOneShot.errorAfterDismiss(model.error, shown: error); failure = nil
            }
            .accessibilityIdentifier("slides.moretools.error.dismiss")
        }
    }
}

/// A one-shot command from a Slides screen (Android twin: SlidesOneShot in SlidesMoreTools.kt). The model drops a
/// command while it is busy, so a busy tap is `.skipped` (nothing ran: no failure to show, nothing to close); a run
/// that ends with the model's error `.failed`; otherwise `.succeeded`. The Insert panel closes and More Tools clears its
/// banner only on `.succeeded`. Dismiss clears the model's error only while it is still the failure the screen shows.
@MainActor
enum SlidesOneShot {
    enum Outcome: Equatable { case skipped, succeeded, failed(String) }

    static func run(busy: Bool, error: () -> String?, _ work: () async -> Void) async -> Outcome {
        if busy { return .skipped }
        await work()
        return error().map(Outcome.failed) ?? .succeeded
    }

    /// The model's error after Dismiss on a banner that shows `shown` (a newer error from elsewhere stays).
    static func errorAfterDismiss(_ modelError: String?, shown: String) -> String? { modelError == shown ? nil : modelError }
}
