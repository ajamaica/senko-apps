import SwiftUI

/// The Aa format sheet and its 320-wide side panel (spec §4.3): Docs' header (Undo, Redo, Close; no Draft with
/// Senko), pill tabs from the selection (SlideSelectionFormat.phoneTabs), then the tab's rows of Slides controls and
/// More Tools. A tab the selection no longer has falls back to the first. Android twin: SlidesFormatSheet.kt.
struct SlidesFormatSheet: View {
    enum Presentation { case sheet, panel }

    @Bindable var model: DeckModel
    var presentation: Presentation = .sheet
    @Binding var tab: SlidesFormatTab
    let close: () -> Void

    private var tabs: [SlidesFormatTab] { model.selectionFormat.phoneTabs }
    private var shown: SlidesFormatTab { SlidesFormatTab.resolve(tab, in: tabs) }
    /// More Tools opens on the open tab's catalog group (a video or audio selection's Picture tab opens Media).
    private var moreGroup: String { SlideRibbon.moreToolsGroup(shown, kind: model.selectionFormat.kind) }

    var body: some View {
        VStack(spacing: 12) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(SlideRibbon.phoneRows(shown).enumerated()), id: \.offset) { _, row in
                        if row.contains(where: \.isSwatch) {
                            // A swatch grid wraps across the sheet's width: each control of the row on its own line.
                            ForEach(row, id: \.self, content: tool)
                        } else if row.count > 2, row.contains(where: { $0.width == SlideRibbon.labelled }) {
                            // Worded tiles side by side while their names fit whole; else two to a line (a narrow
                            // phone, a long language), where a name has room to wrap.
                            ViewThatFits(in: .horizontal) {
                                line(row)
                                VStack(alignment: .leading, spacing: 14) {
                                    ForEach(Array(stride(from: 0, to: row.count, by: 2)), id: \.self) { start in
                                        line(Array(row[start..<min(start + 2, row.count)]))
                                    }
                                }
                            }
                        } else {
                            line(row)
                        }
                    }
                    tool(.moreTools)
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.top, 16)
        .padding(.horizontal, 16)
        .frame(maxHeight: presentation == .panel ? .infinity : nil, alignment: .top)
        .background(SenkoColor.surface.ignoresSafeArea())
        .foregroundStyle(SenkoColor.ink)
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(presentation == .panel ? "slides.format.panel" : "slides.format.sheet")
        .onChange(of: tabs) { _, now in tab = SlidesFormatTab.resolve(tab, in: now) }
        .onAppear { tab = shown }
    }

    private func line(_ row: [SlideRibbon.Tool]) -> some View {
        HStack(spacing: 8) {
            ForEach(row, id: \.self, content: tool)
            if row.allSatisfy({ $0.width <= SlideRibbon.menu }) { Spacer(minLength: 0) }
        }
    }

    private func tool(_ tool: SlideRibbon.Tool) -> SlidesToolView {
        SlidesToolView(model: model, tool: tool, style: .sheet, owner: "slides.format", moreGroup: moreGroup)
    }

    /// The tabs beside the buttons when they fit, else under them, wrapping onto more lines at large text sizes so
    /// every tab stays on screen (OfficeFormatSheet's header).
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s12) {
                pills(wrapping: false).fixedSize()
                Spacer(minLength: 0)
                headerButtons
            }
            VStack(alignment: .leading, spacing: SenkoSpace.s10) {
                HStack(spacing: SenkoSpace.s12) {
                    Spacer(minLength: 0)
                    headerButtons
                }
                pills(wrapping: true).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Docs' pill tabs: the open one filled with the accent, a tab bar to VoiceOver.
    private func pills(wrapping: Bool) -> some View {
        let layout = wrapping ? AnyLayout(OfficeFlowLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(tabs, id: \.self) { item in
                let on = item == shown
                Button { tab = item } label: {
                    Text(SlidesWords.phoneTab(item))
                        .senkoType(.body, emphasis: true)
                        .foregroundStyle(on ? SenkoColor.onEmber : SenkoColor.ink)
                        .padding(.horizontal, SenkoSpace.s14)
                        .frame(minHeight: 44)
                        .background(on ? SenkoColor.ember : SenkoColor.raised, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier(item.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .accessibilityIdentifier("slides.format.tabs")
    }

    @ViewBuilder private var headerButtons: some View {
        Button { Task { await model.command("edit.undo") } } label: { Image(systemName: "arrow.uturn.backward").senkoIcon(SenkoIconSize.control).frame(minWidth: 44, minHeight: 44) }
            .disabled(!model.enabled("edit.undo"))
            .accessibilityLabel(AppLocalized("Undo"))
            .accessibilityIdentifier("slides.format.undo")
        Button { Task { await model.command("edit.redo") } } label: { Image(systemName: "arrow.uturn.forward").senkoIcon(SenkoIconSize.control).frame(minWidth: 44, minHeight: 44) }
            .disabled(!model.enabled("edit.redo"))
            .accessibilityLabel(AppLocalized("Redo"))
            .accessibilityIdentifier("slides.format.redo")
        Button(action: close) {
            Image(systemName: "xmark.circle.fill").senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.secondary).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(AppLocalized("Close"))
        .accessibilityIdentifier("slides.format.close")
    }
}

private extension SlideRibbon.Tool {
    var isSwatch: Bool { if case .swatch = action { true } else { false } }
}

/// The + insert grid (spec §4.3): the Insert tab's tiles, then More Tools; an insert closes it.
struct SlidesInsertGrid: View {
    @Bindable var model: DeckModel
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                    ForEach(SlideRibbon.insertGrid, id: \.self) { tool in
                        SlidesToolView(model: model, tool: tool, style: .grid, owner: "slides.insert", moreGroup: SlideRibbon.moreToolsGroup(.insert))
                    }
                }
                .padding(16)
            }
            .background(SenkoColor.surface)
            .senkoNavigationTitle(Text(AppLocalized("Insert")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalized("Close"), action: close).accessibilityIdentifier("slides.insert.close")
                }
            }
        }
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.insert")
        .transformEnvironment(\.slidesRouter) { router in
            let previous = router.dismiss
            router.dismiss = { previous(); close() }
        }
    }
}
