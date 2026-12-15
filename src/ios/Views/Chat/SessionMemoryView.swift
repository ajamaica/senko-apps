import SwiftUI

/// What Senko can recall in this chat, and what it read or wrote during it.
struct SessionMemoryView: View {
    @ObservedObject var vm: AIChatViewModel
    @StateObject private var model = SessionMemoryModel()
    @Environment(\.dismiss) private var dismiss

    init(vm: AIChatViewModel) { self.vm = vm }

    var body: some View {
        let activities = model.activities(in: vm.messages)
        NavigationStack {
            List {
                ContextSection(model: model)
                if !activities.isEmpty { ActivitySection(items: activities, model: model) }
            }
            .senkoSettingsPage()
            .navigationTitle("Memory in this chat").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        // A receipt that appears or finishes means the agent may have changed a file.
        .task(id: activities.map { "\($0.id) \($0.output.utf8.count)" }) {
            model.open()
            await model.reload()
        }
        .onDisappear { model.close() }
    }
}

private struct ContextSection: View {
    @ObservedObject var model: SessionMemoryModel

    var body: some View {
        Section {
            if !model.hasLoaded {
                SenkoSpinner().frame(maxWidth: .infinity)
            }
            ForEach(model.files) { file in
                NavigationLink {
                    MemoryInspectorDetail(title: file.name, body: file.text, output: nil, keywords: nil,
                                          save: { try await model.saveFile(file.name, base: $0, text: $1) }, revoke: nil,
                                          leavesWhenEmpty: file.daysAgo != nil,
                                          onLeave: { model.release(file.name) })
                } label: {
                    row(file)
                }
                .disabled(model.isBusy)
                .accessibilityIdentifier("memory.file.\(file.name)")
            }
        } header: {
            Text("Available context")
        } footer: {
            Text("Context Senko can use when replying.")
        }
    }

    private func row(_ file: MemoryInspector.File) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(title(file))
                Text(summary(file)).senkoType(.body).foregroundStyle(SenkoColor.secondary)
            }
        } icon: {
            Image(systemName: symbol(file)).foregroundStyle(SenkoColor.ember)
        }
    }

    private func symbol(_ file: MemoryInspector.File) -> String {
        switch file.name {
        case "SOUL.md": "person"
        case "GLOBAL.md": "star"
        default: "calendar"
        }
    }

    private func title(_ file: MemoryInspector.File) -> String {
        switch file.name {
        case "SOUL.md": return AppLocalized("Assistant identity")
        case "GLOBAL.md": return AppLocalized("Saved preferences")
        default:
            let day = switch file.daysAgo {
            case 0: AppLocalized("Today")
            case 1: AppLocalized("Yesterday")
            default: String(file.name.dropLast(3))
            }
            return AppLocalized("\(day) — \(file.name)")
        }
    }

    private func summary(_ file: MemoryInspector.File) -> String {
        guard file.lines > 0 else { return AppLocalized("No notes yet") }
        return file.available < file.lines ? AppLocalized("\(file.available)/\(file.lines) lines available")
            : AppLocalized("\(file.lines) lines available")
    }
}

private struct ActivitySection: View {
    let items: [MemoryInspector.Activity]
    @ObservedObject var model: SessionMemoryModel

    var body: some View {
        Section {
            ForEach(items) { item in
                NavigationLink {
                    detail(item)
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text(item.title)
                            Text(item.preview).senkoType(.body).foregroundStyle(SenkoColor.secondary).lineLimit(2)
                        }
                    } icon: {
                        Image(systemName: item.isWrite ? "square.and.pencil" : "magnifyingglass")
                    }
                }
                .disabled(model.isBusy)
                .accessibilityIdentifier("memory.activity.\(item.id)")
            }
        } header: {
            Text("Memory activity")
        } footer: {
            Text("Notes Senko read or saved during this chat.")
        }
    }

    private func detail(_ item: MemoryInspector.Activity) -> some View {
        // Only a write receipt that kept its text can be changed.
        let written = item.isWrite ? item.written : nil
        return MemoryInspectorDetail(
            title: item.title, body: item.written, output: item.output, keywords: item.keywords,
            // A receipt's entry is found by its text, so a moved file cannot be overwritten.
            save: written.map { original in { _, text in try await model.edit(item.id, original: original, text: text) } },
            revoke: written.map { original in { try await model.revoke(item.id, original: original) } })
    }
}
