import SwiftUI

/// The selection-mode card: the selected count, Select All, and the Copy and Move actions.
struct FileBatchBar: View {
    let count: Int
    let transferring: Bool
    let onSelectAll: () -> Void
    let onCopy: () -> Void
    let onMove: () -> Void

    private var actionsEnabled: Bool { count > 0 && !transferring }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    countLabel
                    Spacer(minLength: 8)
                    selectAll
                }
                VStack(alignment: .leading, spacing: 0) {
                    countLabel.padding(.top, SenkoSpace.s8)
                    selectAll
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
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
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .foregroundStyle(SenkoColor.ink)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous)
            .strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var countLabel: some View {
        Text("\(count) selected")
            .senkoType(.caption)
            .foregroundStyle(SenkoColor.secondary)
    }

    /// Never wraps: at large sizes the header stacks instead.
    private var selectAll: some View {
        Button(action: onSelectAll) {
            Label("Select all", systemImage: "checklist").labelStyle(.titleAndIcon).lineLimit(1).fixedSize()
        }
        .buttonStyle(.senko(.secondary, size: .compact))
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
