import SwiftUI
import XCTest
@testable import Senko

/// A video project asked for by itself (a chat-list row, the agent's `open`, a video shared with "Open in Senko") shows in
/// its editor right over the window, and closing it goes back there. The project list only shows when it was opened itself.
@MainActor
final class VideosPresenterTests: XCTestCase {
    private var hosting: SlidesHosting!
    private var context: SenkoWindowContext!
    private var originalCandidate: ((SenkoWindowContext) -> WindowCandidate)?

    /// Holds the window's `showVideos` action, as Home reads it.
    private final class Probe { var show: (@MainActor @Sendable () -> Void)? }

    private struct Home: View {
        @Environment(\.showVideos) private var show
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
        DeepLinkCoordinator.shared.pendingVideoProject = nil
    }

    // MARK: Helpers

    /// A saved project in the app's Videos library, closed, and removed at teardown.
    private func savedProject(_ name: String = "Presenter") async throws -> UUID {
        let worker = VideosWorker()
        _ = try await worker.create(name: name, preset: "landscape", fps: 30)
        let project = await worker.openProjectID()
        try await worker.close()
        let id = try XCTUnwrap(project)
        removeAtTeardown(id)
        return id
    }

    private func removeAtTeardown(_ id: UUID) {
        addTeardownBlock { try? FileManager.default.removeItem(at: VideosWorker.directory().appendingPathComponent(id.uuidString)) }
    }

    private func window(_ probe: Probe) -> UIWindow {
        hosting.host(Home(probe: probe).modifier(VideosPresenter()).environment(\.senkoWindow, context), width: 390, height: 844)
    }

    private func close(_ window: UIWindow) async throws {
        try await wait(window, "the editor's Done") { shows("videos.editor.done", window) }
        // Done waits for running work (the project's first refresh).
        try await wait(window, "Done is on") { doneIsOn(window) }
        XCTAssertTrue(try XCTUnwrap(hosting.element("videos.editor.done", in: window)).accessibilityActivate())
    }

    private func doneIsOn(_ window: UIWindow) -> Bool {
        hosting.element("videos.editor.done", in: window).map { !$0.accessibilityTraits.contains(.notEnabled) } ?? false
    }

    /// The open project's name in the editor's title row; empty while no editor shows.
    private func title(_ window: UIWindow) -> String {
        hosting.element("videos.editor.title", in: window).map { "\($0.accessibilityLabel ?? "") \($0.accessibilityValue ?? "")" } ?? ""
    }

    private func showsLibrary(_ window: UIWindow) -> Bool { shows("videos.close", window) || shows("videos.add", window) }

    private func wait(_ window: UIWindow, _ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<150 where !done() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(done(), what)
    }

    private func shows(_ id: String, _ window: UIWindow) -> Bool { hosting.element(id, in: window) != nil }

    // MARK: Tests

    func testAChatRowOpensTheEditorWithoutTheLibraryAndClosesBackToTheWindow() async throws {
        let id = try await savedProject()
        let window = window(Probe())
        let ref = DocumentRef(kind: "videos", id: id.uuidString, name: "Presenter")
        for round in ["first", "second"] {
            XCTAssertTrue(VideosEditorDocuments.open(ref))
            var sawLibrary = false
            try await wait(window, "the editor shows (\(round))") {
                sawLibrary = sawLibrary || showsLibrary(window)
                return shows("videos.editor.done", window)
            }
            XCTAssertFalse(sawLibrary, "the project list never shows on the way in (\(round))")

            try await close(window)
            try await wait(window, "closing goes back to the window (\(round))") {
                sawLibrary = sawLibrary || showsLibrary(window)
                return window.rootViewController?.presentedViewController == nil
            }
            XCTAssertFalse(sawLibrary, "nor on the way out (\(round))")
            try await wait(window, "the request is over") { DeepLinkCoordinator.shared.pendingVideoProject == nil }
        }
    }

    /// Another project asked for while one is open: the first closes and the second opens, on the same screen.
    func testAnotherProjectAskedForReplacesTheOpenOne() async throws {
        let first = try await savedProject("First video"), second = try await savedProject("Second video")
        let window = window(Probe())
        DeepLinkCoordinator.shared.requestVideoProject(first)
        try await wait(window, "the first shows") { title(window).contains("First video") && doneIsOn(window) }
        let screen = try XCTUnwrap(window.rootViewController?.presentedViewController)

        DeepLinkCoordinator.shared.requestVideoProject(second)
        var sawLibrary = false, left = false
        try await wait(window, "the second shows") {
            sawLibrary = sawLibrary || showsLibrary(window)
            left = left || window.rootViewController?.presentedViewController !== screen
            return title(window).contains("Second video")
        }
        XCTAssertFalse(sawLibrary, "the project list never shows between them")
        XCTAssertFalse(left, "the screen stays for the second")
        try await close(window)
        try await wait(window, "closing goes back to the window") { window.rootViewController?.presentedViewController == nil }
    }

    /// From Home the list is where the person was, so a project opened there closes back to it.
    func testAProjectAskedForOverTheLibraryClosesBackToTheLibrary() async throws {
        let id = try await savedProject()
        let probe = Probe()
        let window = window(probe)
        try XCTUnwrap(probe.show)()
        try await wait(window, "the project list shows") { shows("videos.add", window) }
        DeepLinkCoordinator.shared.requestVideoProject(id)
        try await close(window)
        try await wait(window, "back in the project list") { shows("videos.add", window) }
        XCTAssertNotNil(window.rootViewController?.presentedViewController)
    }

    /// A project deleted since it was asked for leaves no empty screen behind.
    func testAMissingProjectGoesBackToTheWindow() async throws {
        let window = window(Probe())
        DeepLinkCoordinator.shared.requestVideoProject(UUID())
        var sawLibrary = false
        try await wait(window, "the screen comes up") { window.rootViewController?.presentedViewController != nil }
        try await wait(window, "and goes") {
            sawLibrary = sawLibrary || showsLibrary(window)
            return window.rootViewController?.presentedViewController == nil
        }
        XCTAssertFalse(sawLibrary)
    }

    /// "Open in Senko": the shared video's new project, with no list on the way in or out.
    func testASharedVideoOpensItsProjectAndClosesBackToTheWindow() async throws {
        let before = Set(try await VideosWorker().list().map(\.id))
        let media = try await PlayerMediaFixtures.make()
        addTeardownBlock { try? FileManager.default.removeItem(at: media.folder) }
        let window = window(Probe())
        DeepLinkCoordinator.shared.pendingVideoMedia = media.clip
        var sawLibrary = false
        try await wait(window, "the editor shows") {
            sawLibrary = sawLibrary || showsLibrary(window)
            return shows("videos.editor.done", window)
        }
        for project in try await VideosWorker().list() where !before.contains(project.id) { removeAtTeardown(project.id) }
        XCTAssertFalse(sawLibrary, "the project list never shows")
        try await close(window)
        try await wait(window, "closing goes back to the window") { window.rootViewController?.presentedViewController == nil }
    }
}
