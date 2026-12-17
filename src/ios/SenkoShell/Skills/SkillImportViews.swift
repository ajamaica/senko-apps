import SwiftUI
import UniformTypeIdentifiers

let skillImportTypes: [UTType] = [.plainText, .zip, UTType(filenameExtension: "skill") ?? .data]

@MainActor
struct SkillImportPanel: View {
    @ObservedObject var store: SkillStore
    @Environment(\.dismiss) private var dismiss
    @State private var method = Method.file
    @State private var link = ""
    @State private var content = ""
    @State private var picker = false
    @State private var operation = SkillOperation.idle
    @State private var importTask: Task<Void, Never>?
    private enum Method: Int { case file, url, paste }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Import", selection: $method) {
                        Text("File").tag(Method.file)
                        Text("URL").tag(Method.url)
                        Text("Paste").tag(Method.paste)
                    }.pickerStyle(.segmented).disabled(operation.isRunning)
                }.listRowBackground(SenkoColor.surface)
                Section {
                    switch method {
                    case .file:
                        Button("Choose File…", systemImage: "doc") { picker = true }.frame(minHeight: 48).disabled(operation.isRunning)
                    case .url:
                        TextField("GitHub URL", text: $link).keyboardType(.URL).keepsLeftToRight().textInputAutocapitalization(.never).autocorrectionDisabled()
                    case .paste:
                        TextEditor(text: $content).senkoType(.headline, plain: true).monospaced().frame(minHeight: 250).scrollContentBackground(.hidden).accessibilityLabel("Skill text")
                    }
                }.listRowBackground(SenkoColor.surface)
                SkillOperationRow(operation: operation).listRowBackground(SenkoColor.surface)
            }.senkoSettingsChrome().senkoNavigationTitle(Text("Import skill"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { importTask?.cancel(); dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import") { startImport() }
                            .disabled(operation.isRunning || method == .file || (method == .url ? link : content).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .fileImporter(isPresented: $picker, allowedContentTypes: skillImportTypes, allowsMultipleSelection: false) { result in
                    do {
                        guard let url = try result.get().first else { return }
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        _ = try SkillSettingsFiles().pick(url).apply(text: { _ = try store.importSkill(content: $0) }, archive: { try store.importFromArchive(at: $0) })
                        dismiss()
                    } catch { operation = .failed(error.localizedDescription) }
                }
                .onDisappear { importTask?.cancel() }
        }
    }
    private func startImport() {
        guard !operation.isRunning else { return }
        operation = .running
        let source = method, submittedLink = link, submittedContent = content
        importTask = Task { @MainActor in
            do {
                if source == .url { _ = try await store.importFromGitHub(urlString: submittedLink) }
                else { _ = try store.importSkill(content: submittedContent) }
                try Task.checkCancellation()
                dismiss()
            } catch is CancellationError { operation = .idle }
            catch { operation = .failed(error.localizedDescription) }
        }
    }
}
