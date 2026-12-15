import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct SkillDetailsScreen: View {
    let id: String
    @ObservedObject var store: SkillStore
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var name = ""
    @State private var picker = false
    @State private var deleting = false
    @State private var operation = SkillOperation.idle
    @State private var work: Task<Void, Never>?
    @State private var files: [String] = []
    @State private var modified: Date?
    private var skill: Skill? { store.skills.first { $0.id == id } }

    var body: some View {
        Form {
            if let skill {
                Section {
                    if renaming {
                        TextField("Name", text: $name).textInputAutocapitalization(.never)
                        HStack {
                            Button("Save", systemImage: "checkmark") { store.renameSkill(id, newName: name); renaming = false; refresh() }
                                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Spacer()
                            Button("Cancel", systemImage: "xmark", role: .cancel) { renaming = false }
                        }
                    } else {
                        Button { name = skill.name; renaming = true } label: {
                            HStack {
                                Text(skill.name).foregroundStyle(skill.name == SkillDocument.defaultName ? SenkoColor.error : SenkoColor.ink)
                                Spacer()
                                Image(systemName: "pencil").foregroundStyle(SenkoColor.secondary)
                            }
                        }.accessibilityLabel("Rename skill").disabled(operation.isRunning)
                    }
                    LabeledContent("Version", value: skill.version)
                    if let modified { LabeledContent("Date Modified", value: skillRelativeTime(modified)) }
                    LabeledContent("Source") { Text(skillSourceLabel(skill.importSource)) }
                    LabeledContent("Usage") { Text(usageLabel) }
                }.listRowBackground(SenkoColor.surface)
                Section {
                    SkillOperationRow(operation: operation)
                    if case .url = skill.importSource {
                        Button("Update from URL", systemImage: "link") { updateFromURL() }.disabled(operation.isRunning)
                    }
                    Button("Update from File", systemImage: "doc") { picker = true }.disabled(operation.isRunning)
                    Button("Rescan from Disk", systemImage: "arrow.clockwise") { store.rescanFromDisk(id); refresh() }.disabled(operation.isRunning)
                    Button("Sync now", systemImage: "arrow.triangle.2.circlepath") {
                        store.forceMarkDirty(id)
                        SyncCore.shared.scheduleSend(delay: 0)
                        operation = .message(AppLocalized("Skill queued for sync."))
                    }.disabled(!SyncV2Bootstrap.isEnabled || operation.isRunning)
                }.listRowBackground(SenkoColor.surface)
                Section("Preview") {
                    let preview = skill.body.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.prefix(5).joined(separator: "\n")
                    Text(preview).senkoType(.headline, plain: true).textSelection(.enabled)
                }.listRowBackground(SenkoColor.surface)
                Section("Files") {
                    ForEach(files, id: \.self) { path in
                        NavigationLink(path) { SkillTextEditor(id: id, path: path, store: store) }.disabled(operation.isRunning)
                    }
                }.listRowBackground(SenkoColor.surface)
                Section {
                    Button("Export skill", systemImage: "square.and.arrow.up") { export(skill) }.disabled(operation.isRunning)
                    Button(role: .destructive) { deleting = true } label: {
                        SenkoSettingsRowLabel(title: "Delete Skill", symbol: "trash", color: SenkoColor.error)
                    }.disabled(operation.isRunning)
                }.listRowBackground(SenkoColor.surface)
            } else {
                SenkoSectionEmpty("Skill unavailable", systemImage: "doc.questionmark", message: "This skill is no longer in your library.")
                    .listRowBackground(Color.clear)
            }
        }.senkoSettingsChrome().navigationTitle("Skill details")
            .onAppear { refresh() }
            .onReceive(store.$skills) { _ in refresh() }
            .alert("Delete Skill", isPresented: $deleting) {
                Button("Delete", role: .destructive) { work?.cancel(); store.deleteSkill(id); dismiss() }
                Button("Cancel", role: .cancel) {}
            } message: { Text(skill?.name ?? "") }
            .fileImporter(isPresented: $picker, allowedContentTypes: skillImportTypes, allowsMultipleSelection: false) { result in
                do {
                    guard let url = try result.get().first else { return }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    operation = .message(try SkillSettingsFiles().pick(url).apply(text: { try store.updateSkillContent(id, newContent: $0) }, archive: { try store.importFromArchive(at: $0) }))
                    refresh()
                } catch { operation = .failed(error.localizedDescription) }
            }
            .sheet(isPresented: Binding(get: { operation.shareURL != nil }, set: { if !$0 { operation = .idle } })) {
                if let url = operation.shareURL { SkillExportSheet(url: url) }
            }
    }

    private var usageLabel: LocalizedStringKey {
        switch store.usageFrequency(for: id) {
        case .never: return "Never"
        case .low: return "Low"
        case .regular: return "Regular"
        case .high: return "High"
        }
    }
    private func refresh() {
        files = store.listSkillFiles(id)
        modified = SkillSettingsFiles().latestModification(in: store.skillDirectoryURL(for: id))
    }
    private func updateFromURL() {
        guard !operation.isRunning else { return }
        operation = .running
        work = Task { @MainActor in
            do {
                let result = try await store.updateFromURL(id)
                try Task.checkCancellation()
                switch result {
                case .success: operation = .message(AppLocalized("Skill updated."))
                case .partialSuccess(let warning): operation = .message(warning)
                }
                refresh()
            } catch is CancellationError { operation = .idle }
            catch { operation = .failed(error.localizedDescription) }
        }
    }
    private func export(_ skill: Skill) {
        guard !operation.isRunning else { return }
        operation = .running
        let directory = store.skillDirectoryURL(for: id), name = skill.name
        work = Task { @MainActor in
            do {
                let url = try await Task.detached { try SkillSettingsFiles().export(directory: directory, name: name) }.value
                try Task.checkCancellation()
                operation = .share(url)
            } catch is CancellationError { operation = .idle }
            catch { operation = .failed(error.localizedDescription) }
        }
    }
}

@MainActor
private struct SkillTextEditor: View {
    let id: String
    let path: String
    @ObservedObject var store: SkillStore
    @State private var draft: SkillFileDraft?
    @State private var error: String?
    var body: some View {
        VStack(spacing: 12) {
            if let error { Text(error).foregroundStyle(SenkoColor.ember).padding(.horizontal).accessibilityIdentifier("skills.fileError") }
            if draft != nil {
                TextEditor(text: Binding(get: { draft?.content ?? "" }, set: { draft?.content = $0 }))
                    .senkoType(.headline, plain: true).monospaced().scrollContentBackground(.hidden).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("Skill text")
            } else {
                ContentUnavailableView {
                    Label("File unavailable", systemImage: "doc.questionmark")
                } actions: { Button("Retry", systemImage: "arrow.clockwise") { load() } }
            }
        }.background(SenkoColor.paper).navigationTitle(path).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(draft?.isDirty != true) } }
            .onAppear { if draft == nil { load() } }
    }
    private func load() {
        guard let content = store.readSkillFile(id, relativePath: path) else {
            error = AppLocalized("Couldn’t read this skill file.")
            return
        }
        draft = SkillFileDraft(content: content)
        error = nil
    }
    private func save() {
        do {
            try draft?.save { try store.writeSkillFile(id, relativePath: path, content: $0) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct SkillExportSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [SkillArchiveActivityItem(url: url)], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
private final class SkillArchiveActivityItem: NSObject, UIActivityItemSource {
    private let url: URL
    init(url: URL) { self.url = url }
    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any { url }
    func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { url }
    func activityViewController(_ activityViewController: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String { UTType.zip.identifier }
    func activityViewController(_ activityViewController: UIActivityViewController, subjectForActivityType activityType: UIActivity.ActivityType?) -> String { url.lastPathComponent }
}
