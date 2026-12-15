import SwiftUI

/// One tab of an editor's wide panel (Photos: Properties | History; Videos: Inspector | History). `testID` is the
/// whole accessibility identifier, so each editor keeps its own prefix.
protocol EditorPanelTab: Hashable, Identifiable {
    var title: String { get }
    var symbol: String { get }
    var testID: String { get }
    /// Draws the ember Senko mark instead of `symbol` (a Senko surface's tab).
    var senkoMark: Bool { get }
}

extension EditorPanelTab {
    var senkoMark: Bool { false }
}

/// The tabs as a segmented row of icon-and-label buttons: 44 pt tall, the selected one on the ember 12 % fill, radius 10.
struct EditorPanelTabs<Tab: EditorPanelTab>: View {
    let tabs: [Tab]
    @Binding var selection: Tab

    init(tabs: [Tab], selection: Binding<Tab>) {
        self.tabs = tabs
        _selection = selection
    }

    var body: some View {
        // Icon beside the title when every tab fits; otherwise (long words, such as German's "Eigenschaften", in the
        // 320 pt inspector) the icon goes above the title, so no title is cut.
        ViewThatFits(in: .horizontal) {
            row(stacked: false)
            row(stacked: true)
        }
    }

    private func row(stacked: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                let selected = selection == tab
                Button { selection = tab } label: {
                    label(tab, stacked: stacked)
                        .senkoType(stacked ? .caption : .body, emphasis: true)
                        .lineLimit(1).senkoFit(stacked ? .slight : nil)
                        .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.secondary)
                        .padding(.horizontal, stacked ? SenkoSpace.s2 : SenkoSpace.s8)
                        .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea)
                        .background(selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear,
                                    in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                        .overlay { if selected { RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember.opacity(0.35), lineWidth: SenkoBorder.regular) } }
                        .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                }
                .buttonStyle(.plain).hoverEffect(.highlight)
                .accessibilityIdentifier(tab.testID)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(SenkoSpace.s2)
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
    }

    @ViewBuilder private func label(_ tab: Tab, stacked: Bool) -> some View {
        if stacked {
            VStack(spacing: 2) { icon(tab); Text(verbatim: tab.title) }.padding(.vertical, 4)
        } else {
            // Never truncated: this row is only chosen when every title fits whole.
            Label { Text(verbatim: tab.title) } icon: { icon(tab) }.labelStyle(.titleAndIcon)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder private func icon(_ tab: Tab) -> some View {
        if tab.senkoMark { SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember) } else { Image(systemName: tab.symbol) }
    }
}
