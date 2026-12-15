import SwiftUI

/// Image Size: pixel width and height with an aspect lock. Owns its typed values; the editor model
/// is only asked to resize on Apply.
struct ImagesImageSizeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ImagesImageSizeDraft
    /// The editor is running another command: Apply waits (the sheet stays open) rather than being dropped.
    let busy: Bool
    let onApply: (Int, Int) -> Void

    init(width: Int, height: Int, busy: Bool = false, onApply: @escaping (Int, Int) -> Void) {
        _draft = State(initialValue: ImagesImageSizeDraft(width: width, height: height))
        self.busy = busy
        self.onApply = onApply
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Width", text: Binding(get: { draft.width }, set: { draft.setWidth($0) }), id: "images.imageSize.width")
                    field("Height", text: Binding(get: { draft.height }, set: { draft.setHeight($0) }), id: "images.imageSize.height")
                    Toggle(isOn: $draft.locked) { Label("Keep proportions", systemImage: draft.locked ? "lock" : "lock.open") }
                        .accessibilityIdentifier("images.imageSize.lock")
                } footer: {
                    if let message = draft.message { Text(message).senkoType(.footnote).foregroundStyle(SenkoColor.error).accessibilityIdentifier("images.imageSize.message") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .navigationTitle("Image Size")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }.frame(minHeight: 44)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: apply) { Label("Apply", systemImage: "checkmark") }
                        .fontWeight(.semibold).frame(minHeight: 44).disabled(draft.size == nil || busy)
                        .accessibilityIdentifier("images.imageSize.apply")
                }
            }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, id: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, text: text).keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit()
                .frame(minHeight: 44).accessibilityIdentifier(id)
            Text("px").foregroundStyle(SenkoColor.secondary)
        }
    }

    private func apply() {
        guard !busy, let (w, h) = draft.size else { return }
        onApply(w, h)
        dismiss()
    }
}
