import SwiftUI

extension EnvironmentValues {
    /// Shows Code's library on its own (an agent's or card's open). A no-op while `CodeFeature` is off.
    @Entry var showCode: @MainActor @Sendable () -> Void = {}
}

/// Code's window-level presenter, like `ImagesPresenter`: `\.showCode` and `DeepLinkCoordinator.pendingCodeProject`
/// open the library in a full-screen cover, the latter on that project. With `CodeFeature` off it adds nothing, so no
/// deep link is handled and no folder is made.
struct CodePresenter: ViewModifier {
    func body(content: Content) -> some View {
        if CodeFeature.isEnabled {
            content.modifier(ActiveCodePresenter())
        } else {
            content
        }
    }
}

private struct ActiveCodePresenter: ViewModifier {
    @ObservedObject private var links = DeepLinkCoordinator.shared
    @Environment(\.senkoWindow) private var window
    @Environment(\.openWindow) private var openWindow
    @State private var showing = false
    @State private var inbox: URL?
    /// While App Lock is on, an agent's or card's open waits, and shows once after unlock.
    @State private var gate = OfficePresentationGate()

    func body(content: Content) -> some View {
        content
            .environment(\.showCode) {
                #if targetEnvironment(macCatalyst)
                gate.run("code") { openWindow(value: SenkoAppWindowRoute.code(projectURL: nil)) }
                #else
                gate.run("code") { showing = true }
                #endif
            }
            .onReceive(links.$pendingCodeProject) { url in
                guard let url, links.claim(.codeProject, for: window) else { return }
                gate.run("code") {
                    #if targetEnvironment(macCatalyst)
                    openWindow(value: SenkoAppWindowRoute.code(projectURL: url))
                    #else
                    inbox = url
                    showing = true
                    #endif
                }
            }
            .releasesHeldPresentations(gate)
            #if DEBUG
            .task { CodeGateFixture.startIfAsked() }
            #endif
            .background {
                Color.clear.fullScreenCover(isPresented: $showing, onDismiss: { links.pendingCodeProject = nil }) {
                    CodeLibraryView(inbox: $inbox)
                }
            }
    }
}
