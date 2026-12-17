import SwiftUI

@MainActor
struct SenkoSkillsBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store: SkillStore
    @State private var skills: [CatalogSkill] = []
    @State private var query = ""
    @State private var loading = true
    @State private var failure: String?
    @State private var selection: CatalogSkill?
    @State private var reload = 0
    private let client: SkillCatalogClient
    init(store: SkillStore? = nil, client: SkillCatalogClient? = nil) { self.store = store ?? .shared; self.client = client ?? .init() }
    private var matches: [CatalogSkill] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return skills.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || $0.description.localizedCaseInsensitiveContains(term) }
    }
    var body: some View {
        NavigationStack {
            List {
                if loading { SenkoSpinner().frame(maxWidth: .infinity).listRowBackground(SenkoColor.surface) }
                else if let failure {
                    Text(failure).foregroundStyle(SenkoColor.ember).listRowBackground(SenkoColor.surface)
                    Button("Retry", systemImage: "arrow.clockwise") { reload += 1 }.listRowBackground(SenkoColor.surface)
                } else {
                    if matches.isEmpty { ContentUnavailableView.search(text: query).listRowBackground(Color.clear) }
                    Section {
                        ForEach(matches) { skill in
                            Button { selection = skill } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(skill.name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                                    Text(skill.description).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(3)
                                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            }.accessibilityIdentifier("skills.catalog." + skill.id)
                        }
                    } footer: { Text(verbatim: "Some skills adapted from MinisSkills (MIT)") }.listRowBackground(SenkoColor.surface)
                }
            }.senkoSettingsChrome().senkoNavigationTitle(Text("Browse skills"))
                .searchable(text: $query, prompt: "Search skills")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("skills.catalogDone") } }
                .task(id: reload) {
                    loading = true; failure = nil
                    do {
                        let received = try await client.load()
                        try Task.checkCancellation()
                        skills = received; loading = false
                    } catch is CancellationError {} catch { failure = error.localizedDescription; loading = false }
                }
                .sheet(item: $selection) { SkillCatalogDetails(skill: $0, store: store, client: client) }
        }
    }
}

@MainActor
private struct SkillCatalogDetails: View {
    let skill: CatalogSkill
    @ObservedObject var store: SkillStore
    let client: SkillCatalogClient
    @Environment(\.dismiss) private var dismiss
    @State private var operation = SkillOperation.idle
    @State private var work: Task<Void, Never>?
    @State private var installedName: String?
    @State private var showInstalled = false
    @State private var confirmingReplacement = false
    private var alreadyInstalled: Bool {
        store.skills.contains { $0.id == skill.id || $0.name.caseInsensitiveCompare(skill.name) == .orderedSame }
    }
    private var actionTitle: LocalizedStringKey {
        if installedName != nil { return "Installed" }
        return alreadyInstalled ? "Reinstall skill" : "Install skill"
    }
    var body: some View {
        NavigationStack {
            Form {
                Section { Text(skill.description).textSelection(.enabled) }.listRowBackground(SenkoColor.surface)
                if !skill.compatibility.isEmpty { Section("Compatibility") { Text(skill.compatibility) }.listRowBackground(SenkoColor.surface) }
                Section {
                    SkillOperationRow(operation: operation)
                    if alreadyInstalled { Text("Reinstalling replaces local edits to this skill.").senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                    Button {
                        if alreadyInstalled { confirmingReplacement = true }
                        else { install() }
                    } label: { Label(actionTitle, systemImage: "square.and.arrow.down") }
                        .frame(minHeight: 48).disabled(operation.isRunning || installedName != nil).accessibilityIdentifier("skills.install")
                }.listRowBackground(SenkoColor.surface)
            }.senkoSettingsChrome().senkoNavigationTitle(Text(skill.name))
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { work?.cancel(); dismiss() } } }
                .alert("Skill installed", isPresented: $showInstalled) { Button("Done", role: .cancel) {} } message: { Text(installedName ?? skill.name) }
                .confirmationDialog("Reinstall skill", isPresented: $confirmingReplacement, titleVisibility: .visible) {
                    Button("Reinstall skill", role: .destructive) { install() }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("Reinstalling replaces local edits to this skill.") }
                .onDisappear { work?.cancel() }
        }
    }
    private func install() {
        guard !operation.isRunning && installedName == nil else { return }
        operation = .running
        work = Task { @MainActor in
            do {
                try await client.install(skill) { url in installedName = try store.importFromArchive(at: url).name }
                try Task.checkCancellation()
                operation = .idle; showInstalled = true
            } catch is CancellationError { operation = .idle }
            catch { operation = .failed(error.localizedDescription) }
        }
    }
}
