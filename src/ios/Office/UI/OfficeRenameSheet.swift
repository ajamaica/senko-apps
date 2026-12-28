import SwiftUI

/// Rename a document. A sheet rather than a text-field alert: an alert
/// presented from a closing context menu could stop the UI responding.
struct OfficeRenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @FocusState private var focused: Bool
    let onRename: (String) -> Void
    /// The sheet's navigation title; Slides passes "Rename Presentation".
    let heading: LocalizedStringKey

    init(title: String, heading: LocalizedStringKey = "Rename Document", onRename: @escaping (String) -> Void) {
        _title = State(initialValue: title)
        self.heading = heading
        self.onRename = onRename
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityIdentifier("office.rename.field")
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(heading))
            .toolbar {
                // Icon buttons (the bar draws them icon-only, which leaves the heading its room); the label is what
                // VoiceOver and the pointer tooltip say.
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }
                        .help("Cancel").accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) { Label("Rename", systemImage: "checkmark") }
                        .help("Rename").accessibilityLabel("Rename")
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("office.rename.save")
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
    }

    private func save() {
        // Return bypasses the disabled button, so guard here too.
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onRename(title)
        dismiss()
    }
}
