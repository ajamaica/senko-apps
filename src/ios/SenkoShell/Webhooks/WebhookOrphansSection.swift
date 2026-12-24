import SwiftUI

/// Webhooks the account has that no automation on this device points to.
struct WebhookOrphansSection: View {
    let model: WebhookEditorModel
    @Binding var orphans: [RemoteWebhook]
    let adopted: (SenkoAutomation) -> Void
    @State private var doomed: RemoteWebhook?
    /// Watched so a webhook saved after the list arrived leaves it.
    @ObservedObject private var store = AutomationStore.shared

    var body: some View {
        let shown = model.unclaimed(orphans)
        if !shown.isEmpty {
            Section {
                ForEach(shown) { row($0) }
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .senkoType(.footnote).foregroundStyle(SenkoColor.error)
                }
            } header: {
                Text("Needs a prompt")
            }
            .listRowBackground(SenkoColor.surface)
        }
    }

    private func row(_ orphan: RemoteWebhook) -> some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s10) {
            Text(verbatim: orphan.name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button { adopt(orphan) } label: { Label(AppLocalized("Add a prompt here"), systemImage: "square.and.pencil") }
                .buttonStyle(.senko(.secondary, size: .compact))
            Button { doomed = orphan } label: { Label(AppLocalized("Delete"), systemImage: "trash") }
                .buttonStyle(.senko(.secondary, size: .compact))
        }
        .labelStyle(SenkoActionLabelStyle())
        .padding(.vertical, SenkoSpace.s8)
        .disabled(model.working)
        .confirmationDialog("Delete \(orphan.name)?", isPresented: Binding(
            get: { doomed?.id == orphan.id }, set: { if !$0 { doomed = nil } }
        ), titleVisibility: .visible) {
            Button(role: .destructive) {
                Task { if await model.remove(orphan) { orphans.removeAll { $0.id == orphan.id } } }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func adopt(_ orphan: RemoteWebhook) {
        Task {
            guard let automation = await model.adopt(orphan) else { return }
            orphans.removeAll { $0.id == orphan.id }
            adopted(automation)
        }
    }
}
