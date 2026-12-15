import SwiftUI

/// ⋯ › Presentation Info: what Docs' Document Info shows, for a deck.
struct SlidesInfoSheet: View {
    let model: DeckModel
    @Environment(\.dismiss) private var dismiss
    @State private var size: Int?

    var body: some View {
        let project = model.projects.first { $0.id == model.snapshot?.projectID }
        NavigationStack {
            List {
                LabeledContent("Slides", value: "\(model.state["document"]["slides"].array.count)")
                if let project { LabeledContent("Modified") { Text(project.modified.formatted(date: .abbreviated, time: .shortened)) } }
                if let size { LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
        .task {
            let project = model.projects.first { $0.id == model.snapshot?.projectID }
            size = project.flatMap { try? $0.url.resourceValues(forKeys: [.fileSizeKey]).fileSize }
        }
        .accessibilityIdentifier("slides.info")
    }
}
