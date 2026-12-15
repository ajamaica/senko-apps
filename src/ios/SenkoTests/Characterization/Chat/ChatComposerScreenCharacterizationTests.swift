import GameController
import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The composer on the whole chat screen, driven only through what a person
/// does: typing into the real field, hardware keys, its paste, its buttons by
/// accessibility identifier. The field is one part of each scenario, so these
/// catch a rewrite that keeps its own contract but breaks the wiring around it:
/// send, queue, stop, attachments, drafts, menus, voice and focus.
///
/// `ChatScreenRulesTests` and `ComposerMenusCharacterisationTests` pin the rules
/// in isolation, and `ChatScreenCharacterisationTests` pins the tree per state.
///
/// Device-dependent: a 390×844 window on the iPhone Duo simulator (iOS 27.1, en).
@MainActor
final class ChatComposerScreenCharacterizationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var sessionIDs: [String] = []
    private var savedDefaults: [String: Any?] = [:]
    private var savedPasteboard: [[String: Any]] = []
    private var savedActive: String?
    private var providerSwap: SharedProviderConfigSwap?

    private static let pinnedDefaults: [String: Any] = [
        "chat.autoFocusAfterReply": false, "cloudSync.v2.enabled": false,
        "chat.composer.heightFraction": 0.0, "returnKeyBehavior": 0,
    ]

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        // No saved provider is ever used: the only configured model is an
        // on-device test entry, and each view model's provider is scripted.
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        let instance = ProviderGraph.instance("Composer test")
        let entry = ProviderGraph.entry(instance, model: "composer-\(UUID().uuidString.prefix(6))")
        let group = ProviderGraph.group("Composer test", members: [entry])
        providerSwap = SharedProviderConfigSwap(ProviderGraph.config(
            instances: [instance], entries: [entry], groups: [group], primary: group.id))
        savedPasteboard = UIPasteboard.general.items
        savedActive = AIChatViewModel.activeSessionId
        for (key, value) in Self.pinnedDefaults {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        VoiceModePreference.shared.isVoiceActive = false
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        for id in sessionIDs { ViewModelCache.shared.remove(sessionId: id) }
        sessionIDs = []
        providerSwap?.restore()
        providerSwap = nil
        for (key, value) in savedDefaults {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UIPasteboard.general.items = savedPasteboard
        AIChatViewModel.activeSessionId = savedActive
        VoiceModePreference.shared.isVoiceActive = false
    }

    // MARK: - Harness

    private func viewModel() -> (String, AIChatViewModel) {
        let id = "char-composer-\(UUID().uuidString)"
        sessionIDs.append(id)
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        vm.kernelStatus = .booted
        vm.titleGenAttempts = 3
        // Every provider this view model builds is scripted: no network, no tokens.
        vm.agentProviderOverride = { entry in
            ScriptedAgentProvider(model: entry.model, steps: [.reply(AgentScript.text("ok") + [AgentScript.endTurn])])
        }
        return (id, vm)
    }

    private func open(_ id: String, dynamicType: DynamicTypeSize = .large) -> UIWindow {
        host.host(NavigationStack { AIChatView(sessionId: id) }
            .environmentObject(ShareCoordinator.shared)
            .environment(\.horizontalSizeClass, .compact)
            .environment(\.windowSize, CGSize(width: 390, height: 844))
            .dynamicTypeSize(dynamicType),
            width: 390, height: 844, settleFor: 1.5)
    }

    private func field(_ window: UIWindow) throws -> PastableUITextView {
        try XCTUnwrap(fieldIfPresent(window), "the composer's text view")
    }

    private func fieldIfPresent(_ root: UIView) -> PastableUITextView? {
        (root as? PastableUITextView) ?? root.subviews.lazy.compactMap(fieldIfPresent).first
    }

    private func type(_ text: String, into field: PastableUITextView, _ window: UIWindow) {
        field.insertText(text)
        host.settle(window, 0.5)
    }

    private func key(_ field: PastableUITextView, _ input: String, modifiers: UIKeyModifierFlags = [],
                     _ window: UIWindow, line: UInt = #line) {
        guard let command = field.keyCommands?.first(where: { $0.input == input && $0.modifierFlags == modifiers }),
              let action = command.action else {
            return XCTFail("no key command for \(input.debugDescription)", line: line)
        }
        field.perform(action, with: command)
        host.settle(window, 0.4)
    }

    private func softReturn(_ field: PastableUITextView, _ window: UIWindow) -> Bool {
        let location = (field.text as NSString).length
        let allowed = field.delegate?.textView?(field, shouldChangeTextIn: NSRange(location: location, length: 0),
                                                replacementText: "\n") ?? true
        host.settle(window, 0.4)
        return allowed
    }

    private func has(_ id: String, _ window: UIWindow) -> Bool { host.node(id: id, in: window) != nil }

    private func sendEnabled(_ window: UIWindow) -> Bool? {
        host.node(id: "chat.composer.send", in: window).map { !$0.traits.contains(.notEnabled) }
    }

    private func tap(id: String, _ window: UIWindow, line: UInt = #line) throws {
        let node = try XCTUnwrap(host.node(id: id, in: window), "no \(id)", line: line)
        _ = node.object.accessibilityActivate()
        host.settle(window, 0.6)
    }

    // MARK: - Typing and buttons

    func testTypingReachesTheViewModelAndSwapsTheButton() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        XCTAssertEqual(sendEnabled(window), false, "an empty composer can't send")
        XCTAssertFalse(try XCTUnwrap(view.viewWithTag(999)).isHidden)

        type("hello", into: view, window)
        XCTAssertEqual(vm.inputText, "hello")
        XCTAssertEqual(vm.inputCaret, 5)
        XCTAssertEqual(sendEnabled(window), true)
        XCTAssertTrue(try XCTUnwrap(view.viewWithTag(999)).isHidden)
    }

    func testTextSetFromOutsideShowsInTheField() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)

        vm.inputText = "shared from another app"
        host.settle(window, 0.5)
        XCTAssertEqual(view.text, "shared from another app")
        XCTAssertEqual(sendEnabled(window), true)

        vm.inputText = ""
        host.settle(window, 0.5)
        XCTAssertEqual(view.text, "")
        XCTAssertEqual(view.selectedRange, NSRange(location: 0, length: 0))
        XCTAssertFalse(try XCTUnwrap(view.viewWithTag(999)).isHidden)
    }

    func testHeightGrowsWithLinesAndTheBoxFollows() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        let line = try XCTUnwrap(view.font).lineHeight
        let empty = view.bounds.height
        XCTAssertEqual(empty, line, accuracy: 1, "one line")

        var previous = empty
        for lines in 2...4 {
            vm.inputText = (1...lines).map { "line \($0)" }.joined(separator: "\n")
            host.settle(window, 0.5)
            XCTAssertEqual(view.bounds.height, CGFloat(lines) * line, accuracy: 2, "\(lines) lines")
            XCTAssertGreaterThan(view.bounds.height, previous)
            XCTAssertFalse(view.isScrollEnabled)
            previous = view.bounds.height
        }
        vm.inputText = (1...30).map { "line \($0)" }.joined(separator: "\n")
        host.settle(window, 0.5)
        XCTAssertEqual(view.bounds.height, 120, accuracy: 0.5, "the natural cap")
        XCTAssertTrue(view.isScrollEnabled)

        vm.inputText = ""
        host.settle(window, 0.5)
        XCTAssertEqual(view.bounds.height, empty, accuracy: 0.5, "the field shrinks back after send")
    }

    // MARK: - Send

    func testReturnOnAnEmptyComposerDoesNothing() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        key(view, "\r", window)
        XCTAssertEqual(vm.messages.count, 0)
        XCTAssertEqual(vm.inputText, "")
    }

    func testHardwareReturnSendsTheText() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("hi there", into: view, window)
        key(view, "\r", window)
        defer { vm.cancel() }
        XCTAssertEqual(vm.inputText, "", "send consumes the text")
        XCTAssertEqual(view.text, "", "no residue in the field")
        XCTAssertEqual(vm.messages.first?.role, .user)
        XCTAssertEqual(vm.messages.first?.content, "hi there")
    }

    func testTheSendButtonSends() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("from the button", into: view, window)
        try tap(id: "chat.composer.send", window)
        defer { vm.cancel() }
        XCTAssertEqual(vm.messages.first?.content, "from the button")
        XCTAssertEqual(view.text, "")
    }

    func testSoftReturnFollowsTheSetting() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("line", into: view, window)
        XCTAssertTrue(softReturn(view, window), "Return types a newline by default")
        XCTAssertEqual(vm.messages.count, 0)

        UserDefaults.standard.set(1, forKey: "returnKeyBehavior")
        vm.objectWillChange.send()
        host.settle(window, 0.4)
        XCTAssertEqual(view.returnKeyType, .send, "the key changes without a reopen")
        XCTAssertFalse(softReturn(view, window))
        defer { vm.cancel() }
        XCTAssertEqual(vm.messages.first?.content, "line")
    }

    func testShiftReturnNeverSends() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("a", into: view, window)
        key(view, "\r", modifiers: .shift, window)
        XCTAssertEqual(vm.inputText, "a\n")
        XCTAssertEqual(vm.messages.count, 0)
    }

    func testSendingDropsTheSoftwareKeyboard() throws {
        try XCTSkipIf(GCKeyboard.coalesced != nil, "a hardware keyboard keeps focus by design")
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        view.allowsFirstResponder = true
        XCTAssertTrue(view.becomeFirstResponder())
        host.settle(window, 0.4)
        type("bye", into: view, window)
        key(view, "\r", window)
        defer { vm.cancel() }
        XCTAssertFalse(view.isFirstResponder)
    }

    // MARK: - Queue and stop

    func testWhileBusyReturnQueuesAndClears() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        vm.isProcessing = true
        defer { vm.promptQueue = []; vm.isProcessing = false }
        host.settle(window, 0.5)
        XCTAssertTrue(has("chat.composer.stop", window), "an empty composer offers stop while busy")

        type("do this next", into: view, window)
        key(view, "\r", window)
        XCTAssertEqual(vm.promptQueue.map(\.text), ["do this next"])
        XCTAssertEqual(vm.inputText, "")
        XCTAssertEqual(view.text, "")
        XCTAssertEqual(vm.messages.last?.isQueued, true)
        XCTAssertTrue(has("chat.composer.stop", window))
    }

    func testTheButtonQueuesWhileBusy() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        vm.isProcessing = true
        defer { vm.promptQueue = []; vm.isProcessing = false }
        host.settle(window, 0.5)
        type("queued by button", into: view, window)
        try tap(id: "chat.composer.send", window)
        XCTAssertEqual(vm.promptQueue.map(\.text), ["queued by button"])
    }

    /// Withdrawing drops the prompt; it does not come back into the composer.
    func testWithdrawingAQueuedPromptRemovesIt() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        vm.isProcessing = true
        defer { vm.promptQueue = []; vm.isProcessing = false }
        host.settle(window, 0.5)
        type("take this back", into: view, window)
        key(view, "\r", window)
        let bubble = try XCTUnwrap(vm.messages.last)

        vm.withdrawQueuedMessage(bubble.id)
        host.settle(window, 0.5)
        XCTAssertEqual(vm.promptQueue.count, 0)
        XCTAssertFalse(vm.messages.contains { $0.id == bubble.id })
        XCTAssertEqual(view.text, "")
    }

    func testStopCancelsTheTurn() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        vm.isProcessing = true
        host.settle(window, 0.5)
        try tap(id: "chat.composer.stop", window)
        XCTAssertTrue(vm.userDidCancel)
    }

    // MARK: - Attachments

    private func pasteImage(_ view: PastableUITextView, _ window: UIWindow, vm: AIChatViewModel) {
        UIPasteboard.general.images = [UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }]
        view.paste(nil)
        let end = Date().addingTimeInterval(3)
        while Date() < end, vm.attachments.first?.loadState != .ready { host.settle(window, 0.1) }
        host.settle(window, 0.4)
    }

    func testAPastedImageBecomesAChipAndCanBeSentWithoutText() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        pasteImage(view, window, vm: vm)
        XCTAssertEqual(vm.attachments.count, 1)
        XCTAssertEqual(vm.attachments.first?.kind, .image)
        XCTAssertEqual(view.text, "")
        XCTAssertEqual(sendEnabled(window), true, "an attachment alone can be sent")

        try tap(id: "chat.composer.send", window)
        defer { vm.cancel() }
        let end = Date().addingTimeInterval(3)
        while Date() < end, vm.messages.first?.attachments.isEmpty ?? true { host.settle(window, 0.1) }
        let sent = try XCTUnwrap(vm.messages.first, "the send made a user message")
        XCTAssertEqual(sent.role, .user)
        XCTAssertEqual(sent.attachments.count, 1, "the message carries the pasted image")
        XCTAssertEqual(vm.attachments.count, 0, "the composer lets go of the chip")
        XCTAssertEqual(view.text, "")
    }

    func testAttachmentsMoveToTheQueueWithThePrompt() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        pasteImage(view, window, vm: vm)
        vm.isProcessing = true
        defer { vm.promptQueue = []; vm.isProcessing = false }
        host.settle(window, 0.5)
        key(view, "\r", window)
        XCTAssertEqual(vm.promptQueue.count, 0, "while busy, an attachment alone does not queue")
        XCTAssertEqual(vm.attachments.count, 1)

        type("with this", into: view, window)
        key(view, "\r", window)
        XCTAssertEqual(vm.promptQueue.first?.text, "with this")
        XCTAssertEqual(vm.promptQueue.first?.attachments.count, 1)
        XCTAssertEqual(vm.attachments.count, 0)
    }

    func testLongPastedTextBecomesADocumentChip() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        UIPasteboard.general.items = []
        UIPasteboard.general.string = String(repeating: "字", count: 1201)
        view.paste(nil)
        let end = Date().addingTimeInterval(3)
        while Date() < end, vm.attachments.isEmpty { host.settle(window, 0.1) }
        XCTAssertEqual(vm.attachments.count, 1)
        XCTAssertNotNil(vm.attachments.first?.fileName.range(of: #"^pasted_[0-9A-F]{8}\.txt$"#, options: .regularExpression))
        XCTAssertEqual(view.text, "")
    }

    func testRemovingTheFailedChipLeavesItsSibling() throws {
        let (id, vm) = viewModel()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("char-sibling.txt")
        let window = open(id)
        vm.attachments = [InputAttachment(fileName: "good.txt", cacheURL: file, kind: .document),
                          InputAttachment(fileName: "bad.png", cacheURL: file, kind: .image, loadState: .failed)]
        // SwiftUI fills accessibility labels in after a walk asks for them.
        var found: ChatScreenHost.Node?
        let end = Date().addingTimeInterval(4)
        while Date() < end, found == nil {
            host.settle(window, 0.2)
            found = host.node("Remove", in: window)
        }
        let node = try XCTUnwrap(found, "\(host.nodes(in: window).map(\.label).suffix(14))")
        _ = node.object.accessibilityActivate()
        host.settle(window, 0.5)
        XCTAssertEqual(vm.attachments.map(\.fileName), ["good.txt"])
    }

    // MARK: - Drafts

    func testADraftSurvivesSwitchingChats() throws {
        let (first, firstVM) = viewModel()
        let (second, secondVM) = viewModel()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("char-draft.txt")
        let firstWindow = open(first)
        type("half written", into: try field(firstWindow), firstWindow)
        firstVM.attachments = [InputAttachment(fileName: "keep.txt", cacheURL: file, kind: .document)]
        host.settle(firstWindow, 0.4)
        firstWindow.isHidden = true
        firstWindow.rootViewController = nil

        let secondWindow = open(second)
        XCTAssertEqual(try field(secondWindow).text, "", "a draft stays in its own chat")
        XCTAssertEqual(secondVM.attachments.count, 0)
        type("other", into: try field(secondWindow), secondWindow)
        secondWindow.isHidden = true
        secondWindow.rootViewController = nil

        let again = open(first)
        XCTAssertEqual(try field(again).text, "half written")
        XCTAssertEqual(firstVM.attachments.map(\.fileName), ["keep.txt"])
        XCTAssertFalse(try XCTUnwrap(field(again).viewWithTag(999)).isHidden == false)
        XCTAssertEqual(secondVM.inputText, "other")
    }

    // MARK: - Menus

    func testTheSlashMenuOpensFromTheFieldAndTakesTheKeys() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("/", into: view, window)
        XCTAssertTrue(vm.showSlashMenu)
        XCTAssertGreaterThan(vm.filteredSlashCommands.count, 1)
        XCTAssertEqual(vm.slashMenuSelectedIndex, -1, "nothing is selected until an arrow moves")

        key(view, UIKeyCommand.inputDownArrow, window)
        key(view, UIKeyCommand.inputDownArrow, window)
        XCTAssertEqual(vm.slashMenuSelectedIndex, 1)
        XCTAssertEqual(view.selectedRange, NSRange(location: 1, length: 0), "the menu consumed the key")
        key(view, UIKeyCommand.inputUpArrow, window)
        XCTAssertEqual(vm.slashMenuSelectedIndex, 0)

        key(view, "\t", window)
        XCTAssertFalse(view.text.contains("\t"), "the menu consumed Tab")
        XCTAssertFalse(vm.showSlashMenu)
        XCTAssertEqual(view.text, vm.inputText)
        XCTAssertGreaterThan(view.text.count, 1)
    }

    func testClosedMenusLeaveTheKeysToTheField() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("one\ntwo", into: view, window)
        XCTAssertFalse(vm.showSlashMenu)
        view.selectedRange = NSRange(location: 7, length: 0)
        key(view, UIKeyCommand.inputUpArrow, window)
        XCTAssertLessThan(view.selectedRange.location, 4, "the caret moved up a line")
        key(view, "\t", window)
        XCTAssertTrue(view.text.contains("\t"))
    }

    /// Fixed after the rewrite (known bug 11 of chat-screens-holes.md): a file menu with no rows leaves the
    /// arrow keys to the field, as it already left Tab.
    func testAnEmptyFileMenuLeavesTheArrowKeysToTheField() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("one\ntwo @qzxqzx-no-such-file", into: view, window)
        XCTAssertTrue(vm.showMentionMenu, "precondition: the file menu is open")
        XCTAssertTrue(vm.filteredMentionEntries.isEmpty, "precondition: with no rows")
        let end = view.selectedRange.location
        key(view, UIKeyCommand.inputUpArrow, window)
        XCTAssertLessThan(view.selectedRange.location, end, "the caret moved: the key went to the field")
    }

    func testAnAtSignOpensTheMentionMenuAtTheCaret() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("look at @", into: view, window)
        XCTAssertEqual(vm.inputCaret, 9, "UTF-16 caret drives mention detection")
        XCTAssertTrue(vm.showMentionMenu)
        type(" ", into: view, window)
        XCTAssertFalse(vm.showMentionMenu)
    }

    func testTheCaretOffsetCountsUTF16Units() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        type("😀", into: view, window)
        XCTAssertEqual(vm.inputCaret, 2)
    }

    func testAPendingCaretMovesTheCaretOnce() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        vm.inputText = "abcdef"
        host.settle(window, 0.4)
        vm.pendingCaret = 2
        host.settle(window, 0.6)
        XCTAssertEqual(view.selectedRange, NSRange(location: 2, length: 0))
        view.selectedRange = NSRange(location: 4, length: 0)
        host.settle(window, 0.4)
        XCTAssertEqual(view.selectedRange, NSRange(location: 4, length: 0), "it does not fight the user")
    }

    // MARK: - Voice

    /// The mic is a drag gesture, which accessibility activation can't fire,
    /// so this enters voice through the preference the button sets.
    func testVoiceAndBackKeepsTheDraftAndNeverRaisesTheKeyboard() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        type("keep me", into: try field(window), window)

        VoiceModePreference.shared.isVoiceActive = true
        host.settle(window, 1.0)
        XCTAssertNil(fieldIfPresent(window), "the voice panel replaces the field")
        XCTAssertEqual(host.node(id: "chat.composer.mic", in: window)?.label, "Switch to text input")
        XCTAssertEqual(vm.inputText, "keep me")

        VoiceModePreference.shared.isVoiceActive = false
        host.settle(window, 1.0)
        let view = try field(window)
        XCTAssertEqual(view.text, "keep me")
        XCTAssertFalse(view.isFirstResponder, "voice to text must not raise the keyboard")
        XCTAssertFalse(view.allowsFirstResponder)
        XCTAssertFalse(view.becomeFirstResponder(), "a responder hand-off can't focus the new field")
    }

    // MARK: - Focus

    func testTheFocusSignalFocusesTheField() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        XCTAssertFalse(view.isFirstResponder, "opening a chat does not raise the keyboard here")
        vm.requestComposerFocusSignal.send()
        host.settle(window, 0.6)
        XCTAssertTrue(view.isFirstResponder)
    }

    func testAppendRequestsAddTextAndFocus() throws {
        let (id, vm) = viewModel()
        let window = open(id)
        let view = try field(window)
        vm.inputText = "see "
        host.settle(window, 0.4)
        NotificationCenter.default.post(name: .chatInputAppendRequested, object: nil, userInfo: ["text": "foo"])
        host.settle(window, 0.6)
        XCTAssertTrue(view.text.hasPrefix("see foo"), view.text)
        XCTAssertTrue(view.isFirstResponder)
    }

    // MARK: - Dynamic Type

    func testTheComposerStaysUsableAtTheLargestAccessibilitySize() throws {
        let (id, vm) = viewModel()
        let window = open(id, dynamicType: .accessibility5)
        let view = try field(window)
        type("Read this at the largest text size", into: view, window)
        XCTAssertEqual(vm.inputText, "Read this at the largest text size")
        let send = try XCTUnwrap(host.node(id: "chat.composer.send", in: window))
        let mic = try XCTUnwrap(host.node(id: "chat.composer.mic", in: window))
        XCTAssertTrue(window.bounds.contains(CGPoint(x: send.frame.midX, y: send.frame.midY)), "\(send.frame)")
        XCTAssertTrue(window.bounds.contains(CGPoint(x: mic.frame.midX, y: mic.frame.midY)), "\(mic.frame)")
        XCTAssertGreaterThan(view.bounds.width, 120)
        XCTAssertFalse(send.frame.intersects(mic.frame))
        key(view, "\r", window)
        defer { vm.cancel() }
        XCTAssertEqual(vm.messages.first?.content, "Read this at the largest text size")
    }
}
