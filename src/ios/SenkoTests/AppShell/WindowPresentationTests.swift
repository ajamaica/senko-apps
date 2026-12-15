import XCTest
@testable import Senko

@MainActor
final class WindowPresentationTests: XCTestCase {
    private func windows(key: SenkoWindowContext? = nil, sessions: [String]) -> (SenkoWindowContext, SenkoWindowContext, SenkoWindowRegistry) {
        let a = SenkoWindowContext()
        let b = SenkoWindowContext()
        a.sessionIds = [sessions[0]]
        b.sessionIds = [sessions[1]]
        let registry = SenkoWindowRegistry()
        registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == (key ?? a).id, isForeground: true, sessionIds: $0.sessionIds) }
        registry.register(a)
        registry.register(b)
        a.registry = registry
        b.registry = registry
        return (a, b, registry)
    }

    func testDeckOpenReachesOnlyTheRequestingWindow() {
        let (a, b, _) = windows(sessions: ["a", "b"])
        let note = Notification.senkoDecksOpen(UUID(), from: "b")
        XCTAssertEqual(senkoDecksOpenOrigin(note), "b")
        XCTAssertFalse(a.isTarget(origin: senkoDecksOpenOrigin(note)))
        XCTAssertTrue(b.isTarget(origin: senkoDecksOpenOrigin(note)))
    }

    func testDeckOpenWithoutOriginGoesToKeyWindow() {
        let (a, b, _) = windows(sessions: ["a", "b"])
        let note = Notification.senkoDecksOpen(UUID(), from: nil)
        XCTAssertNil(senkoDecksOpenOrigin(note))
        XCTAssertTrue(a.isTarget(origin: senkoDecksOpenOrigin(note)))
        XCTAssertFalse(b.isTarget(origin: senkoDecksOpenOrigin(note)))
    }

    func testDeckOpenKeepsProjectAsObject() {
        let id = UUID()
        XCTAssertEqual(Notification.senkoDecksOpen(id, from: "s").object as? UUID, id)
    }

    private func sharedWebApp() throws -> WebAppShortcut {
        let name = "window-presentation-\(UUID().uuidString).html"
        let url = AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("<html></html>".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return WebAppShortcut(htmlPath: name, pathScope: .shared, title: "T", iconRef: .preset("globe"))
    }

    func testMissingWebAppFileIsReported() {
        let state = AppPresentationState()
        state.isLocked = { false }
        state.openWebApp(WebAppShortcut(htmlPath: "gone-\(UUID().uuidString).html", pathScope: .shared, title: "T", iconRef: .preset("globe")))
        XCTAssertNil(state.webApp)
        XCTAssertTrue(state.webAppMissing)
    }

    func testSavedWebAppSchemeStaysInItsOwnFolders() throws {
        let shortcut = try sharedWebApp()
        let handler = SavedWebAppSchemeHandler(session: nil)
        let hit = try XCTUnwrap(handler.resolve(XCTUnwrap(URL(string: "senko://shared/" + shortcut.htmlPath))))
        XCTAssertEqual(hit.lastPathComponent, shortcut.htmlPath)
        // No chat: its folders are closed. Memory and skills are never served. Nothing above the root.
        for refused in [
            "senko://workspace/" + shortcut.htmlPath,
            "senko://memory/GLOBAL.md",
            "senko://shared/%2E%2E/shared/" + shortcut.htmlPath + "/../../memory/GLOBAL.md",
            "senko://shared/",
        ] {
            XCTAssertNil(handler.resolve(try XCTUnwrap(URL(string: refused))), refused)
        }
    }

    func testPresentationStateIsPerWindow() throws {
        let shortcut = try sharedWebApp()
        let first = AppPresentationState()
        let second = AppPresentationState()
        first.isLocked = { false }
        second.isLocked = { false }
        first.openWebApp(shortcut)
        XCTAssertNotNil(first.webApp)
        XCTAssertNil(second.webApp)
    }

    func testHeldWebAppReleasesInItsOwnWindow() async throws {
        let shortcut = try sharedWebApp()
        var locked = true
        let first = AppPresentationState()
        let second = AppPresentationState()
        first.isLocked = { locked }
        second.isLocked = { locked }
        first.openWebApp(shortcut)
        XCTAssertNil(first.webApp)
        locked = false
        await second.unlocked(share: ShareCoordinator.shared)?.value
        XCTAssertNil(second.webApp)
        await first.unlocked(share: ShareCoordinator.shared)?.value
        XCTAssertEqual(first.webApp?.shortcut.id, shortcut.id)
        XCTAssertNil(second.webApp)
    }

    // MARK: Cards carry their chat

    private func deckCardMarkdown() -> String {
        let path = DeckWorker.agentPrefix + UUID().uuidString + ".deckcraft"
        return "```slide-project\n{\"path\":\"\(path)\",\"title\":\"Deck\",\"slides\":3}\n```\n"
    }

    private func card(in rendered: NSAttributedString) -> HostedCardAttachment? {
        var found: HostedCardAttachment?
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if let card = value as? HostedCardAttachment { found = card }
        }
        return found
    }

    func testCardContextCarriesItsSessionId() throws {
        let blocks = [BlockNode](markdown: deckCardMarkdown())
        let session = MarkdownRenderSession()
        let message = UUID()
        let rendered = session.render(blocks: blocks, messageId: message, sessionId: "chat-b")
        let card = try XCTUnwrap(card(in: rendered))
        XCTAssertEqual(card.context.messageId, message)
        XCTAssertEqual(card.context.sessionId, "chat-b")
        XCTAssertEqual(card.cardActions().sessionId, "chat-b")
    }

    func testStandaloneCardHasNoSessionId() throws {
        let session = MarkdownRenderSession()
        let rendered = session.render(blocks: [BlockNode](markdown: deckCardMarkdown()), messageId: nil)
        XCTAssertNil(try XCTUnwrap(card(in: rendered)).context.sessionId)
    }

    func testStampingGivesAPrerenderedCardItsSession() throws {
        let session = MarkdownRenderSession()
        let message = UUID()
        let rendered = session.render(blocks: [BlockNode](markdown: deckCardMarkdown()), messageId: nil)
        rendered.stampCardContext(messageId: message, sessionId: "chat-a")
        let card = try XCTUnwrap(card(in: rendered))
        XCTAssertEqual(card.context.messageId, message)
        XCTAssertEqual(card.context.sessionId, "chat-a")
        XCTAssertEqual(card.cardActions().sessionId, "chat-a")
    }

    // MARK: Sheet ownership through a window's own registry

    func testSheetOwnedByOneWindowStaysWhenAnotherBecomesKey() {
        let a = SenkoWindowContext()
        let b = SenkoWindowContext()
        var key = a.id
        let registry = SenkoWindowRegistry()
        registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == key, isForeground: true, sessionIds: []) }
        registry.register(a)
        registry.register(b)
        a.registry = registry
        b.registry = registry
        XCTAssertEqual(AppWindowRoot.owned("backup", "pkg", in: a), "pkg")
        XCTAssertNil(AppWindowRoot.owned("backup", "pkg", in: b))
        key = b.id
        XCTAssertEqual(AppWindowRoot.owned("backup", "pkg", in: a), "pkg")
        XCTAssertNil(AppWindowRoot.owned("backup", "pkg", in: b))
        registry.unregister(a)
        XCTAssertEqual(AppWindowRoot.owned("backup", "pkg", in: b), "pkg")
    }
}
