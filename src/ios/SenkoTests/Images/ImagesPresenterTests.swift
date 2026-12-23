import SwiftUI
import XCTest
@testable import Senko

/// An image asked for by itself (a chat-list row, a card, the agent's `open`, Siri) shows in its editor right over the
/// window, and closing it goes back there. The Images library only shows when it was opened itself.
@MainActor
final class ImagesPresenterTests: XCTestCase {
    private var hosting: SlidesHosting!
    private var context: SenkoWindowContext!
    private var originalCandidate: ((SenkoWindowContext) -> WindowCandidate)?

    /// Holds the window's `showImages` action, as Home reads it.
    private final class Probe { var show: (@MainActor @Sendable () -> Void)? }

    private struct Home: View {
        @Environment(\.showImages) private var show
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
        DeepLinkCoordinator.shared.pendingImageProject = nil
    }

    // MARK: Helpers

    /// A saved image in the app's store, closed, and removed at teardown.
    private func savedImage() async throws -> ImagesProjectID {
        let owner = UUID(), coordinator = ImagesCoordinator.shared
        let id = try await coordinator.create(title: "Presenter", width: 32, height: 32, owner: owner).version.project
        try await coordinator.close(id, owner: owner)
        addTeardownBlock { try? await coordinator.delete(id) }
        return id
    }

    private func window(_ probe: Probe) -> UIWindow {
        hosting.host(Home(probe: probe).modifier(ImagesPresenter()).environment(\.senkoWindow, context), width: 390, height: 844)
    }

    private func wait(_ window: UIWindow, _ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<150 where !done() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(done(), what)
    }

    private func shows(_ id: String, _ window: UIWindow) -> Bool { hosting.element(id, in: window) != nil }

    private func close(_ window: UIWindow) async throws {
        try await wait(window, "the editor's Close") { shows("images.editor.done", window) }
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
    }

    // MARK: Tests

    func testAChatRowOpensTheEditorWithoutTheLibraryAndClosesBackToTheWindow() async throws {
        let id = try await savedImage()
        let window = window(Probe())
        let ref = DocumentRef(kind: "photos", id: id.rawValue.uuidString, name: "Presenter")
        XCTAssertTrue(ImagesEditorDocuments.open(ref))

        var sawLibrary = false
        try await wait(window, "the editor shows") {
            sawLibrary = sawLibrary || shows("images.close", window) || shows("images.library.add", window)
            return shows("images.editor.done", window)
        }
        XCTAssertFalse(sawLibrary, "the library never shows on the way in")
        XCTAssertNil(window.rootViewController?.presentedViewController?.presentedViewController, "one screen, not two")

        try await close(window)
        try await wait(window, "closing goes back to the window") { window.rootViewController?.presentedViewController == nil }
        try await wait(window, "the request is over") { DeepLinkCoordinator.shared.pendingImageProject == nil }

        // The same row opens again.
        XCTAssertTrue(ImagesEditorDocuments.open(ref))
        try await wait(window, "the editor shows again") { shows("images.editor.done", window) }
        try await close(window)
        try await wait(window, "and closes again") { window.rootViewController?.presentedViewController == nil }
    }

    /// From Home the library is where the person was, so an image opened there closes back to it.
    func testAnImageAskedForOverTheLibraryClosesBackToTheLibrary() async throws {
        let id = try await savedImage()
        let probe = Probe()
        let window = window(probe)
        try XCTUnwrap(probe.show)()
        try await wait(window, "the library shows") { shows("images.library.add", window) }

        DeepLinkCoordinator.shared.requestImageProject(await ImagesCoordinator.shared.projectURL(id))
        try await close(window)
        try await wait(window, "back in the library") {
            window.rootViewController?.presentedViewController != nil
                && window.rootViewController?.presentedViewController?.presentedViewController == nil
        }
        XCTAssertTrue(shows("images.library.add", window))
    }
}
