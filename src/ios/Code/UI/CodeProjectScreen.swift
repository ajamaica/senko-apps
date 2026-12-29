import SwiftUI

/// One project asked for by itself (a chat-list row, a card, the agent's `open`): its workspace, with no library under it.
/// Closing the workspace closes the screen, so the person is back where they asked. The library opens its own projects
/// (CodeLibraryView). Like the library, this takes the coordinator's hold and gives it back when the workspace goes.
struct CodeProjectScreen: View {
    /// The folder to open; taken as it opens. Another one asked for while a project is open is left alone, as the library does.
    @Binding var inbox: URL?
    let onClose: () -> Void
    private let coordinator = CodeCoordinator.shared
    @State private var opener = CodeProjectOpener(coordinator: .shared)
    @State private var workspace: CodeOpenWorkspace?
    @State private var opening = false
    @State private var error: String?

    var body: some View {
        Group {
            if let workspace {
                CodeWorkspaceView(model: workspace.model, onClose: close)
            } else {
                SenkoColor.paper.ignoresSafeArea()
                    .overlay { if error == nil { SenkoSpinner() } }
            }
        }
        .tint(SenkoColor.ember).foregroundStyle(SenkoColor.ink)
        // An open still running when the screen goes away gives its hold back (CodeProjectOpener).
        .onDisappear { opener.viewDisappeared() }
        .task { openInbox() }
        .onChange(of: inbox) { _, _ in openInbox() }
        .alert("Code (app name)", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            // Nothing opened: there is no screen to stay on.
            Button("OK", role: .cancel) { if workspace == nil { onClose() } }
        } message: { Text(verbatim: error ?? "") }
    }

    private func openInbox() {
        guard !opening, let url = inbox else { return }
        inbox = nil
        guard workspace == nil else { return }
        opening = true
        Task {
            defer { opening = false }
            do {
                let recent = try await coordinator.openFolder(url)
                guard try await opener.open(recent.id) else { return }
                workspace = CodeOpenWorkspace(model: CodeWorkspaceModel(project: recent, coordinator: coordinator))
            } catch { self.error = CodeFailure.message(for: error) }
        }
    }

    /// The hold goes back before the screen does, so the same row can open the project again at once.
    private func close() {
        let shown = workspace
        Task {
            await shown?.close()
            await opener.close()
            do { try await shown?.model.finishRemoval() } catch {
                // The project is still there; its screen isn't. The alert's OK leaves.
                workspace = nil
                self.error = CodeFailure.message(for: error)
                return
            }
            onClose()
        }
    }
}
