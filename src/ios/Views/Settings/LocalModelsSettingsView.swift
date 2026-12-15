import SwiftUI

/// Settings → Advanced → On-device models. Download, cancel and delete MLX models.
/// Installed models appear in the model picker under Apple, next to Apple's own
/// on-device model.
struct LocalModelsSettingsView: View {
    @ObservedObject private var store = LocalModelStore.shared
    @State private var pendingDelete: LocalModelSpec?

    var body: some View {
        List {
            Section {
                Text("Download a model to chat offline. Everything runs on this device; nothing is sent to a server. Installed models appear in the model picker.")
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                #if targetEnvironment(simulator)
                Label("On-device models need a real device. The Simulator does not support MLX.", systemImage: "exclamationmark.triangle")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                #endif
            }.listRowBackground(SenkoColor.surface)

            Section {
                ForEach(LocalModelCatalog.all) { spec in
                    LocalModelRow(spec: spec, status: store.status(for: spec),
                                  onDownload: { store.download(spec) },
                                  onCancel: { store.cancel(spec) },
                                  onDelete: { pendingDelete = spec })
                }
            } header: {
                Text("Models")
            } footer: {
                Text("Models download from Hugging Face over your connection and stay on this device. They are not included in backups. Keep Senko open while a model downloads.")
            }.listRowBackground(SenkoColor.surface)
        }
        .scrollContentBackground(.hidden)
        .background(SenkoColor.paper)
        .senkoSettingsPage()
        .navigationTitle("On-device models")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.reload() }
        .confirmationDialog("Delete \(pendingDelete?.displayName ?? "")?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let spec = pendingDelete { Task { await store.delete(spec) } }
                pendingDelete = nil
            }
        } message: {
            Text("You can download it again later.")
        }
    }
}

private struct LocalModelRow: View {
    let spec: LocalModelSpec
    let status: LocalModelStore.Status
    let onDownload: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void

    private var fits: Bool { LocalModelCatalog.fitsDevice(spec) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The separator starts under the row's text, not under the action's label.
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(spec.displayName).foregroundStyle(SenkoColor.ink)
                    Text(spec.summary).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                }
                Spacer(minLength: 8)
                action
            }
            details
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("localModel.\(spec.repo)")
    }

    @ViewBuilder private var action: some View {
        switch status {
        case .notInstalled, .failed:
            Button(action: onDownload) { Label("Download", systemImage: "arrow.down.circle") }
                .buttonStyle(.senko(.secondary, size: .compact))
                .disabled(!fits)
        case .downloading:
            Button(role: .cancel, action: onCancel) { Label("Cancel", systemImage: "xmark") }
                .buttonStyle(.senko(.secondary, size: .compact))
        case .installed:
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete \(spec.displayName)")
        }
    }

    @ViewBuilder private var details: some View {
        switch status {
        case .notInstalled:
            Text(fits ? sizeLabel(spec.approximateBytes) : String(localized: "Needs \(spec.minimumMemoryGB) GB of memory · this device has \(LocalModelCatalog.deviceMemoryGB) GB"))
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        case .downloading(let received, let total):
            SenkoProgressBar(value: Double(received) / Double(max(total, 1)))
            Text("\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary).monospacedDigit()
        case .installed(let bytes):
            Label("Installed · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))", systemImage: "checkmark.circle.fill")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        case .failed(let message):
            Text(message).senkoType(.footnote).foregroundStyle(SenkoColor.ember)
        }
    }

    private func sizeLabel(_ bytes: Int64) -> String {
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let tools = spec.supportsTools ? String(localized: "Phone tools") : String(localized: "Chat only")
        return String(localized: "About \(size) · \(tools)")
    }
}
