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
    /// Test ids; Videos passes its own (`videos.rename.*`, as on Android), the other suites keep `office.rename.*`.
    /// Cancel has none unless given, so the suites' tests keep finding it by its "Cancel" label.
    let fieldID: String
    let saveID: String
    let cancelID: String?

    init(title: String, heading: LocalizedStringKey = "Rename Document", fieldID: String = "office.rename.field",
         saveID: String = "office.rename.save", cancelID: String? = nil, onRename: @escaping (String) -> Void) {
        _title = State(initialValue: title)
        self.heading = heading
        self.fieldID = fieldID
        self.saveID = saveID
        self.cancelID = cancelID
        self.onRename = onRename
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityIdentifier(fieldID)
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Icon buttons (the bar draws them icon-only, which leaves the heading its room); the label is what
                // VoiceOver and the pointer tooltip say.
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }
                        .help("Cancel").accessibilityLabel("Cancel")
                        .modifier(OptionalIdentifier(id: cancelID))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) { Label("Rename", systemImage: "checkmark") }
                        .help("Rename").accessibilityLabel("Rename")
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier(saveID)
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

/// An accessibility identifier only when there is one: an empty identifier would replace the label tests find a button by.
private struct OptionalIdentifier: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}
