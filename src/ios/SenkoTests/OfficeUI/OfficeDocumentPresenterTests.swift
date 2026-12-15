import SwiftUI
import XCTest
@testable import Senko

/// Final review 1 and 12: each window has its own Documents screen (Home › Office), and a document
/// that `senko-docs open` asks for while Documents is up shows, in Documents' own editor.
@MainActor
final class OfficeDocumentPresenterTests: XCTestCase {
    private var windows: [UIWindow] = []
    /// What presented over the host app's own screen: its whole stack goes in tearDown.
    private var presenter: UIViewController?

    override func setUp() async throws {
        try requireEnglishStrings()
    }

    override func tearDown() async throws {
        if let presenter {
            // One dismissal for the stack (a second one while the first runs would be dropped), then wait,
            // so the next test finds the host's screen uncovered.
            // Again while a presentation or dismissal still runs (UIKit drops a dismissal then).
            wait("the host's screen is uncovered again", timeout: 15) {
                guard let presented = presenter.presentedViewController else { return true }
                if !presented.isBeingPresented, !presented.isBeingDismissed { presenter.dismiss(animated: false) }
                return false
            }
            self.presenter = nil
        }
        for window in windows {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        windows = []
        spin(0.3)
    }

    // MARK: Helpers

    /// Holds a window's `showOfficeDocuments` action, as SenkoHome reads it.
    private final class Probe {
        var show: (@MainActor @Sendable () -> Void)?
    }

    private struct Home: View {
        @Environment(\.showOfficeDocuments) private var show
        let probe: Probe
        var body: some View { Color.clear.onAppear { probe.show = show } }
    }

    private var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// A window whose content is the presenter over a Home that reads the action, like ContentView's.
    private func window(_ probe: Probe) throws -> UIWindow {
        let window = UIWindow(windowScene: try XCTUnwrap(scene))
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: Home(probe: probe).modifier(OfficeDocumentPresenter()))
        window.isHidden = false
        windows.append(window)
        spin(0.2)
        return window
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func wait(_ what: String, timeout: TimeInterval = 5, until condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { spin(0.05) }
        XCTAssertTrue(condition(), what)
    }

    // MARK: One Documents per window (final review 1)

    func testDocumentsInOneWindowLeavesAnotherWindowAlone() throws {
        let a = Probe(), b = Probe()
        let windowA = try window(a), windowB = try window(b)
        let showA = try XCTUnwrap(a.show), showB = try XCTUnwrap(b.show)

        showA()
        wait("Documents shows in window A") { windowA.rootViewController?.presentedViewController != nil }
        spin(0.5)
        XCTAssertNil(windowB.rootViewController?.presentedViewController, "window B stays on its Home")

        showB()
        wait("Documents shows in window B") { windowB.rootViewController?.presentedViewController != nil }
        let documentsB = windowB.rootViewController?.presentedViewController
        // Done in window A (its Documents dismisses).
        windowA.rootViewController?.presentedViewController?.dismiss(animated: false)
        wait("Documents closes in window A") { windowA.rootViewController?.presentedViewController == nil }
        spin(0.5)
        XCTAssertTrue(windowB.rootViewController?.presentedViewController === documentsB, "window B keeps its Documents")
    }

    // MARK: senko-docs open while Documents is up (final review 12)

    func testOpenWhileDocumentsIsUpOpensTheDocumentOverIt() throws {
        let root = try XCTUnwrap(scene?.windows.first { $0.windowLevel == .normal && !$0.isHidden }?.rootViewController)
        var top = root
        while let presented = top.presentedViewController { top = presented }
        // Over whatever the host app shows: Documents, the same screen the presenter shows.
        let documents = UIHostingController(rootView: OfficeDocumentsView(inbox: .constant(nil)))
        documents.modalPresentationStyle = .fullScreen
        top.present(documents, animated: false)
        presenter = top
        spin(0.3)
        if top === root {
            XCTAssertFalse(DocsOffloadBridge.appIsCovered(), "Documents alone doesn't cover the app")
        }
        XCTAssertTrue(OfficeDocumentsMarker.shows(documents))

        // Something over Documents (a sheet, its own editor) still covers it.
        let sheet = UIViewController()
        documents.present(sheet, animated: false)
        wait("the sheet is up") { sheet.presentingViewController != nil && !sheet.isBeingPresented }
        if top === root { XCTAssertTrue(DocsOffloadBridge.appIsCovered(), "a screen over Documents covers the app") }
        XCTAssertFalse(OfficeDocumentsMarker.shows(sheet))
    }

    // MARK: appIsCovered looks at the window that would show the document

    /// A registered window showing `chat`, out of the host app's way.
    private func registered(_ chat: String, in registry: SenkoWindowRegistry) throws -> (UIViewController, SenkoWindowContext) {
        let window = UIWindow(windowScene: try XCTUnwrap(scene))
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        windows.append(window)
        let context = SenkoWindowContext()
        context.registry = registry
        context.window = window
        context.sessionIds = [chat]
        registry.register(context)
        return (root, context)
    }

    private func present(_ screen: UIViewController, over root: UIViewController) {
        screen.modalPresentationStyle = .fullScreen
        root.present(screen, animated: false)
        wait("the screen is up") { screen.presentingViewController != nil && !screen.isBeingPresented }
    }

    func testCoveredAsksTheWindowShowingTheChat() throws {
        let registry = SenkoWindowRegistry()
        let (rootA, _) = try registered("chatA", in: registry)
        _ = try registered("chatB", in: registry)
        present(UIViewController(), over: rootA)
        XCTAssertTrue(DocsOffloadBridge.appIsCovered(for: "chatA", registry: registry))
        XCTAssertFalse(DocsOffloadBridge.appIsCovered(for: "chatB", registry: registry), "only window A is covered")
    }

    func testDocumentsAloneDoesNotCoverTheTargetWindow() throws {
        let registry = SenkoWindowRegistry()
        let (root, _) = try registered("chat", in: registry)
        let documents = UIHostingController(rootView: OfficeDocumentsView(inbox: .constant(nil)))
        present(documents, over: root)
        spin(0.3)
        XCTAssertFalse(DocsOffloadBridge.appIsCovered(for: "chat", registry: registry))
        present(UIViewController(), over: documents)
        XCTAssertTrue(DocsOffloadBridge.appIsCovered(for: "chat", registry: registry))
    }

    func testCoveredWithNoRegisteredWindowFallsBackToTheFirstWindow() throws {
        let root = try XCTUnwrap(scene?.windows.first { $0.windowLevel == .normal && !$0.isHidden }?.rootViewController)
        guard root.presentedViewController == nil else { return }
        let cover = UIViewController()
        present(cover, over: root)
        presenter = root
        XCTAssertTrue(DocsOffloadBridge.appIsCovered(for: "chat", registry: SenkoWindowRegistry()))
    }

    func testTheInboxOpensInDocumentsOwnEditor() throws {
        let url = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Inbox.docx")
        try Data(contentsOf: OfficeFixtures.template("blank")).write(to: url)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        final class Box { var inbox: URL?; var closed = 0 }
        let box = Box()
        let inbox = Binding(get: { box.inbox }, set: { box.inbox = $0 })
        let window = UIWindow(windowScene: try XCTUnwrap(scene))
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let documents = UIHostingController(rootView: OfficeDocumentsView(inbox: inbox) { box.closed += 1 })
        window.rootViewController = documents
        window.isHidden = false
        windows.append(window)
        spin(0.3)
        XCTAssertNil(documents.presentedViewController)

        box.inbox = url
        // The binding isn't observed by SwiftUI here, so the screen is told the way a state change would.
        documents.rootView = OfficeDocumentsView(inbox: inbox) { box.closed += 1 }
        wait("the editor shows over Documents") { documents.presentedViewController != nil }
        XCTAssertNil(box.inbox, "taken from the inbox")
        documents.presentedViewController?.dismiss(animated: false)
        wait("the presenter is told it closed") { box.closed == 1 }
    }

    // MARK: One window opens a request

    func testRequestPresentsInOneOfTwoWindows() throws {
        let url = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Two.docx")
        try Data(contentsOf: OfficeFixtures.template("blank")).write(to: url)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        // The app under test has its own window, and its presenter hears the same shared coordinator. The two
        // test windows join the app's registry, with `second` key, so the request has exactly one target: a
        // private registry would let the app's window claim the request first (the cause of an old flake).
        let registry = SenkoWindowRegistry.shared
        let first = SenkoWindowContext(), second = SenkoWindowContext()
        let original = registry.candidate
        registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == second.id, isForeground: true, sessionIds: []) }
        registry.register(first)
        registry.register(second)
        defer {
            registry.candidate = original
            registry.unregister(first)
            registry.unregister(second)
        }
        func host(_ context: SenkoWindowContext) throws -> UIWindow {
            let window = UIWindow(windowScene: try XCTUnwrap(scene))
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.rootViewController = UIHostingController(
                rootView: Color.clear.modifier(OfficeDocumentPresenter()).environment(\.senkoWindow, context))
            window.isHidden = false
            windows.append(window)
            return window
        }
        let windowA = try host(first), windowB = try host(second)
        spin(0.3)
        defer { DeepLinkCoordinator.shared.pendingOfficeDocument = nil }

        DeepLinkCoordinator.shared.requestDocument(url)
        wait("the editor shows in the key window") { windowB.rootViewController?.presentedViewController != nil }
        spin(0.5)
        XCTAssertNil(windowA.rootViewController?.presentedViewController, "the other window shows nothing")
    }

    // MARK: The routing

    func testALinkGoesToDocumentsWhileItIsUpAndOverTheWindowOtherwise() {
        let url = URL(fileURLWithPath: "/tmp/A.docx")
        var presentation = OfficePresentation()
        presentation.open(url)
        XCTAssertEqual(presentation.document, url)
        XCTAssertNil(presentation.documentsInbox)

        presentation = OfficePresentation(showingDocuments: true)
        presentation.open(url)
        XCTAssertNil(presentation.document, "no second cover beside Documents")
        XCTAssertEqual(presentation.documentsInbox, url)

        // Documents closes before it took the document: it shows over the window instead.
        presentation.documentsClosed()
        XCTAssertFalse(presentation.showingDocuments)
        XCTAssertNil(presentation.documentsInbox)
        XCTAssertEqual(presentation.document, url)
    }
}
