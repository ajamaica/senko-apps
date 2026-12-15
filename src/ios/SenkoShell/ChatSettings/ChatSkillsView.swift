import SwiftUI
import UIKit

@MainActor
struct SessionSkillsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store: SkillStore
    @StateObject private var selection: ChatSkillSelection
    @State private var query = ""

    init(sessionId: String?, ensureSessionId: (() async -> String)? = nil) {
        let store = SkillStore.shared
        self.store = store
        _selection = StateObject(wrappedValue: ChatSkillSelection(sessionID: sessionId, createSession: ensureSessionId,
            read: { store.isEnabledForSession($0, sessionId: $1) },
            write: { id, session, enabled in
                guard store.userSkills.contains(where: { $0.id == id }) else { return }
                store.setSessionOverride(skillId: id, sessionId: session, enabled: enabled)
            }))
    }
    private var matches: [Skill] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.userSkills.filter { term.isEmpty || $0.name.lowercased().contains(term) || $0.description.lowercased().contains(term) }
    }
    private func enabled(_ skill: Skill) -> Bool { selection.isEnabled(id: skill.id, defaultValue: skill.isEnabled) }

    var body: some View {
        NavigationStack {
            List {
                if store.userSkills.isEmpty {
                    SenkoSectionEmpty("No skills", systemImage: "puzzlepiece.extension", message: "Add skills in Settings to use them here.")
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    Section {
                        ForEach(matches) { skill in
                            HStack(spacing: 16) {
                                NavigationLink { ChatSkillFiles(id: skill.id, store: store) } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(skill.name).senkoType(.headline)
                                        if !skill.description.isEmpty { Text(skill.description).senkoType(.body).foregroundStyle(SenkoColor.secondary).lineLimit(2) }
                                    }.frame(minHeight: 48)
                                }.disabled(selection.resolving)
                                Toggle(skill.name, isOn: Binding(get: { enabled(skill) }, set: { selection.apply(ids: [skill.id], enabled: $0) }))
                                    .labelsHidden().accessibilityIdentifier("chat.skills." + skill.id)
                            }
                        }
                    } footer: { Text("Changes here apply only to this chat.") }
                }
            }.senkoSettingsPage().navigationTitle("Skills in this chat")
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search skills")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if !matches.isEmpty {
                            let allEnabled = matches.allSatisfy(enabled)
                            Button { selection.apply(ids: matches.map(\.id), enabled: !allEnabled) } label: {
                                Label(allEnabled ? LocalizedStringKey("Disable all") : LocalizedStringKey("Enable all"), systemImage: allEnabled ? "checkmark.circle.fill" : "circle")
                            }.accessibilityIdentifier("chat.skills.bulk")
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button { selection.cancel(); dismiss() } label: { Label("Done", systemImage: "checkmark") }.disabled(selection.resolving)
                    }
                }
                .onAppear { store.reload() }
                .onDisappear { selection.cancel() }
        }.interactiveDismissDisabled(selection.resolving)
    }
}

@MainActor
private struct ChatSkillFiles: View {
    let id: String
    @ObservedObject var store: SkillStore
    private var title: String { store.skills.first { $0.id == id }?.name ?? "SKILL.md" }
    var body: some View {
        List {
            Section("SKILL.md") {
                if let text = store.readSkillFile(id, relativePath: "SKILL.md") {
                    Text(text).senkoType(.caption).monospaced().textSelection(.enabled)
                } else { Text("Couldn’t read this skill file.").foregroundStyle(SenkoColor.secondary) }
            }
            Section("Other Files") {
                ForEach(store.listSkillFiles(id).filter { $0 != "SKILL.md" }, id: \.self) { path in
                    NavigationLink { ChatSkillFile(id: id, path: path, store: store) } label: {
                        Label(path, systemImage: ChatSkillFile.icon(for: path))
                    }
                }
            }
        }.senkoSettingsPage().navigationTitle(title)
    }
}

@MainActor
private struct ChatSkillFile: View {
    let id: String
    let path: String
    @ObservedObject var store: SkillStore
    private static let images: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]
    private var suffix: String { (path as NSString).pathExtension.lowercased() }
    var body: some View {
        ScrollView {
            if Self.images.contains(suffix) {
                if let image = UIImage(contentsOfFile: store.skillDirectoryURL(for: id).appendingPathComponent(path).path) {
                    Image(uiImage: image).resizable().scaledToFit().accessibilityLabel((path as NSString).lastPathComponent)
                } else { SenkoSectionEmpty("File unavailable", systemImage: "photo") }
            } else if let text = store.readSkillFile(id, relativePath: path) {
                Text(text).senkoType(.caption).monospaced().textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            } else { SenkoSectionEmpty("File unavailable", systemImage: "doc.questionmark") }
        }.padding().navigationTitle((path as NSString).lastPathComponent).navigationBarTitleDisplayMode(.inline)
    }
    static func icon(for path: String) -> String {
        let suffix = (path as NSString).pathExtension.lowercased()
        if images.contains(suffix) { return "photo" }
        switch suffix {
        case "md": return "doc.text"
        case "py": return "chevron.left.forwardslash.chevron.right"
        case "json": return "curlybraces"
        case "sh": return "terminal"
        case "yaml", "yml": return "list.bullet.indent"
        default: return "doc"
        }
    }
}
