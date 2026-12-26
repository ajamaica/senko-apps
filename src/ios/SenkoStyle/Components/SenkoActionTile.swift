import SwiftUI

/// One of the Document menu's actions (Share, Export, Print, Copy): an ember glyph over its label on `surface` with a
/// `line` border, radius 12, at least 62 tall, sharing its row's width. The label shrinks before it cuts. The caller
/// adds `.disabled`.
struct SenkoActionTile: View {
    static let minHeight: CGFloat = 62

    let title: LocalizedStringKey
    let symbol: String
    let id: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    init(_ title: LocalizedStringKey, symbol: String, id: String? = nil, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.id = id; self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: SenkoSpace.s4) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control)
                    .foregroundStyle(enabled ? SenkoColor.ember : SenkoColor.secondary)
                    .accessibilityHidden(true)
                Text(title).senkoType(.caption).lineLimit(1).senkoFit(.moderate)
                    .foregroundStyle(enabled ? SenkoColor.ink : SenkoColor.secondary)
            }
            .padding(SenkoSpace.s4)
            .frame(maxWidth: .infinity, minHeight: Self.minHeight)
            .senkoCard()
            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
        .accessibilityIdentifier(id ?? "")
    }
}
