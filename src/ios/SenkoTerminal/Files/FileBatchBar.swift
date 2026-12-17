import SwiftUI

/// The selection-mode card: Copy and Move. The count and Select All live in the navigation bar.
struct FileBatchBar: View {
    let count: Int
    let transferring: Bool
    let onCopy: () -> Void
    let onMove: () -> Void

    private var actionsEnabled: Bool { count > 0 && !transferring }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                action("Copy to…", symbol: "doc.on.doc", perform: onCopy)
                action("Move to…", symbol: "folder", perform: onMove)
            }
            .disabled(!actionsEnabled)
            .opacity(actionsEnabled ? 1 : SenkoOpacity.disabled)
            if transferring {
                SenkoSpinner()
                    .padding(.top, SenkoSpace.s4)
                    .accessibilityLabel(Text("Working"))
            }
        }
        .padding(.horizontal, SenkoSpace.s16)
        .padding(.vertical, SenkoSpace.s8)
        .foregroundStyle(SenkoColor.ink)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous)
            .strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
        .padding(.horizontal, SenkoSpace.s12)
        .padding(.bottom, SenkoSpace.s8)
    }

    /// Half of the card, tappable edge to edge.
    private func action(_ title: LocalizedStringKey, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: SenkoSpace.s4) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control)
                    .frame(height: SenkoIconSize.large) // Copy's stacked glyph is taller than Move's.
                    .accessibilityHidden(true)
                Text(title).senkoType(.caption)
            }
            .foregroundStyle(SenkoColor.ink)
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
