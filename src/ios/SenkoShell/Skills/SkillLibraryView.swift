import SwiftUI

@MainActor
struct SkillsManagementView: View {
    @ObservedObject private var store: SkillStore
    @AppStorage("skillsList.sortKey") private var sortRaw = "name"
    @AppStorage("skillsList.sortAscending") private var ascending = true
    @State private var query = ""
    @State private var presentation: Destination?
    @State private var pendingDelete: Skill?
    @State private var operation = SkillOperation.idle
    @State private var menuTask: Task<Void, Never>?
    @State private var syncEnabled = false
    private enum Destination: String, Identifiable { case imports, catalog; var id: String { rawValue } }
    init(store: SkillStore? = nil) { self.store = store ?? .shared }
    private var rows: [Skill] { projectSkills(store.userSkills, query: query, sort: SkillSortKey(rawValue: sortRaw) ?? .name, ascending: ascending) }

    var body: some View {
        List {
            SkillOperationRow(operation: operation).listRowBackground(SenkoColor.surface)
            if rows.isEmpty {
                ContentUnavailableView {
                    Label(query.isEmpty ? LocalizedStringKey("No skills") : LocalizedStringKey("No matches"), systemImage: "puzzlepiece.extension")
                } description: {
                    if query.isEmpty { Text("Import a skill or choose one from the catalog.") }
                    else { Text("Change the search to see more skills.") }
                }.listRowBackground(Color.clear)
            }
            ForEach(rows) { skill in
                HStack(spacing: 16) {
                    NavigationLink { SkillDetailsScreen(id: skill.id, store: store) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(skill.name).senkoType(.body, emphasis: true)
                            if !skill.description.isEmpty { Text(skill.description).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(2) }
                            Text(skillSourceLabel(skill.importSource)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        }.padding(.vertical, 6)
                    }
                    Toggle(skill.name, isOn: Binding(get: { store.skills.first { $0.id == skill.id }?.isEnabled ?? false }, set: { store.setEnabled(skill.id, enabled: $0) }))
                        .labelsHidden().accessibilityIdentifier("skills.enabled." + skill.id)
                }.frame(minHeight: 48)
                    .swipeActions(allowsFullSwipe: false) { Button("Delete", role: .destructive) { pendingDelete = skill } }
                    .listRowBackground(SenkoColor.surface)
            }
        }.senkoSettingsChrome().senkoNavigationTitle(Text("Skills"))
            .searchable(text: $query, prompt: "Search skills")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort", selection: $sortRaw) {
                            Text("Name").tag(SkillSortKey.name.rawValue)
                            Text("Date Modified").tag(SkillSortKey.modified.rawValue)
                        }
                        Toggle("Ascending", isOn: $ascending)
                    } label: { Image(systemName: "arrow.up.arrow.down") }.accessibilityLabel("Sort")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Import skill", systemImage: "square.and.arrow.down") { present(.imports) }
                        Button("Browse skills", systemImage: "puzzlepiece.extension") { present(.catalog) }
                        Button("Force iCloud Sync All", systemImage: "arrow.triangle.2.circlepath") {
                            let ids = store.userSkills.map(\.id)
                            ids.forEach { store.forceMarkDirty($0) }
                            SyncCore.shared.scheduleSend(delay: 0)
                            operation = .message(String(format: AppLocalized("%lld skills queued for sync."), ids.count))
                        }.disabled(!syncEnabled)
                    } label: { Image(systemName: "plus") }.accessibilityLabel("Add skill")
                }
            }
            .sheet(item: $presentation, onDismiss: { store.reload() }) { destination in
                switch destination {
                case .imports: SkillImportPanel(store: store)
                case .catalog: SenkoSkillsBrowserView(store: store)
                }
            }
            .alert("Delete Skill", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
                Button("Delete", role: .destructive) { if let skill = pendingDelete { store.deleteSkill(skill.id) }; pendingDelete = nil }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: { Text(pendingDelete?.name ?? "") }
            .onAppear { store.reload(); SkillSettingsFiles().sweep(); syncEnabled = SyncV2Bootstrap.isEnabled }
            .onDisappear { menuTask?.cancel() }
    }
    private func present(_ destination: Destination) {
        menuTask?.cancel()
        menuTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            presentation = destination
        }
    }
}

func skillSourceLabel(_ source: SkillImportSource) -> LocalizedStringKey {
    switch source {
    case .url: return "URL"
    case .file: return "File"
    case .bundled: return "Built-in"
    case .session: return "Chat"
    }
}
