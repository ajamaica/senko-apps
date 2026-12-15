import AppIntents
import Combine
import SwiftUI

/// What Siri may see or change in Images, Files and the browser: nothing while Senko is locked now,
/// the rule `IntentLockGate` and Office's presenter follow. App Lock merely being on, with the app
/// unlocked, doesn't shut Siri out.
@MainActor
enum SenkoSuiteSiriAccess {
    struct Locked: LocalizedError {
        var errorDescription: String? { AppLocalized("Senko is locked. Open Senko and unlock it, then try again.") }
    }

    static var isOpen: Bool { !SessionLockStore.shared.refreshedAppLock() }

    static func admit() throws {
        guard isOpen else { throw Locked() }
    }

    /// The buttons of a delete question. `DeleteIntent` alone doesn't make the system ask.
    nonisolated static var deleteAction: ConfirmationActionName {
        .custom(acceptLabel: "Delete", acceptAlternatives: [], denyLabel: "Cancel", denyAlternatives: [], destructive: true)
    }
}

/// Where Siri's intents leave what a window should show. The window's `SenkoSuiteSiriPresenter`
/// picks it up, the way `DeepLinkCoordinator`'s pending values reach their presenters.
@MainActor
final class SenkoSuiteSiriNavigation: ObservableObject {
    static let shared = SenkoSuiteSiriNavigation()

    struct FilesRequest: Identifiable {
        let id = UUID()
        /// The folder to show, as a `senko-runtime:` URL under the Files root.
        let folder: URL
        /// A file in it to scroll to and tint.
        var highlight: String?
    }

    @Published var pendingFiles: FilesRequest?
    @Published var pendingBrowser = false

    private final class WeakPool {
        weak var pool: BrowserTabPool?
        init(_ pool: BrowserTabPool) { self.pool = pool }
    }
    private var pools: [WeakPool] = []

    /// Home's browser, the one the Browser button opens: the first window's that is still alive.
    var browserPool: BrowserTabPool? {
        pools.removeAll { $0.pool == nil }
        return pools.first?.pool
    }

    func register(_ pool: BrowserTabPool) {
        guard !pools.contains(where: { $0.pool === pool }) else { return }
        pools.append(WeakPool(pool))
    }

    /// The browser once a window has registered it. An intent can run before the first window is up.
    func awaitBrowserPool() async throws -> BrowserTabPool {
        for _ in 0..<50 {
            if let pool = browserPool { return pool }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw SenkoBrowserSiriError.unavailable
    }

    func showBrowser() { pendingBrowser = true }

    func showFiles(folder: URL, highlight: String? = nil) {
        pendingFiles = FilesRequest(folder: folder, highlight: highlight)
    }
}

/// Shows what Siri asked for in this window: Home's browser, or Files at a folder. Other full-screen
/// tools close first, as for a web app link, and App Lock holds the presentation until unlock.
struct SenkoSuiteSiriPresenter: ViewModifier {
    let browserPool: BrowserTabPool
    @Binding var showBrowser: Bool
    @ObservedObject private var requests = SenkoSuiteSiriNavigation.shared
    @Environment(\.senkoWindow) private var window
    @State private var files: SenkoSuiteSiriNavigation.FilesRequest?
    @State private var gate = OfficePresentationGate()

    func body(content: Content) -> some View {
        content
            .onAppear { requests.register(browserPool) }
            .onReceive(requests.$pendingBrowser) { pending in
                guard pending, requests.browserPool === browserPool else { return }
                // After this emission: @Published stores the new value once its subscribers have run.
                Task { @MainActor in requests.pendingBrowser = false }
                gate.run("siri.browser") { presentBrowser() }
            }
            .onReceive(requests.$pendingFiles) { request in
                guard let request, window?.isTarget(origin: nil) ?? true else { return }
                Task { @MainActor in if requests.pendingFiles?.id == request.id { requests.pendingFiles = nil } }
                gate.run("siri.files") { present(request) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dismissAllImmersivePresentations).receive(on: DispatchQueue.main)) { _ in
                files = nil
            }
            .releasesHeldPresentations(gate)
            .background {
                Color.clear.fullScreenCover(item: $files) { request in
                    NavigationStack {
                        FileBrowserView(rootPath: RuntimeBrowserFiles.root, initialPath: request.folder, rootLabel: "/",
                                        highlightFileName: request.highlight)
                    }
                }
            }
    }

    private func presentBrowser() {
        guard !showBrowser else { return }
        NotificationCenter.default.post(name: .dismissAllImmersivePresentations, object: nil)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            showBrowser = true
        }
    }

    private func present(_ request: SenkoSuiteSiriNavigation.FilesRequest) {
        NotificationCenter.default.post(name: .dismissAllImmersivePresentations, object: nil)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            files = request
        }
    }
}
