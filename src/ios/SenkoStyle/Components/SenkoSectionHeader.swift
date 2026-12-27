import SwiftUI

/// A section's name over its items, with "View all ›" at the trailing end: the name in `caption` emphasis `secondary`,
/// the link in `caption` emphasis `ember` (small text and a chevron, not a pill), a 48 pt target, 8 above and 4 below.
/// Home's Artifacts and On the web. Without `viewAll` it is the name alone (the Document menu's sections).
struct SenkoSectionHeader: View {
    let title: LocalizedStringKey
    var actionID: String?
    var viewAll: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: SenkoSpace.s8) {
            Text(title).senkoType(.caption, emphasis: true)
                .foregroundStyle(SenkoColor.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let viewAll {
                Button(action: viewAll) {
                    HStack(spacing: SenkoSpace.s4) {
                        Text("View all")
                        Image(systemName: "chevron.forward").imageScale(.small)
                            .flipsForRightToLeftLayoutDirection(true).accessibilityHidden(true)
                    }
                    .senkoType(.caption, emphasis: true)
                    .foregroundStyle(SenkoColor.ember)
                    .frame(minHeight: SenkoControl.hitArea)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityIdentifier(actionID ?? "")
            }
        }
        .padding(.top, SenkoSpace.s8)
        .padding(.bottom, SenkoSpace.s4)
    }
}
