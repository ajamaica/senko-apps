import SwiftUI

/// + › New project: a name, a line saying where it lives, and Create project. A name already used or one the library
/// refuses shows under the field instead of closing the sheet. Android twin: code/ui/CodeNewDialog.kt.
struct CodeNewSheet: View {
    /// Makes the project; returns its recent, or throws a `CodeFailure` to show.
    let create: (String) async throws -> CodeRecent
    let onCreated: (CodeRecent) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var problem: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        SenkoSheetScaffold(title: "New project", closeID: "code.create.close", close: { dismiss() }) {
            SenkoField("Name", focused: focused) {
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done).onSubmit(submit)
                    .focused($focused)
                    .accessibilityIdentifier("code.create.name")
            }
            if let problem {
                Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .senkoType(.footnote).foregroundStyle(SenkoColor.error)
                    .accessibilityIdentifier("code.create.problem")
            } else {
                Text("Saved in Code on this device. You’ll also find it in Files.")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Button(action: submit) {
                Label("Create project", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .disabled(busy || name.isEmpty)
            .accessibilityIdentifier("code.create.confirm")
        }
        .onAppear { focused = true }
        .onChange(of: name) { _, _ in problem = nil }
        .interactiveDismissDisabled(busy)
    }

    private func submit() {
        guard !busy, !name.isEmpty else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let recent = try await create(name)
                dismiss()
                onCreated(recent)
            } catch {
                problem = CodeFailure.message(for: error)
            }
        }
    }
}
