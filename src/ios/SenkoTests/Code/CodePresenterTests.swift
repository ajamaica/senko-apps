import SwiftUI
import XCTest
@testable import Senko

/// A code project asked for by itself (a chat-list row, a card, the agent's `open`) shows in its workspace right over the
/// window, and closing it goes back there. The Code library only shows when it was opened itself.
@MainActor
final class CodePresenterTests: XCTestCase {
    private var hosting: SlidesHosting!
    private var context: SenkoWindowContext!
    private var originalCandidate: ((SenkoWindowContext) -> WindowCandidate)?

    /// Holds the window's `showCode` action, as Home reads it.
    private final class Probe { var show: (@MainActor @Sendable () -> Void)? }

    private struct Home: View {
        @Environment(\.showCode) private var show
        let probe: Probe
        var body: some View { Color.clear.onAppear { probe.show = show } }
    }

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
        // The app under test hears the same shared coordinator: only this test's window is the target.
        let target = SenkoWindowContext()
        context = target
        let registry = SenkoWindowRegistry.shared
        originalCandidate = registry.candidate
        registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == target.id, isForeground: true, sessionIds: []) }
        registry.register(target)
    }

    override func tearDown() async throws {
        await hosting.tearDown()
        if let originalCandidate { SenkoWindowRegistry.shared.candidate = originalCandidate }
        SenkoWindowRegistry.shared.unregister(context)
        DeepLinkCoordinator.shared.pendingCodeProject = nil
    }

    // MARK: Helpers

    /// A project in the app's Code library, deleted at teardown.
    private func savedProject() async throws -> (id: CodeProjectID, url: URL) {
        let coordinator = CodeCoordinator.shared
        let recent = try await coordinator.create(name: "presenter-\(UUID().uuidString.prefix(8))")
        addTeardownBlock { try? await coordinator.deleteProject(recent.id) }
        return (recent.id, try CodeStore.applicationStore().resolve(recent))
    }

    private func window(_ probe: Probe) -> UIWindow {
        hosting.host(Home(probe: probe).modifier(CodePresenter()).environment(\.senkoWindow, context), width: 390, height: 844)
    }

    private var done: String { CodeChrome.Action.close.accessibilityID }

    private func close(_ window: UIWindow) async throws {
        try await wait(window, "the workspace's Close") { shows(done, window) }
        XCTAssertTrue(try XCTUnwrap(hosting.element(done, in: window)).accessibilityActivate())
    }

    private func showsLibrary(_ window: UIWindow) -> Bool {
        ["code.library.add", "code.library.list", "code.library.loading", "code.empty"].contains { shows($0, window) }
    }

    private func wait(_ window: UIWindow, _ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<150 where !done() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(done(), what)
    }

    private func shows(_ id: String, _ window: UIWindow) -> Bool { hosting.element(id, in: window) != nil }

    // MARK: Tests

    func testAChatRowOpensTheWorkspaceWithoutTheLibraryAndClosesBackToTheWindow() async throws {
        let project = try await savedProject()
        let window = window(Probe())
        let ref = DocumentRef(kind: CodeEditorDocuments.kind, id: project.id.raw.uuidString, name: "Presenter")
        for round in ["first", "second"] {
            XCTAssertTrue(CodeEditorDocuments.open(ref))
            var sawLibrary = false
            try await wait(window, "the workspace shows (\(round))") {
                sawLibrary = sawLibrary || showsLibrary(window)
                return shows(done, window)
            }
            XCTAssertFalse(sawLibrary, "the library never shows on the way in (\(round))")
            XCTAssertNil(window.rootViewController?.presentedViewController?.presentedViewController, "one screen, not two")
            XCTAssertTrue(CodeLiveWorkspaces.isLive(project.id))

            try await close(window)
            try await wait(window, "closing goes back to the window (\(round))") { window.rootViewController?.presentedViewController == nil }
            XCTAssertFalse(CodeLiveWorkspaces.isLive(project.id), "the project is let go")
            try await wait(window, "the request is over") { DeepLinkCoordinator.shared.pendingCodeProject == nil }
        }
    }

    /// From Home the library is where the person was, so a project opened there closes back to it.
    func testAProjectAskedForOverTheLibraryClosesBackToTheLibrary() async throws {
        let project = try await savedProject()
        let probe = Probe()
        let window = window(probe)
        try XCTUnwrap(probe.show)()
        try await wait(window, "the library shows") { shows("code.library.add", window) }
        DeepLinkCoordinator.shared.requestCodeProject(project.url)
        try await close(window)
        try await wait(window, "back in the library") {
            window.rootViewController?.presentedViewController != nil
                && window.rootViewController?.presentedViewController?.presentedViewController == nil
        }
        XCTAssertTrue(shows("code.library.add", window))
    }

    /// The window's content going away without Close (App Lock) still lets the project go.
    func testTakingTheScreenDownLetsTheProjectGo() async throws {
        let project = try await savedProject()
        let window = window(Probe())
        DeepLinkCoordinator.shared.requestCodeProject(project.url)
        try await wait(window, "the workspace shows") { shows(done, window) }
        XCTAssertTrue(CodeLiveWorkspaces.isLive(project.id))
        window.rootViewController?.dismiss(animated: false)
        window.rootViewController = UIViewController()
        try await wait(window, "the project is let go") { !CodeLiveWorkspaces.isLive(project.id) }
    }

    /// A folder that can't open says so with no library behind it.
    func testAMissingFolderShowsItsErrorWithoutTheLibrary() async throws {
        let window = window(Probe())
        DeepLinkCoordinator.shared.requestCodeProject(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var sawLibrary = false
        func alert() -> UIAlertController? {
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            return top as? UIAlertController
        }
        try await wait(window, "the error shows") {
            sawLibrary = sawLibrary || showsLibrary(window)
            return alert() != nil
        }
        XCTAssertFalse(sawLibrary)
    }
}
