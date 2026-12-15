import SwiftUI

/// A pick-one row: title and optional detail, with an ember check trailing the chosen one. At least 48 tall.
struct SenkoChoiceRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey?
    let isSelected: Bool
    let action: () -> Void

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title; self.detail = detail; self.isSelected = isSelected; self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SenkoSpace.s12) {
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    Text(title).senkoType(.body).foregroundStyle(SenkoColor.ink)
                    if let detail { Text(detail).senkoType(.footnote).foregroundStyle(SenkoColor.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                }
            }
            .frame(minHeight: SenkoControl.hitArea)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
