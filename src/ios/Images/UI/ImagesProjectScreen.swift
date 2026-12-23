import SwiftUI

/// One image asked for by itself (a chat-list row, a card, the agent's `open`, Siri, a file): its editor, with no library
/// under it. Closing the editor closes the screen, so the person is back where they asked. The library opens its own
/// images (ImagesLibraryView).
struct ImagesProjectScreen: View {
    /// The image to open; taken as it opens. The same image asked for again while it is open can bring its panel or a tool.
    @Binding var inbox: URL?
    let onClose: () -> Void
    private let coordinator = ImagesCoordinator.shared
    @State private var editor: ImagesEditorModel?
    @State private var opening = false
    @State private var error: String?

    var body: some View {
        Group {
            if let editor {
                ImagesEditorView(model: editor, onClose: onClose)
                    .siriOnScreen(SenkoSiriOnScreen.image(editor.id), title: AppLocalized("Image"))
            } else {
                VStack(spacing: SenkoSpace.s8) {
                    SenkoSpinner()
                    Text("Opening image…").senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                }
                .opacity(error == nil ? 1 : 0)
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SenkoColor.paper)
            }
        }
        .tint(SenkoColor.ember)
        .interactiveDismissDisabled()
        .task { openInbox() }
        .onChange(of: inbox) { _, _ in openInbox() }
        .alert("Images", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            // Nothing opened: there is no screen to stay on.
            Button("OK", role: .cancel) { if editor == nil { onClose() } }
        } message: { Text(error ?? "") }
    }

    private func openInbox() {
        guard !opening, let url = inbox else { return }
        inbox = nil
        opening = true
        Task {
            do { editor = try await ImagesEditorModel.open(url, current: editor, coordinator: coordinator) }
            catch { self.error = ImagesEditorModel.message(error) }
            opening = false
            // Asked for while this one was opening.
            openInbox()
        }
    }
}

extension ImagesEditorModel {
    /// The editor for the image at `url`, asked for from outside the library. `current` is the editor already open there:
    /// the same image keeps it, another one is refused.
    static func open(_ url: URL, current: ImagesEditorModel?, coordinator: ImagesCoordinator) async throws -> ImagesEditorModel {
        let id = try await coordinator.projectID(for: url)
        // A document chat's tap (ImagesEditorDocuments) wants the panel: taken here, by this window's screen only.
        let ask = ImagesEditorDocuments.takeAskRequest(for: id)
        // Siri's "crop" and "straighten" open the image on a tool (SenkoPhotoSiri).
        let tool = SenkoPhotoSiri.takeTool(for: id)
        if let current, current.id == id {
            if ask { current.openAsk(withSelection: false) }
            if let tool { current.openTool(tool) }
            return current
        }
        guard current == nil else { throw ImagesFailure.busy }
        let owner = UUID()
        let snapshot = try await coordinator.open(id, owner: owner)
        let model = ImagesEditorModel(snapshot: snapshot, owner: owner, coordinator: coordinator)
        model.askOnAppear = ask
        if let tool { model.openTool(tool) }
        return model
    }
}
