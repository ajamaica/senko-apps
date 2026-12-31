import XCTest
@testable import Senko

@MainActor
final class RichBlockActionPerformerTests: XCTestCase {
    private let mine = UUID(), foreign = UUID(), history = UUID()
    private var sent: [String] = [], opened: [URL] = [], browsed: [URL] = [], ran: [String] = [], notes: [String] = []
    private var processing = false
    private var permission: PermissionResult = .allowed
    private var hasURLHandler = true

    private func performer(allowlist: RichBlockAllowlist = ["demo": ["apple-reminders": ["complete"]]]) -> RichBlockActionPerformer {
        RichBlockActionPerformer(
            isProcessing: { self.processing },
            ownsMessage: { $0 == self.mine || $0 == self.history },
            isLiveMessage: { $0 == self.mine },
            sendPrompt: { self.sent.append($0) },
            openURL: { url in
                guard self.hasURLHandler else { return false }
                self.opened.append(url)
                return true
            },
            openInBrowser: { url in
                guard self.hasURLHandler else { return false }
                self.browsed.append(url)
                return true
            },
            checkPermission: { _, _ async in self.permission },
            execute: { line async in self.ran.append(line); return ("done", 0) },
            recordNote: { self.notes.append($0) },
            allowlist: allowlist
        )
    }

    private func request(_ action: RichBlockAction, message: UUID? = nil, enabled: Bool = false) -> RichBlockActionRequest {
        RichBlockActionRequest(messageId: message ?? mine, language: "demo", action: action, userEnabledActions: enabled)
    }

    func testSendPromptSends() async {
        let r = await performer().perform(request(.sendPrompt("Yes, book it")))
        XCTAssertEqual(r, .sent)
        XCTAssertEqual(sent, ["Yes, book it"])
    }

    func testSendPromptRejectedWhileProcessing() async {
        processing = true
        let r = await performer().perform(request(.sendPrompt("Yes")))
        XCTAssertEqual(r, .rejected("Can't send from this card right now."))
        XCTAssertTrue(sent.isEmpty)
    }

    func testBlankPromptRejected() async {
        let r = await performer().perform(request(.sendPrompt("  \n")))
        guard case .rejected = r else { return XCTFail() }
    }

    func testRejectsForeignMessage() async {
        for action: RichBlockAction in [.sendPrompt("x"), .openURL(URL(string: "https://senko.computer")!),
                                        .openInBrowser(URL(string: "https://shop.example.com/c")!),
                                        .runCommand(command: "apple-reminders", args: ["complete"])] {
            let r = await performer().perform(request(action, message: foreign))
            guard case .rejected = r else { return XCTFail("\(action)") }
        }
        XCTAssertTrue(sent.isEmpty && opened.isEmpty && browsed.isEmpty && ran.isEmpty)
    }

    func testOpenURL() async {
        let url = URL(string: "https://senko.computer")!
        let r = await performer().perform(request(.openURL(url)))
        XCTAssertEqual(r, .opened)
        XCTAssertEqual(opened, [url])
    }

    func testOpenURLWithoutHandlerRejected() async {
        hasURLHandler = false
        let r = await performer().perform(request(.openURL(URL(string: "https://senko.computer")!)))
        XCTAssertEqual(r, .rejected("Open the chat to use this card."))
        XCTAssertTrue(opened.isEmpty)
    }

    func testOpenInBrowser() async {
        let url = URL(string: "https://shop.example.com/c")!
        let r = await performer().perform(request(.openInBrowser(url), message: history))
        XCTAssertEqual(r, .opened)
        XCTAssertEqual(browsed, [url])
        XCTAssertTrue(opened.isEmpty, "never the link handler, which can leave the app")
    }

    func testOpenInBrowserTakesOnlyAShopsSecureAddress() async throws {
        for address in ["http://shop.example.com/c", "https://senko.computer/x", "https://a.usesenko.com", "senko://settings",
                        "https://senko.computer./x", "https://senko%2Ecomputer/x",
                        // Another site's address that reads as Senko's: the card's own rule takes no user name either.
                        "https://senko.computer@evil.example/"] {
            let r = await performer().perform(request(.openInBrowser(try XCTUnwrap(URL(string: address)))))
            XCTAssertEqual(r, .rejected("Open the chat to use this card."), address)
        }
        XCTAssertTrue(browsed.isEmpty)
    }

    func testOpenInBrowserWithoutHandlerRejected() async {
        hasURLHandler = false
        let r = await performer().perform(request(.openInBrowser(URL(string: "https://shop.example.com/c")!)))
        XCTAssertEqual(r, .rejected("Open the chat to use this card."))
        XCTAssertTrue(browsed.isEmpty)
    }

    func testAllowlistedButNotRegisteredOffloadRejected() async {
        let r = await performer(allowlist: ["demo": ["not-a-real-cmd": ["x"]]])
            .perform(request(.runCommand(command: "not-a-real-cmd", args: ["x"])))
        XCTAssertEqual(r, .rejected("This card can't run that command."))
        XCTAssertTrue(ran.isEmpty)
        XCTAssertTrue(notes.isEmpty)
    }

    func testNoteEscapesNewlinesInArgs() async {
        _ = await performer().perform(request(.runCommand(command: "apple-reminders", args: ["complete", "a\nb"])))
        XCTAssertEqual(ran, ["apple-reminders complete 'a\nb'"])
        XCTAssertEqual(notes, ["[Card action] ran apple-reminders complete 'a\\nb' (exit 0)"])
        XCTAssertFalse(notes.joined().contains(where: \.isNewline))
    }

    func testNoteEscapesOtherControlCharacters() async {
        _ = await performer().perform(request(.runCommand(command: "apple-reminders",
                                                          args: ["complete", "x\ty\rz\u{1B}\u{7F}\u{2028}"])))
        XCTAssertEqual(notes, ["[Card action] ran apple-reminders complete 'x\\ty\\rz\\u{1B}\\u{7F}\\u{2028}' (exit 0)"])
    }

    func testLongNoteIsCappedAt300Characters() async {
        _ = await performer().perform(request(.runCommand(command: "apple-reminders",
                                                          args: ["complete", String(repeating: "x", count: 500)])))
        let note = notes.first ?? ""
        XCTAssertEqual(note.unicodeScalars.count, 300)
        XCTAssertTrue(note.hasPrefix("[Card action] ran apple-reminders complete xxx"))
        XCTAssertTrue(note.hasSuffix("x… (exit 0)"))
    }

    func testAllowedCommandRunsAndRecordsNote() async {
        let r = await performer().perform(request(.runCommand(command: "apple-reminders", args: ["complete", "--title", "it's"])))
        XCTAssertEqual(r, .commandOutput(output: "done", exitCode: 0))
        XCTAssertEqual(ran, ["apple-reminders complete --title 'it'\\''s'"])
        XCTAssertEqual(notes, ["[Card action] ran apple-reminders complete --title 'it'\\''s' (exit 0)"])
    }

    func testCommandNotOnAllowlistRejected() async {
        let r = await performer().perform(request(.runCommand(command: "apple-reminders", args: ["delete"])))
        guard case .rejected = r else { return XCTFail() }
        XCTAssertTrue(ran.isEmpty)
    }

    func testDeniedPermissionBlocksCommand() async {
        permission = .denied("Permission denied: nope")
        let r = await performer().perform(request(.runCommand(command: "apple-reminders", args: ["complete"])))
        XCTAssertEqual(r, .rejected("Permission denied: nope"))
        XCTAssertTrue(ran.isEmpty && notes.isEmpty)
    }

    func testHistoryCardNeedsEnableActions() async {
        let cmd = RichBlockAction.runCommand(command: "apple-reminders", args: ["complete"])
        let r1 = await performer().perform(request(cmd, message: history))
        guard case .rejected = r1 else { return XCTFail() }
        XCTAssertTrue(ran.isEmpty)
        let r2 = await performer().perform(request(cmd, message: history, enabled: true))
        XCTAssertEqual(r2, .commandOutput(output: "done", exitCode: 0))
    }

    func testHistoryCardCanStillSendPrompt() async {
        let r = await performer().perform(request(.sendPrompt("Yes"), message: history))
        XCTAssertEqual(r, .sent)
    }
}
