import SwiftUI

/// An editor's bottom tool dock (phone and Duo folded): each group an icon over its name, ink, ember with the tone
/// fill while its tools are open, `secondary` while unavailable; 52 tall on `paper` with a `line` hairline over it. The
/// one app action sits last and draws in `ember`.
struct SenkoToolDock: View {
    struct Item: Identifiable {
        let title: LocalizedStringKey
        let symbol: String
        let id: String
        var selected = false
        var enabled = true
        var isAction = false
        let action: () -> Void
    }

    let items: [Item]

    /// The groups in their order, then the action.
    private var ordered: [Item] { items.filter { !$0.isAction } + items.filter(\.isAction) }

    var body: some View {
        HStack(spacing: SenkoSpace.s4) {
            ForEach(ordered) { item in
                Button(action: item.action) {
                    VStack(spacing: SenkoSpace.s4) {
                        Image(systemName: item.symbol).senkoIcon(SenkoIconSize.control).frame(height: 22)
                        Text(item.title).senkoType(.caption).lineLimit(1).senkoFit(.moderate)
                    }
                    .foregroundStyle(foreground(item))
                    .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea)
                    .background(item.selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear,
                                in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                }
                .buttonStyle(.plain)
                .disabled(!item.enabled)
                .accessibilityAddTraits(item.selected ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Label(item.title, systemImage: item.symbol) }
                .accessibilityIdentifier(item.id)
            }
        }
        .padding(.horizontal, SenkoSpace.s8)
        .frame(minHeight: OfficeShellMetrics.dock)
        .overlay(alignment: .top) {
            Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
        }
        .background(SenkoColor.paper)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
    }

    private func foreground(_ item: Item) -> Color {
        guard item.enabled else { return item.selected ? SenkoColor.ember : SenkoColor.secondary }
        return item.selected || item.isAction ? SenkoColor.ember : SenkoColor.ink
    }
}
