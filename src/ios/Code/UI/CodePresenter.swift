import SwiftUI

extension EnvironmentValues {
    /// Shows Code's library on its own (an agent's or card's open). A no-op while `CodeFeature` is off.
    @Entry var showCode: @MainActor @Sendable () -> Void = {}
}

/// Code's window-level presenter, like `ImagesPresenter`: `\.showCode` and `DeepLinkCoordinator.pendingCodeProject`
/// open a full-screen cover: the library, and that project's workspace straight away (in the library when that is already up). With `CodeFeature` off it adds nothing, so no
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
    private enum Screen: String, Identifiable {
        case library, project
        var id: String { rawValue }
    }
    @ObservedObject private var links = DeepLinkCoordinator.shared
    @Environment(\.senkoWindow) private var window
    @Environment(\.openWindow) private var openWindow
    @State private var screen: Screen?
    @State private var inbox: URL?
    /// While App Lock is on, an agent's or card's open waits, and shows once after unlock.
    @State private var gate = OfficePresentationGate()

    func body(content: Content) -> some View {
        content
            .environment(\.showCode) {
                #if targetEnvironment(macCatalyst)
                gate.run("code") { openWindow(value: SenkoAppWindowRoute.code(projectURL: nil)) }
                #else
                gate.run("code") { if screen == nil { screen = .library } }
                #endif
            }
            .onReceive(links.$pendingCodeProject) { url in
                guard let url, links.claim(.codeProject, for: window) else { return }
                gate.run("code") {
                    #if targetEnvironment(macCatalyst)
                    openWindow(value: SenkoAppWindowRoute.code(projectURL: url))
                    #else
                    inbox = url
                    if screen == nil { screen = .project }
                    #endif
                }
            }
            .releasesHeldPresentations(gate)
            #if DEBUG
            .task { CodeGateFixture.startIfAsked() }
            #endif
            .background {
                Color.clear.fullScreenCover(item: $screen, onDismiss: { links.pendingCodeProject = nil }) { screen in
                    switch screen {
                    case .library: CodeLibraryView(inbox: $inbox)
                    case .project: CodeProjectScreen(inbox: $inbox) { self.screen = nil }
                    }
                }
            }
    }
}
