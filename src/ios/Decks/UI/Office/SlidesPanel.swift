import SwiftUI

/// One group of the shell's tool panel (docs/design/senko-style.md, "Office app shell"): Format, with the selection's own
/// tabs, Insert's tiles, Design or Animate. More Tools… ends each. The slide stays usable above the panel's sheet; what a
/// tool opens over the editor waits for that sheet (`SlidesRouterAfterPanel`).
struct SlidesPanel: View {
    @Bindable var model: DeckModel
    let group: String
    /// Format's tab, kept per window.
    @Binding var tab: SlidesFormatTab

    /// Format's tabs for the selection; Design and Animate are groups of their own.
    private var tabs: [SlidesFormatTab] { SlidesPanel.formatTabs(model.selectionFormat) }

    /// The tab whose tools show.
    private var shown: SlidesFormatTab {
        switch group {
        case "design": .design
        case "animate": .animate
        default: SlidesFormatTab.resolve(tab, in: tabs)
        }
    }

    static func formatTabs(_ format: SlideSelectionFormat) -> [SlidesFormatTab] {
        format.phoneTabs.filter { $0 != .design && $0 != .animate }
    }

    var body: some View {
        Group {
            if group == "insert" {
                insert
            } else {
                VStack(spacing: SenkoSpace.s12) {
                    if group == "format", tabs.count > 1 { tabPicker.padding(.horizontal, SenkoSpace.s16) }
                    tools
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("slides.format.sheet")
            }
        }
        .foregroundStyle(SenkoColor.ink)
        .tint(SenkoColor.ember)
        .modifier(SlidesRouterAfterPanel(closesPanel: group == "insert"))
    }

    private var tabPicker: some View {
        Picker("Tab", selection: Binding(get: { shown }, set: { tab = $0 })) {
            ForEach(tabs, id: \.self) { item in
                Text(SlidesWords.phoneTab(item)).tag(item).accessibilityIdentifier(item.id)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("slides.format.tab")
    }

    // MARK: Format, Design, Animate

    private var tools: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SenkoSpace.s14) {
                ForEach(Array(SlideRibbon.phoneRows(shown).enumerated()), id: \.offset) { _, row in
                    if row.contains(where: \.isSwatch) {
                        // A swatch grid wraps across the panel's width: each control of the row on its own line.
                        ForEach(row, id: \.self, content: tool)
                    } else if row.count > 2, row.contains(where: { $0.width == SlideRibbon.labelled }) {
                        // Worded tiles side by side while their names fit whole; else two to a line (a narrow
                        // phone, a long language), where a name has room to wrap.
                        ViewThatFits(in: .horizontal) {
                            line(row)
                            VStack(alignment: .leading, spacing: SenkoSpace.s14) {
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
            .padding(.horizontal, SenkoSpace.s16)
            .padding(.bottom, SenkoSpace.s24)
        }
        // Each tab starts at its top.
        .id(shown)
    }

    private func line(_ row: [SlideRibbon.Tool]) -> some View {
        HStack(spacing: SenkoSpace.s8) {
            ForEach(row, id: \.self, content: tool)
            if row.allSatisfy({ $0.width <= SlideRibbon.menu }) { Spacer(minLength: 0) }
        }
    }

    /// More Tools opens on the open tab's catalog group (a video or audio selection's Picture tab opens Media).
    private func tool(_ tool: SlideRibbon.Tool) -> SlidesToolView {
        SlidesToolView(model: model, tool: tool, style: .sheet, owner: "slides.format",
                       moreGroup: SlideRibbon.moreToolsGroup(shown, kind: model.selectionFormat.kind))
    }

    // MARK: Insert

    /// The Insert tab's tiles, then More Tools; an insert closes the panel's sheet.
    private var insert: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: SenkoSpace.s10)], spacing: SenkoSpace.s10) {
                ForEach(SlideRibbon.insertGrid, id: \.self) { tool in
                    SlidesToolView(model: model, tool: tool, style: .grid, owner: "slides.insert", moreGroup: SlideRibbon.moreToolsGroup(.insert))
                }
            }
            .padding(.horizontal, SenkoSpace.s16)
            .padding(.bottom, SenkoSpace.s24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.insert")
    }
}

private extension SlideRibbon.Tool {
    var isSwatch: Bool { if case .swatch = action { true } else { false } }
}
