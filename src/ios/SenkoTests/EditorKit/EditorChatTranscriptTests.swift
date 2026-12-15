import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Ask Senko panel's transcript and composer on a live document chat VM: a send from the panel's own composer
/// reaches the scripted model and its reply lands in the transcript, two transcripts on one VM both update (Review
/// Focus 1), and Stop cancels a running turn.
@MainActor
final class EditorChatTranscriptTests: XCTestCase {
    private typealias S = AgentScript
    private static let prefix = "slides.ask"
    private var h: AgentLoopHarness!
    private var host: FakeEditorHost!
    private var screen: ChatScreenHost!
    private var savedActive: String?

    override func setUp() async throws {
        savedActive = AIChatViewModel.activeSessionId
        AIChatViewModel.activeSessionId = "other"
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        host = FakeEditorHost()
        h.vm.attach(host)
        screen = ChatScreenHost()
        try await screen.waitForScene()
    }

    override func tearDown() async throws {
        screen.tearDown()
        screen = nil
        h.vm.detach()
        await h.stop()
        h = nil
        host = nil
        AIChatViewModel.activeSessionId = savedActive
    }

    /// The transcript over the composer, as the panel stacks them.
    private struct Panel: View {
        let vm: AIChatViewModel
        let state: EditorPanelState
        @State private var focus = false
        @State private var composerHeight: CGFloat = 0

        var body: some View {
            VStack(spacing: 0) {
                EditorChatTranscript(vm: vm, composerHeight: 0, onEdit: { _ in focus = true })
                EditorChatComposer(vm: vm, state: state, idPrefix: EditorChatTranscriptTests.prefix, focus: $focus,
                                   onHeight: { composerHeight = $0 })
            }
        }
    }

    private func id(_ part: EditorChatPanelID) -> String { part.id(Self.prefix) }

    /// Types into the panel's field the way the keyboard does (UITextInput), so the binding is the field's own.
    private func type(_ text: String, in window: UIWindow, file: StaticString = #filePath, line: UInt = #line) {
        guard let field = screen.node(id: id(.field), in: window)?.object as? UITextView else {
            return XCTFail("no field \(id(.field))", file: file, line: line)
        }
        field.insertText(text)
        screen.settle(window, 0.3)
    }

    private func activate(_ part: EditorChatPanelID, in window: UIWindow, file: StaticString = #filePath, line: UInt = #line) {
        guard let node = screen.node(id: id(part), in: window) else {
            return XCTFail("no node \(id(part))", file: file, line: line)
        }
        XCTAssertTrue(node.object.accessibilityActivate(), "\(id(part)) activates", file: file, line: line)
        screen.settle(window, 0.3)
    }

    /// Settles the windows until one of their nodes' labels holds `text` in every window, or the time runs out.
    private func waitForText(_ text: String, in windows: [UIWindow], timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let shown = windows.allSatisfy { w in screen.nodes(in: w).contains { $0.label.contains(text) || $0.value.contains(text) } }
            if shown { return true }
            windows.forEach { screen.settle($0, 0.2) }
        }
        return false
    }

    // MARK: Outgoing text

    func testOutgoingTextAddsAboutLine() {
        XCTAssertEqual(EditorChatSend.outgoingText("Make it bold", chip: .init(label: "Title 1 · Slide 3")),
                       "Make it bold\n\nAbout: Title 1 · Slide 3")
        XCTAssertEqual(EditorChatSend.outgoingText("Make it bold", chip: nil), "Make it bold")
        // Already ending with that exact line: sent as it is.
        XCTAssertEqual(EditorChatSend.outgoingText("Make it bold\n\nAbout: Slide 3", chip: .init(label: "Slide 3")),
                       "Make it bold\n\nAbout: Slide 3")
    }

    func testAttachmentOnlySendSavesJustTheAboutLine() {
        let chip = EditorPanelChip(label: "Slide 3")
        XCTAssertEqual(EditorChatSend.outgoingText("", chip: chip), "About: Slide 3", "no leading blank lines")
        XCTAssertEqual(EditorChatSend.outgoingText("  \n ", chip: chip), "About: Slide 3")
        XCTAssertEqual(EditorChatSend.outgoingText("About: Slide 3", chip: chip), "About: Slide 3", "already just that line")
        // Edited back into the composer: nothing left, and the resend saves the line once.
        XCTAssertEqual(EditorChatSend.strippingAboutLine("About: Slide 3"), "")
        XCTAssertEqual(EditorChatSend.outgoingText(EditorChatSend.strippingAboutLine("About: Slide 3"), chip: chip), "About: Slide 3")
    }

    func testStrippingAboutLine() {
        XCTAssertEqual(EditorChatSend.strippingAboutLine("Make it bold\n\nAbout: Title 1 · Slide 3"), "Make it bold")
        XCTAssertEqual(EditorChatSend.strippingAboutLine("Make it bold"), "Make it bold")
        XCTAssertEqual(EditorChatSend.strippingAboutLine("Make it bold\n\nAbout the title"), "Make it bold\n\nAbout the title")
        XCTAssertEqual(EditorChatSend.strippingAboutLine("One\n\nTwo\nAbout: x"), "One\n\nTwo\nAbout: x")
    }

    // MARK: Hosted

    func testSendFromPanelComposerShowsReply() async throws {
        h.provider.script(.reply(S.text("Done.") + [S.endTurn]))
        let window = screen.host(Panel(vm: h.vm, state: EditorPanelState()))
        type("hi", in: window)
        XCTAssertEqual(h.vm.inputText, "hi")
        activate(.send, in: window)
        let finished = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertTrue(waitForText("Done.", in: [window]), "the reply shows in the panel's transcript")
        XCTAssertEqual(h.vm.messages.first { $0.role == .user }?.content, "hi")
        XCTAssertEqual(AIChatViewModel.activeSessionId, "other")
    }

    func testSendWithChipAddsAboutLine() async throws {
        h.provider.script(.reply(S.text("Done.") + [S.endTurn]))
        let state = EditorPanelState(chip: .init(label: "Slide 3"))
        let window = screen.host(Panel(vm: h.vm, state: state))
        type("Make it bold", in: window)
        activate(.send, in: window)
        _ = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && !self.h.vm.isProcessing }
        XCTAssertEqual(h.vm.messages.first { $0.role == .user }?.content, "Make it bold\n\nAbout: Slide 3")
        XCTAssertEqual(state.chip, .init(label: "Slide 3"), "the chip stays until the editor clears it")
    }

    func testEditAndResendKeepsOneAboutLine() async throws {
        h.provider.script(.reply(S.text("Done.") + [S.endTurn]), .reply(S.text("Done again.") + [S.endTurn]))
        let state = EditorPanelState(chip: .init(label: "Slide 3"))
        let window = screen.host(Panel(vm: h.vm, state: state))
        type("Make it bold", in: window)
        activate(.send, in: window)
        _ = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && !self.h.vm.isProcessing }
        screen.settle(window, 0.4)
        let sent = try XCTUnwrap(h.vm.messages.first { $0.role == .user })
        XCTAssertEqual(sent.content, "Make it bold\n\nAbout: Slide 3")

        var edited: [String] = []
        ChatTranscriptActions.embedded(vm: h.vm, onEdit: { edited.append($0) }).edit(sent.id)
        XCTAssertEqual(h.vm.inputText, "Make it bold", "the About line doesn't come back into the composer")
        XCTAssertEqual(edited, ["Make it bold"])
        screen.settle(window, 0.3)
        activate(.send, in: window)
        let again = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 2 && !self.h.vm.isProcessing }
        XCTAssertTrue(again)
        let users = h.vm.messages.filter { $0.role == .user }
        XCTAssertEqual(users.map(\.content), ["Make it bold\n\nAbout: Slide 3"], "the edit replaced the message, with one About line")
    }

    /// The alert SwiftUI presents over the window, if any.
    private func presentedAlert(in window: UIWindow) -> UIAlertController? {
        var vc = window.rootViewController?.presentedViewController
        while let current = vc, !(current is UIAlertController) { vc = current.presentedViewController }
        return vc as? UIAlertController
    }

    func testContextPromptPresentsAlert() async throws {
        // Near capacity: contextAllowsSend parks the message and raises the compact prompt.
        let window = screen.host(Panel(vm: h.vm, state: EditorPanelState()))
        XCTAssertNil(presentedAlert(in: window))
        h.vm.pendingSendText = "parked"
        h.vm.showCompactBeforeSendPrompt = true
        screen.settle(window, 1.0)
        let compact = try XCTUnwrap(presentedAlert(in: window), "Context Near Capacity is presented")
        XCTAssertEqual(compact.title, AppLocalized("Context Near Capacity"))
        XCTAssertEqual(compact.actions.map(\.title), [AppLocalized("Compact & Send"), AppLocalized("Compact & Enable Auto-Compact"),
                                                      AppLocalized("Cancel")])
        h.vm.showCompactBeforeSendPrompt = false
        h.vm.cancelCompactBeforeSend()
    }

    func testTwoTranscriptsOneVM() async throws {
        h.provider.script(.reply(S.text("Done.") + [S.endTurn]))
        let panel = screen.host(Panel(vm: h.vm, state: EditorPanelState()))
        let other = screen.host(EditorChatTranscript(vm: h.vm, composerHeight: 0, onEdit: { _ in }))
        type("hi", in: panel)
        activate(.send, in: panel)
        let finished = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertTrue(waitForText("Done.", in: [panel, other]), "both transcripts show the reply")
    }

    private func collectionView(in window: UIWindow) -> UICollectionView? {
        func find(_ v: UIView) -> UICollectionView? {
            if let cv = v as? UICollectionView { return cv }
            for sub in v.subviews { if let cv = find(sub) { return cv } }
            return nil
        }
        return find(window)
    }

    /// A user drag to `y`: browsing mode first, so the list does not re-pin to the bottom.
    private func drag(_ cv: UICollectionView, to y: CGFloat) {
        cv.delegate?.scrollViewWillBeginDragging?(cv)
        cv.contentOffset.y = y
    }

    /// Two lists on one chat: scrolling the embedded one away from the bottom leaves the chat screen's flags alone.
    func testEmbeddedListScrollKeepsChatScreenFlags() async throws {
        let long = String(repeating: "A line of the reply that makes the row tall. ", count: 40)
        let chat = screen.host(CollectionViewMessageListV3(vm: h.vm, inputFocused: false, maxContentWidth: 0,
                                                          floatingBarHeight: 0, inputBarHeight: 0))
        let panel = screen.host(EditorChatTranscript(vm: h.vm, composerHeight: 0, onEdit: { _ in }))
        h.provider.script(.reply(S.text((0..<60).map { "Paragraph \($0). \(long)" }.joined(separator: "\n\n")) + [S.endTurn]))
        h.vm.inputText = "hi"
        h.vm.send()
        let finished = await h.waitUntil(timeout: 30) { self.h.provider.requests.count >= 1 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        screen.settle(chat, 1.0)
        screen.settle(panel, 1.0)
        let chatList = try XCTUnwrap(collectionView(in: chat))
        let panelList = try XCTUnwrap(collectionView(in: panel))
        let bottomY = { (cv: UICollectionView) in cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom }
        chatList.contentOffset.y = bottomY(chatList)
        screen.settle(chat, 0.4)
        XCTAssertGreaterThan(chatList.contentSize.height, chatList.bounds.height * 2, "tall enough to scroll: \(chatList.contentSize) in \(chatList.bounds)")
        XCTAssertGreaterThan(panelList.contentSize.height, panelList.bounds.height * 2, "panel list tall enough: \(panelList.contentSize)")
        XCTAssertTrue(h.vm.isNearBottom, "the chat screen's list is at the bottom")
        XCTAssertFalse(h.vm.isAtFirstTurn)

        drag(panelList, to: -panelList.adjustedContentInset.top)
        screen.settle(panel, 0.4)
        XCTAssertTrue(h.vm.isNearBottom, "the embedded list scrolled away; the chat screen's flag did not follow")
        XCTAssertFalse(h.vm.isAtFirstTurn, "nor the first-turn flag")

        // And the chat screen's list scrolling away moves the chat screen's flags as before.
        drag(chatList, to: -chatList.adjustedContentInset.top)
        screen.settle(chat, 0.4)
        XCTAssertFalse(h.vm.isNearBottom)
        XCTAssertTrue(h.vm.isAtFirstTurn)
    }

    /// Two lists on one long chat, the chat screen's list scrolled to the top (its flag says "not near bottom").
    private func twoListsChatAway() async throws -> (chat: UIWindow, panel: UIWindow, chatList: UICollectionView, panelList: UICollectionView) {
        let long = String(repeating: "A line of the reply that makes the row tall. ", count: 40)
        let chat = screen.host(CollectionViewMessageListV3(vm: h.vm, inputFocused: false, maxContentWidth: 0,
                                                          floatingBarHeight: 0, inputBarHeight: 0))
        let panel = screen.host(EditorChatTranscript(vm: h.vm, composerHeight: 0, onEdit: { _ in }))
        h.provider.script(.reply(S.text((0..<60).map { "Paragraph \($0). \(long)" }.joined(separator: "\n\n")) + [S.endTurn]))
        h.vm.inputText = "hi"
        h.vm.send()
        let finished = await h.waitUntil(timeout: 30) { self.h.provider.requests.count >= 1 && !self.h.vm.isProcessing }
        XCTAssertTrue(finished)
        screen.settle(chat, 1.0)
        screen.settle(panel, 1.0)
        let chatList = try XCTUnwrap(collectionView(in: chat))
        let panelList = try XCTUnwrap(collectionView(in: panel))
        drag(chatList, to: -chatList.adjustedContentInset.top)
        screen.settle(chat, 0.4)
        XCTAssertFalse(h.vm.isNearBottom, "the chat screen's list is scrolled away")
        return (chat, panel, chatList, panelList)
    }

    /// The chat screen is scrolled away (so the VM's flag withholds the scroll signal), but an embedded list that is
    /// itself following the bottom is brought back to it by new content.
    func testEmbeddedListAtBottomFollowsWhileChatScreenIsAway() async throws {
        let lists = try await twoListsChatAway()
        let coordinator = try XCTUnwrap(lists.panelList.delegate as? CollectionViewMessageListV3.Coordinator)
        XCTAssertTrue(coordinator.listNearBottom)
        let list = lists.panelList
        // The bottom now: the self-sizing list replaces estimated row heights as rows lay out, so it is read afresh.
        func bottom() -> CGFloat { list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom }
        // Off the bottom without a user drag (still following), as content growing under it leaves it.
        list.contentOffset.y = bottom() - 400
        h.vm.followBottomIfNearBottom()
        // The signal is delivered on the main queue, which the test only serves while it awaits.
        let followed = await h.waitUntil(timeout: 5) { abs(list.contentOffset.y - bottom()) <= 2 }
        XCTAssertTrue(followed, "the embedded list followed to the bottom: \(list.contentOffset.y) vs \(bottom())")
        XCTAssertEqual(list.contentOffset.y, bottom(), accuracy: 2, "the embedded list followed to the bottom")
        XCTAssertFalse(h.vm.isNearBottom, "the chat screen's flag stayed")
    }

    func testEmbeddedListScrolledUpDoesNotFollow() async throws {
        let lists = try await twoListsChatAway()
        let top = -lists.panelList.adjustedContentInset.top
        drag(lists.panelList, to: top + 300)
        screen.settle(lists.panel, 0.4)
        let before = lists.panelList.contentOffset.y
        h.vm.followBottomIfNearBottom()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(lists.panelList.contentOffset.y, before, accuracy: 2, "an embedded list the user scrolled up stays put")
    }

    func testStopWhileRunning() async throws {
        h.provider.script(.stall(S.text("Working")))
        let window = screen.host(Panel(vm: h.vm, state: EditorPanelState()))
        type("hi", in: window)
        activate(.send, in: window)
        let started = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && self.h.vm.isProcessing }
        XCTAssertTrue(started)
        screen.settle(window, 0.4)
        XCTAssertNotNil(screen.node(id: id(.stop), in: window), "the send button shows Stop while the turn runs")
        XCTAssertNil(screen.node(id: id(.send), in: window))
        activate(.stop, in: window)
        let idle = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
        XCTAssertTrue(idle)
        XCTAssertTrue(h.vm.userDidCancel, "Stop went through cancel()")
        screen.settle(window, 0.4)
        XCTAssertNotNil(screen.node(id: id(.send), in: window))
    }

    // MARK: Transcript actions

    /// The panel offers only what it can run: Withdraw takes a queued message back; Delete From Here, Force Sync, Copy
    /// Screenshot and Soul settings have no home in an editor, so their buttons are hidden.
    func testEmbeddedRowsHideActionsThePanelCannotRun() {
        let actions = ChatTranscriptActions.embedded(vm: h.vm, onEdit: { _ in })
        XCTAssertNil(actions.deleteFrom)
        XCTAssertNil(actions.forceSync)
        XCTAssertNil(actions.screenshot)
        XCTAssertNil(actions.openSoulSettings)

        let user = ChatMessage(role: .user, content: "Hello")
        let reply = ChatMessage(role: .assistant, content: "Hi", blocks: [AssistantBlock(kind: .text, content: "Hi")])
        let coordinator = CollectionViewMessageListV3.Coordinator()
        coordinator.vm = h.vm
        coordinator.actions = actions
        for message in [user, reply] {
            let bridge = CellStateBridgeV2()
            coordinator.updateBridge(bridge, message: message, in: [user, reply], initialSetup: true)
            XCTAssertNil(bridge.onDeleteFrom, "\(message.role)")
            XCTAssertNil(bridge.onForceSync, "\(message.role)")
            XCTAssertNil(bridge.onCopyScreenshot, "\(message.role)")
            XCTAssertNotNil(bridge.onRetry, "\(message.role): what the panel runs stays")
        }
    }

    func testEmbeddedWithdrawTakesBackAQueuedMessage() async throws {
        h.provider.script(.stall(S.text("Working")))
        let window = screen.host(Panel(vm: h.vm, state: EditorPanelState()))
        type("first", in: window)
        activate(.send, in: window)
        let started = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && self.h.vm.isProcessing }
        XCTAssertTrue(started)
        // What the panel composer's send does while a turn runs.
        h.vm.inputText = "later"
        h.vm.enqueuePrompt()
        let queued = await h.waitUntil(timeout: 10) { self.h.vm.messages.contains { $0.isQueued } }
        XCTAssertTrue(queued, "a send while the turn runs queues")
        let message = try XCTUnwrap(h.vm.messages.first { $0.isQueued })

        let coordinator = CollectionViewMessageListV3.Coordinator()
        coordinator.vm = h.vm
        coordinator.actions = .embedded(vm: h.vm, onEdit: { _ in })
        let bridge = CellStateBridgeV2()
        coordinator.updateBridge(bridge, message: message, in: h.vm.messages, initialSetup: true)
        let withdraw = try XCTUnwrap(bridge.onWithdraw, "the queued row offers Withdraw")
        withdraw()
        let gone = await h.waitUntil(timeout: 10) { !self.h.vm.messages.contains { $0.id == message.id } }
        XCTAssertTrue(gone, "Withdraw took the queued message back")
        h.vm.stopCurrentCommand()
        _ = await h.waitUntil(timeout: 20) { !self.h.vm.isProcessing }
    }

    func testEmbeddedEditPutsTextInComposer() {
        let message = ChatMessage(role: .user, content: "Make it blue")
        h.vm.messages.append(message)
        var edited: [String] = []
        let actions = ChatTranscriptActions.embedded(vm: h.vm, onEdit: { edited.append($0) })
        actions.edit(message.id)
        XCTAssertEqual(h.vm.inputText, "Make it blue")
        XCTAssertEqual(edited, ["Make it blue"])
    }
}
