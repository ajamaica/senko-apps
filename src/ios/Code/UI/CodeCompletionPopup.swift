import SwiftUI

/// A running server's completion list under the caret (above it when there is no room): up to eight 44-point rows that
/// scroll, each a button with the kind's icon, the label and the detail line, the selected row marked (↑ / ↓ move it,
/// Return or Tab put it in, Esc or a tap elsewhere closes the list). Every text is the server's: shown plain through
/// `CodeServerText` (hidden characters visible, cut at the engine's 1 KiB), never as Markdown or a link. The list is
/// `code.completion.popup`; rows are `code.completion.item.<n>`. Android twin: code/ui/CodeCompletionPopup.kt.
struct CodeCompletionPopup: View {
    let shown: CodeCompletionShown
    let choose: (Int) -> Void

    static let width: CGFloat = 300
    static let rowHeight: CGFloat = 48

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.shown.enumerated()), id: \.offset) { index, item in
                            row(index, item).id(index)
                        }
                    }
                }
                .frame(height: CGFloat(min(shown.shown.count, CodeCompletionShown.maxRows)) * Self.rowHeight)
                .onChange(of: shown.selected) { _, selected in proxy.scrollTo(selected) }
            }
            if let documentation = shown.shown.indices.contains(shown.selected) ? shown.shown[shown.selected].documentation : nil,
               !documentation.isEmpty {
                Rectangle().fill(SenkoColor.line).frame(height: 1)
                Text(verbatim: CodeServerText.shown(documentation, bytes: CodeServerText.itemBytes))
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    .lineLimit(3).padding(.horizontal, 12).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("code.completion.documentation")
            }
        }
        .frame(width: Self.width)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        .shadow(color: SenkoColor.shadow, radius: SenkoElevation.popup, y: SenkoSpace.s4)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Suggestions"))
        .accessibilityIdentifier("code.completion.popup")
    }

    private func row(_ index: Int, _ item: CodeCompletionItem) -> some View {
        let label = CodeServerText.shown(item.label, bytes: CodeServerText.itemBytes)
        let detail = Self.detail(item)
        return Button { choose(index) } label: {
            HStack(spacing: 10) {
                Image(systemName: Self.symbol(item.kind)).senkoIcon(SenkoIconSize.inline).foregroundStyle(SenkoColor.secondary)
                    .frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: label).senkoMono(.headline, plain: true).foregroundStyle(SenkoColor.ink).lineLimit(1)
                    if let detail {
                        Text(verbatim: detail).senkoType(.micro).foregroundStyle(SenkoColor.secondary)
                            .lineLimit(1).accessibilityIdentifier("code.completion.detail.\(index)")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
            .background(index == shown.selected ? SenkoColor.raised : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: detail.map { "\(label), \($0)" } ?? label))
        .accessibilityAddTraits(index == shown.selected ? .isSelected : [])
        .accessibilityIdentifier("code.completion.item.\(index)")
    }

    /// An item's detail line as shown (the server's text, plain, one line), nil without one.
    static func detail(_ item: CodeCompletionItem) -> String? {
        guard let detail = item.detail, !detail.isEmpty else { return nil }
        return CodeServerText.shown(detail, bytes: CodeServerText.itemBytes)
    }

    /// The icon for an LSP CompletionItemKind (1–25); anything else a plain code symbol.
    static func symbol(_ kind: Int?) -> String {
        switch kind {
        case 1: "textformat"
        case 2: "m.square"
        case 3: "f.cursive"
        case 4: "hammer"
        case 5, 10: "p.square"
        case 6: "x.squareroot"
        case 7: "c.square"
        case 8: "i.square"
        case 9: "shippingbox"
        case 11: "ruler"
        case 12, 21: "number"
        case 13, 20: "list.bullet"
        case 14: "key"
        case 15: "text.append"
        case 16: "paintpalette"
        case 17: "doc"
        case 18: "arrow.turn.down.right" // direction: absolute (the suggestions popup is a left-to-right code island)
        case 19: "folder"
        case 22: "s.square"
        case 23: "bolt"
        case 24: "plus.forwardslash.minus"
        case 25: "t.square"
        default: "chevron.left.forwardslash.chevron.right"
        }
    }
}
