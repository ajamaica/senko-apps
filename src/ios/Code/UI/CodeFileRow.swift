import SwiftUI

/// What a tree row's hold menu or swipe asked for; the tree asks for a name, a folder or a confirmation.
enum CodeFileAction: Equatable {
    case newFile(in: String)
    case newFolder(in: String)
    case rename(String)
    case move(String)
    case delete(String)
}

/// One row of the Files tree: indent, a chevron for folders, the file-type icon (`SuiteFileIcon`) and the name. Ignored
/// and hidden entries are dimmed; the active tab's file is marked in ember. A tap opens a file in a preview tab (pinning
/// is the tab strip's double tap, or an edit). Hold (and swipe) for New file, New folder, Rename, Move and Delete. Android twin: the row in code/ui/CodeFileTree.kt.
struct CodeFileRow: View {
    let row: CodeFileTreeModel.Row
    let expanded: Bool
    let active: Bool
    let tap: () -> Void
    let action: (CodeFileAction) -> Void

    private var entry: CodeEntry { row.entry }
    /// New entries made from a file's menu go next to it.
    private var folder: String { entry.dir ? entry.path : (entry.path as NSString).deletingLastPathComponent }
    private var dimmed: Bool { entry.ignored || row.name.hasPrefix(".") }

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 8) {
                Group {
                    if entry.dir {
                        Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                            .senkoIcon(SenkoIconSize.small, weight: .medium).foregroundStyle(SenkoColor.secondary)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 14).accessibilityHidden(true)
                Image(systemName: SuiteFileIcon.outline(fileName: row.name, directory: entry.dir))
                    .senkoIcon(SenkoIconSize.inline).frame(width: 22)
                    .foregroundStyle(active ? SenkoColor.ember : SenkoColor.secondary).accessibilityHidden(true)
                Text(verbatim: row.name)
                    .senkoType(.body)
                    .italic(dimmed)
                    .foregroundStyle(active ? SenkoColor.ember : dimmed ? SenkoColor.secondary : SenkoColor.ink)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 12 + CGFloat(min(row.depth, 12)) * 16).padding(.trailing, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(active ? SenkoColor.ember.opacity(0.12) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: row.name))
        .accessibilityValue(accessibilityState)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("code.files.row.\(entry.path)")
        .contextMenu { menu }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { action(.delete(entry.path)) } label: { Label("Delete", systemImage: "trash") }
                .accessibilityIdentifier("code.files.swipe.delete")
            Button { action(.move(entry.path)) } label: { Label("Move", systemImage: "folder.badge.arrow.forward") }
                .accessibilityIdentifier("code.files.swipe.move")
            Button { action(.rename(entry.path)) } label: { Label("Rename", systemImage: "pencil") }
                .accessibilityIdentifier("code.files.swipe.rename")
        }
    }

    /// What VoiceOver says after the name: a folder's Expanded or Collapsed, then Ignored for an ignored entry.
    private var accessibilityState: Text {
        let parts = [entry.dir ? (expanded ? AppLocalized("Expanded") : AppLocalized("Collapsed")) : nil,
                     entry.ignored ? AppLocalized("Ignored") : nil].compactMap { $0 }
        return Text(verbatim: parts.joined(separator: ", "))
    }

    @ViewBuilder private var menu: some View {
        Button { action(.newFile(in: folder)) } label: { Label("New file", systemImage: "doc.badge.plus") }
            .accessibilityIdentifier("code.files.menu.newFile")
        Button { action(.newFolder(in: folder)) } label: { Label("New folder", systemImage: "folder.badge.plus") }
            .accessibilityIdentifier("code.files.menu.newFolder")
        Button { action(.rename(entry.path)) } label: { Label("Rename", systemImage: "pencil") }
            .accessibilityIdentifier("code.files.rename")
        Button { action(.move(entry.path)) } label: { Label("Move", systemImage: "folder.badge.arrow.forward") }
            .accessibilityIdentifier("code.files.move")
        Divider()
        Button(role: .destructive) { action(.delete(entry.path)) } label: { Label("Delete", systemImage: "trash") }
            .accessibilityIdentifier("code.files.delete")
    }
}
