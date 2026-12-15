import SwiftUI

// MARK: - Delete

/// Asks before deleting one or more chats. Files the chats made are listed with a
/// tick box each; nothing is ticked, so they're kept unless the user ticks them.
struct DeleteConfirmSheet: View {
    @Binding var info: SessionDeleteInfo?
    let isLoading: Bool
    /// Called with the ids of the files to delete with the chats.
    let onDelete: (Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var marked: Set<String> = []

    private var ready: Bool { !isLoading && info != nil }
    private var artifacts: [ChatArtifact] { info?.artifacts ?? [] }
    private var allMarked: Bool { !artifacts.isEmpty && marked.count == artifacts.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // A plain String on purpose, as before: shown as written.
                Text(title)
                    .senkoType(.title)
                    .accessibilityAddTraits(.isHeader)
                    .foregroundStyle(SenkoColor.ink)
                if let info, ready {
                    details(info)
                } else {
                    VStack(spacing: SenkoSpace.s8) {
                        SenkoSpinner()
                        Text("Preparing…").senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Preparing…"))
                    .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 32)
            .padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Side by side when they fit, stacked (Delete first) when they don't.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { cancelButton; deleteButton }
                VStack(spacing: 12) { deleteButton; cancelButton }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(SenkoColor.paper)
        }
        .background(SenkoColor.paper)
        // With files to choose from the sheet opens full height; otherwise it stays short.
        .presentationDetents(dynamicTypeSize.isAccessibilitySize || !artifacts.isEmpty ? [.large] : [.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(SenkoRadius.sheet)
        .presentationBackground(SenkoColor.paper)
    }

    private var height: CGFloat { (info?.totalFileCount ?? 0) > 0 ? 270 : 250 }

    private var title: String {
        guard let info, info.sessionCount > 1 else { return "Delete chat?" }
        return "Delete \(info.sessionCount) chats?"
    }

    @ViewBuilder private func details(_ info: SessionDeleteInfo) -> some View {
        Text(info.sessionCount == 1
             ? "This chat and its messages will be permanently deleted. This can’t be undone."
             : "These chats and their messages will be permanently deleted. This can’t be undone.")
            .senkoType(.body)
            .foregroundStyle(SenkoColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if !artifacts.isEmpty {
            files(multipleChats: info.sessionCount > 1)
        }
    }

    private func files(multipleChats: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(multipleChats ? "Files from these chats" : "Files from this chat")
                    .senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button {
                    marked = allMarked ? [] : Set(artifacts.map(\.id))
                } label: {
                    Label(allMarked ? "Keep all" : "Delete all",
                          systemImage: allMarked ? "arrow.uturn.backward" : "checklist.checked")
                        .senkoType(.footnote, emphasis: true)
                        .foregroundStyle(SenkoColor.ember)
                        .frame(minHeight: SenkoControl.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("history.delete.toggleAll")
            }
            VStack(spacing: 0) {
                ForEach(Array(artifacts.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().overlay(SenkoColor.line).padding(.leading, 52) }
                    row(item, showChat: multipleChats)
                }
            }
            .senkoCard(large: true)
            Label(marked.count == artifacts.count ? "Ticked files are deleted with the chat."
                  : "Unticked files move to Files › Senko › shared › Kept from chats.",
                  systemImage: marked.count == artifacts.count ? "trash" : "folder")
                .senkoType(.caption)
                .foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ item: ChatArtifact, showChat: Bool) -> some View {
        let on = marked.contains(item.id)
        let size = ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
        let detail = item.isDirectory ? AppLocalized("\(item.fileCount) files · \(size)") : size
        return Button {
            if on { marked.remove(item.id) } else { marked.insert(item.id) }
        } label: {
            HStack(spacing: 12) {
                SenkoRowGlyph(on ? "checkmark.square.fill" : "square", width: .settings)
                    .foregroundStyle(on ? SenkoColor.error : SenkoColor.secondary)
                SenkoRowGlyph(Self.symbol(for: item), width: .control)
                    .foregroundStyle(SenkoColor.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name)
                        .senkoType(.body, emphasis: true)
                        .foregroundStyle(SenkoColor.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: showChat && !item.chatTitle.isEmpty ? "\(detail) · \(item.chatTitle)" : detail)
                        .senkoType(.caption)
                        .foregroundStyle(SenkoColor.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(on ? "Delete" : "Keep")
                    .senkoType(.caption, emphasis: true)
                    .foregroundStyle(on ? SenkoColor.error : SenkoColor.secondary)
            }
            .padding(.horizontal, SenkoSpace.s12)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .senkoAnimation(.quick, value: on)
        .accessibilityLabel(Text(verbatim: "\(item.name), \(detail)"))
        .accessibilityValue(on ? Text("Will be deleted") : Text("Will be kept"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("history.delete.file")
    }

    private static func symbol(for item: ChatArtifact) -> String {
        if item.isDirectory { return "folder" }
        switch ArtifactKind.forFile(item.name) {
        case .web: return "globe"
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .document: return "doc.richtext"
        case .text: return "doc.text"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .file: return "doc"
        }
    }

    private var cancelButton: some View {
        Button { dismiss() } label: {
            Label("Cancel", systemImage: "xmark").frame(maxWidth: .infinity)
        }
        .buttonStyle(.senko(.secondary))
        .accessibilityIdentifier("history.delete.cancel")
    }

    private var deleteButton: some View {
        Button(role: .destructive) { onDelete(marked) } label: {
            Label("Delete", systemImage: "trash").frame(maxWidth: .infinity)
        }
        .buttonStyle(.senko(.destructive))
        .accessibilityIdentifier("history.delete.confirm")
        .disabled(!ready)
    }
}

// MARK: - Rename

/// Renames a chat; the category is passed back unchanged.
struct SessionEditSheet: View {
    let session: ChatSession
    let onSave: (String, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editTitle = ""
    @FocusState private var titleFocused: Bool

    private var newTitle: String { editTitle.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Conversation title") {
                    TextField("Conversation title", text: $editTitle)
                        .senkoType(.body)
                        .accessibilityIdentifier("Session title")
                        .focused($titleFocused)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .frame(minHeight: 48)
                }
                .listRowBackground(SenkoColor.surface)
            }
            .senkoSettingsPage()
            .navigationTitle("Rename chat")
            .navigationBarTitleDisplayMode(.inline)
            .senkoQuickEditBar(confirmLabel: "Save", confirmDisabled: newTitle.isEmpty,
                               onCancel: { dismiss() }, onConfirm: save)
            .onAppear {
                editTitle = session.title ?? ""
                titleFocused = true
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func save() {
        if !newTitle.isEmpty { onSave(newTitle, session.category) }
    }
}
