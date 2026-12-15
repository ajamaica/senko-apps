import SwiftUI

/// One listing row: icon (with a link badge), name, "size · date", and trailing controls.
struct FileBrowserRow<Actions: View>: View {
    let item: FileItem
    let selecting: Bool
    let selected: Bool
    let highlighted: Bool
    let onOpen: () -> Void
    let onExport: () -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    if selecting {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .senkoIcon(SenkoIconSize.control)
                            .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.secondary)
                            .accessibilityHidden(true)
                    }
                    icon
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .senkoType(.body)
                            .foregroundStyle(SenkoColor.ink)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        if !item.detailText.isEmpty {
                            Text(item.detailText)
                                .senkoType(.micro)
                                .foregroundStyle(SenkoColor.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 4)
                    if item.isDirectory && !selecting {
                        Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.small, weight: .semibold)
                            .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(item.isSymlink ? Text("Link") : Text(verbatim: ""))
            .accessibilityAddTraits(selecting && selected ? .isSelected : [])
            .accessibilityHint(hint)

            if !selecting {
                if !item.isDirectory {
                    Button(action: onExport) {
                        Label("Export", systemImage: "square.and.arrow.up")
                            .labelStyle(.iconOnly)
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Export"))
                    .accessibilityValue(Text(item.name))
                }
                Menu {
                    actions()
                } label: {
                    Label("Actions", systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Actions"))
                .accessibilityValue(Text(item.name))
            }
        }
        .tint(SenkoColor.ember)
        .listRowBackground(rowBackground)
    }

    private var rowBackground: Color {
        if highlighted { return SenkoColor.ember.opacity(0.18) }
        return selecting && selected ? SenkoColor.raised : .clear
    }

    private var icon: some View {
        SenkoRowGlyph(item.rowSymbol, size: SenkoIconSize.large, width: .display)
            .foregroundStyle(item.isDirectory ? SenkoColor.secondary : SenkoColor.ink)
            .frame(minHeight: SenkoControl.hitArea)
            .overlay(alignment: .bottomLeading) {
                if item.isSymlink {
                    Image(systemName: "arrow.up.forward.circle.fill")
                        .senkoIcon(SenkoIconSize.small)
                        .foregroundStyle(SenkoColor.secondary)
                        .background(Circle().fill(SenkoColor.paper))
                        .padding(.bottom, 6)
                }
            }
            .accessibilityHidden(true)
    }

    private var hint: Text {
        if selecting { return Text("Selects or deselects this item") }
        return item.isDirectory ? Text("Opens this folder") : Text("Shows a preview")
    }
}
