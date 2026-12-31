import XCTest
@testable import Senko

@MainActor
private final class HistoryHandler: RichBlockActionHandling {
    var history: Set<UUID> = []
    func performRichBlockAction(_ request: RichBlockActionRequest) async -> RichBlockActionResult { .sent }
    func isHistoryMessage(_ id: UUID) -> Bool { history.contains(id) }
}

@MainActor
final class RichCardActionsTests: XCTestCase {
    private let message = UUID()
    private var requests: [RichBlockActionRequest] = []
    private var reply: RichBlockActionResult = .sent
    private var busySeen: [Bool] = []
    private var sut: RichCardActions?

    private func make(isHistory: Bool = false, hasMessage: Bool = true) -> RichCardActions {
        let actions = RichCardActions(language: "demo", messageId: hasMessage ? message : nil, isHistory: isHistory) { [unowned self] request in
            requests.append(request)
            busySeen.append(sut?.busy ?? false)
            return reply
        }
        sut = actions
        return actions
    }

    func testLiveMessageDoesNotNeedEnable() {
        XCTAssertFalse(make().needsEnable)
    }

    func testRequestCarriesLanguageMessageAndAction() async {
        let ok = await make().send("Yes")
        XCTAssertTrue(ok)
        XCTAssertEqual(requests, [RichBlockActionRequest(messageId: message, language: "demo",
                                                         action: .sendPrompt("Yes"), userEnabledActions: false)])
    }

    func testHistoryMessageNeedsEnableUntilEnabled() async {
        let a = make(isHistory: true)
        XCTAssertTrue(a.needsEnable)
        reply = .commandOutput(output: "{}", exitCode: 0)
        _ = await a.run("apple-reminders", ["complete", "--id", "1"])
        XCTAssertEqual(requests.last?.userEnabledActions, false)
        a.enable()
        XCTAssertFalse(a.needsEnable)
        _ = await a.run("apple-reminders", ["complete", "--id", "1"])
        XCTAssertEqual(requests.last?.userEnabledActions, true)
        XCTAssertEqual(requests.last?.action, .runCommand(command: "apple-reminders", args: ["complete", "--id", "1"]))
    }

    func testEnableRejectionShowsTheEnableButton() async {
        let a = make()
        reply = .rejected(RichBlockActionPerformer.enableActionsRejection)
        let r = await a.run("apple-reminders", ["complete"])
        XCTAssertNil(r)
        XCTAssertTrue(a.needsEnable)
        XCTAssertEqual(a.lastError, "Tap Enable actions to use this card.")
    }

    func testNoMessageIsRejectedWithoutPerforming() async {
        let a = make(hasMessage: false)
        let ok = await a.send("x")
        XCTAssertFalse(ok)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(a.lastError, "Open the chat to use this card.")
    }

    func testRejectionSetsErrorAndSuccessClearsIt() async {
        let a = make()
        reply = .rejected("Can't send from this card right now.")
        let first = await a.send("Yes")
        XCTAssertFalse(first)
        XCTAssertEqual(a.lastError, "Can't send from this card right now.")
        reply = .sent
        let second = await a.send("Yes")
        XCTAssertTrue(second)
        XCTAssertNil(a.lastError)
    }

    func testRunReturnsOutputOnExitZero() async {
        let a = make()
        reply = .commandOutput(output: #"{"ok":true}"#, exitCode: 0)
        let r = await a.run("apple-calendar", ["create"])
        XCTAssertEqual(r?.output, #"{"ok":true}"#)
        XCTAssertEqual(r?.exitCode, 0)
        XCTAssertNil(a.lastError)
    }

    func testRunNonZeroExitSetsErrorFromEnvelope() async {
        let a = make()
        reply = .commandOutput(output: #"{"ok":false,"tool":"apple-reminders","action":"complete","error":{"code":"not_found","message":"Reminder not found"}}"#,
                               exitCode: 1)
        let r = await a.run("apple-reminders", ["complete"])
        XCTAssertNil(r)
        XCTAssertEqual(a.lastError, "Reminder not found")
    }

    func testOpen() async {
        let a = make()
        reply = .opened
        let ok = await a.open(URL(string: "https://senko.computer")!)
        XCTAssertTrue(ok)
        XCTAssertEqual(requests.last?.action, .openURL(URL(string: "https://senko.computer")!))
    }

    func testOpenInBrowser() async {
        let a = make(), url = URL(string: "https://shop.example.com/c")!
        reply = .opened
        let ok = await a.openInBrowser(url)
        XCTAssertTrue(ok)
        XCTAssertEqual(requests.last?.action, .openInBrowser(url))
        reply = .rejected("Open the chat to use this card.")
        let refused = await a.openInBrowser(url)
        XCTAssertFalse(refused)
        XCTAssertEqual(a.lastError, "Open the chat to use this card.")
    }

    func testBusyOnlyWhileInFlight() async {
        let a = make()
        XCTAssertFalse(a.busy)
        _ = await a.send("x")
        XCTAssertEqual(busySeen, [true])
        XCTAssertFalse(a.busy)
    }

    func testErrorTextShapes() {
        XCTAssertEqual(RichCardActions.errorText(#"{"code":"denied","message":"No access"}"#, exitCode: 1), "No access")
        XCTAssertEqual(RichCardActions.errorText(#"{"error":"permission_denied","message":"Agent is not allowed"}"#, exitCode: 126),
                       "Agent is not allowed")
        XCTAssertEqual(RichCardActions.errorText(#"{"error":"bad_args"}"#, exitCode: 2), "bad_args")
        XCTAssertEqual(RichCardActions.errorText("\nboom\nmore", exitCode: 1), "boom")
        XCTAssertEqual(RichCardActions.errorText("  ", exitCode: 2), "Command failed (exit 2)")
        let long = RichCardActions.errorText(String(repeating: "x", count: 400), exitCode: 1)
        XCTAssertEqual(long.count, 300)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    func testErrorLineRendersMarkdownLinks() {
        let a = CardErrorLine.attributed("Permission denied. [Open Permissions](senko://settings/permissions)")
        XCTAssertEqual(String(a.characters), "Permission denied. Open Permissions")
        XCTAssertTrue(a.runs.contains { $0.link == URL(string: "senko://settings/permissions") })
    }

    func testErrorLineDropsLinksOutsideTheAllowlist() {
        let a = CardErrorLine.attributed(
            "No accessory named '[Retry](shortcuts://run-shortcut?name=x)' [x](javascript:alert(1)) <shortcuts://y> "
            + "[Open](senko://settings/permissions) [Docs](https://senko.computer) [Plain](http://example.com)")
        let links = a.runs.compactMap { $0.link?.absoluteString }
        XCTAssertEqual(links, ["senko://settings/permissions", "https://senko.computer", "http://example.com"])
        XCTAssertTrue(String(a.characters).contains("Retry"))
    }

    // MARK: Actions survive re-hosting

    private func fixture(_ language: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("shared/blocks/\(language)/fixtures/valid.json"), encoding: .utf8)
    }

    func testEveryActionCardKeepsItsActionsAcrossReHosts() throws {
        let handler = HistoryHandler()
        let message = UUID()
        handler.history = [message]
        RichBlockActionRouter.register(handler)
        defer { RichBlockActionRouter.unregister(handler) }
        let context = RichBlockContext(messageId: message)
        for language in ["agenda", "checklist", "choices", "weather", "health", "track", "home", "sense"] {
            let renderer = try XCTUnwrap(RichBlockRegistry.renderer(for: language), language)
            let attachment = try XCTUnwrap(renderer.makeAttachment(body: fixture(language), context: context), language)
            attachment.context = context
            _ = attachment.makeContent(container: CardContainerView(frame: .zero))
            let first = try XCTUnwrap(attachment.actions, language)
            XCTAssertTrue(first.needsEnable, language)
            first.enable()
            _ = attachment.makeContent(container: CardContainerView(frame: .zero))
            XCTAssertTrue(attachment.actions === first, "\(language) rebuilt its actions on re-host")
            XCTAssertFalse(try XCTUnwrap(attachment.actions).needsEnable, language)
        }
    }

    func testActionsAreRebuiltWhenTheMessageChanges() throws {
        let renderer = try XCTUnwrap(RichBlockRegistry.renderer(for: "track"))
        let attachment = try XCTUnwrap(renderer.makeAttachment(body: fixture("track"), context: RichBlockContext()))
        attachment.context = RichBlockContext(messageId: UUID())
        let first = attachment.cardActions()
        XCTAssertTrue(attachment.cardActions() === first)
        attachment.context = RichBlockContext(messageId: UUID())
        let second = attachment.cardActions()
        XCTAssertFalse(second === first)
        XCTAssertEqual(second.messageId, attachment.context.messageId)
    }
}
