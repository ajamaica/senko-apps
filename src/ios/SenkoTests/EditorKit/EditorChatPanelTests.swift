import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Ask Senko panel container and its session: open attaches the document's chat to the editor and close detaches
/// it (stopping a run once, Review Focus 2), opening and closing without a send leaves no session row (Review Focus 3),
/// and the panel's sheet collapses when Senko starts editing, shows the Updated / Undo row, and becomes a side panel on
/// an iPad-sized window.
@MainActor
final class EditorChatPanelTests: XCTestCase {
    private typealias S = AgentScript
    private static let prefix = "slides.ask"
    private let ref = DocumentRef(kind: "slides", id: "A1", name: "Q3")
    private var h: AgentLoopHarness!
    private var screen: ChatScreenHost?
    private var savedActive: String?

    override func setUp() async throws {
        savedActive = AIChatViewModel.activeSessionId
        AIChatViewModel.activeSessionId = "other"
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
    }

    override func tearDown() async throws {
        screen?.tearDown()
        screen = nil
        h.vm.detach()
        await h.stop()
        h = nil
        AIChatViewModel.activeSessionId = savedActive
    }

    private func id(_ part: EditorChatPanelID) -> String { part.id(Self.prefix) }

    /// A session on the harness's scripted VM, opened.
    private func openHarnessSession(host: FakeEditorHost) async -> EditorChatSession {
        let vm = h.vm!
        let session = EditorChatSession(ref: host.documentRef, host: host, loadVM: { _ in vm })
        await session.open()
        return session
    }

    /// The test simulator is a Duo whose outer display gives any portrait window a right inset (the rail), so the
    /// phone and iPad cases turn the rail off.
    private func hostPanel(_ session: EditorChatSession, state: EditorPanelState, sideRail: Bool? = false,
                           width: CGFloat = 390, height: CGFloat = 844, placement: EditorChatPanelPlacement? = nil,
                           emptyState: AnyView? = nil) async throws -> UIWindow {
        let screen = ChatScreenHost()
        try await screen.waitForScene()
        self.screen = screen
        return screen.host(EditorChatPanel(session: session, state: state, idPrefix: Self.prefix, sideRail: sideRail,
                                           placement: placement, emptyState: emptyState, onClose: {}),
                           width: width, height: height, settleFor: 1.0)
    }

    // MARK: Session

    func testOpenAttachesCloseDetaches() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = EditorChatSession(ref: ref, host: host)
        await session.open()
        let vm = try XCTUnwrap(session.vm)
        XCTAssertTrue(vm.editorHost === host)
        XCTAssertTrue(vm.isEmbedded)
        XCTAssertTrue(session.isOpen)
        session.close()
        XCTAssertNil(vm.editorHost)
        XCTAssertFalse(vm.isEmbedded)
        XCTAssertFalse(session.isOpen)
        session.close()
        XCTAssertNil(vm.editorHost, "a second close is a no-op")
        XCTAssertFalse(session.isOpen)
    }

    func testOpenAndCloseWithoutSendingCreatesNoSession() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = EditorChatSession(ref: ref, host: host)
        await session.open()
        XCTAssertNotNil(session.vm)
        session.close()
        let row = await ChatStore.shared.newestSession(for: ref)
        XCTAssertNil(row, "no session row for slides/A1")
        XCTAssertEqual(AIChatViewModel.activeSessionId, "other")
        XCTAssertFalse(ViewModelCache.shared.hasDraft(for: ref), "the unsent draft is released")
    }

    func testCloseMidRunStopsOnce() async throws {
        let host = FakeEditorHost(documentRef: ref)
        host.tools = [AgentToolDefinition(name: "senko_test", description: "Test editor tool.",
                                          parameters: ["x": AgentToolParam(type: .integer, description: "A number.")],
                                          required: [])]
        let session = await openHarnessSession(host: host)
        h.provider.script(.reply(S.tool("t1", "senko_test", ["x": 1]) + [S.toolUse]), .stall([]))
        h.vm.inputText = "change slide 2"
        h.vm.send()
        let slow = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 2 }
        XCTAssertTrue(slow, "the slow step after the host tool started")
        try? await Task.sleep(nanoseconds: 300_000_000)

        session.close()
        let ended = await h.waitUntil(timeout: 20) { !host.ends.isEmpty && !self.h.vm.isProcessing }
        XCTAssertTrue(ended)
        try? await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(host.begins, 1)
        XCTAssertEqual(host.ends, [.stopped])
        XCTAssertFalse(h.vm.isProcessing, "the chat stays usable")
        XCTAssertEqual(AIChatViewModel.activeSessionId, "other")
    }

    func testBackgroundCloses() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        XCTAssertTrue(h.vm.isEmbedded)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(h.vm.isEmbedded)
        XCTAssertFalse(session.isOpen)
    }

    // MARK: Earlier

    func testEarlierCount() {
        let roles: [ChatMessageRole] = [.user, .assistant, .user, .assistant, .user, .assistant]
        let messages = roles.map { ChatMessage(role: $0, content: "x") }
        XCTAssertEqual(EditorChatEarlier.count(messages: messages), 4)
        XCTAssertEqual(EditorChatEarlier.count(messages: []), 0)
        XCTAssertEqual(EditorChatEarlier.count(messages: [ChatMessage(role: .assistant, content: "x")]), 0)
    }

    // MARK: Hosted

    func testAutoCollapseOnSenkoEditing() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let state = EditorPanelState(contextLine: "Slide 2 of 9")
        let window = try await hostPanel(session, state: state)
        let screen = try XCTUnwrap(screen)
        XCTAssertNotNil(screen.node(id: id(.expand), in: window), "opens at half: expand shows")
        XCTAssertNil(screen.node(id: id(.collapse), in: window))
        XCTAssertNotNil(screen.node(id: id(.transcript), in: window))
        XCTAssertNotNil(screen.node(id: id(.grabber), in: window))
        XCTAssertNotNil(screen.node(id: id(.context), in: window))

        state.senkoEditing = true
        screen.settle(window, 1.0)
        XCTAssertNil(screen.node(id: id(.transcript), in: window), "collapsed hides the transcript")
        XCTAssertNil(screen.node(id: id(.collapse), in: window))
        XCTAssertNotNil(screen.node(id: id(.composer), in: window))
        XCTAssertNotNil(screen.node(id: id(.expand), in: window))

        // The user opens it again: a second edit in the same message doesn't collapse it.
        XCTAssertTrue(try XCTUnwrap(screen.node(id: id(.expand), in: window)).object.accessibilityActivate())
        screen.settle(window, 1.0)
        XCTAssertNotNil(screen.node(id: id(.transcript), in: window))
        state.senkoEditing = false
        screen.settle(window, 0.3)
        state.senkoEditing = true
        screen.settle(window, 1.0)
        XCTAssertNotNil(screen.node(id: id(.transcript), in: window), "the user's choice wins until the next message")
    }

    func testUndoRowStates() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        var undone = 0
        let state = EditorPanelState(onUndo: { undone += 1 })
        let window = try await hostPanel(session, state: state)
        let screen = try XCTUnwrap(screen)
        XCTAssertNil(screen.node(id: id(.updated), in: window))
        XCTAssertNil(screen.node(id: id(.undo), in: window))

        state.undo = .available
        screen.settle(window, 0.6)
        XCTAssertNotNil(screen.node(id: id(.updated), in: window))
        let undo = try XCTUnwrap(screen.node(id: id(.undo), in: window))
        XCTAssertTrue(undo.object.accessibilityActivate())
        screen.settle(window, 0.3)
        XCTAssertEqual(undone, 1)

        state.undo = .unavailable("You edited the slide after Senko")
        screen.settle(window, 0.6)
        XCTAssertNotNil(screen.node(id: id(.updated), in: window))
        XCTAssertNil(screen.node(id: id(.undo), in: window))
        let off = try XCTUnwrap(screen.node(id: id(.undoOff), in: window))
        // VoiceOver reads "Undo", then why it's off.
        XCTAssertEqual(off.label, AppLocalized("Undo"))
        XCTAssertEqual(off.value, "You edited the slide after Senko")
        XCTAssertTrue(off.traits.contains(.notEnabled))
    }

    func testChipShowsAndRemoves() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        var removed = 0
        let state = EditorPanelState(chip: .init(label: "Slide 3"), onRemoveChip: { removed += 1 })
        let window = try await hostPanel(session, state: state)
        let screen = try XCTUnwrap(screen)
        XCTAssertNotNil(screen.node(id: id(.chip), in: window))
        XCTAssertTrue(try XCTUnwrap(screen.node(id: id(.chipRemove), in: window)).object.accessibilityActivate())
        screen.settle(window, 0.3)
        XCTAssertEqual(removed, 1)
    }

    /// Empty-state suggestions (spec 2026-11-25 §4.5): icon + label rows while the transcript is empty; a tap sends the
    /// suggestion's prompt as the user's message, and the rows go once the conversation has started.
    func testSuggestionTapSendsPrompt() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let state = EditorPanelState()
        state.suggestions = [
            EditorPanelSuggestion(id: "summarize", label: "Summarize this page", symbol: "doc.text.magnifyingglass",
                                  prompt: "Summarize this page"),
            EditorPanelSuggestion(id: "find", label: "Find on this page", symbol: "magnifyingglass",
                                  prompt: "Find on this page"),
        ]
        h.provider.script(.reply(S.text("Here is the summary.") + [S.endTurn]))
        let window = try await hostPanel(session, state: state)
        let screen = try XCTUnwrap(screen)
        let row = try XCTUnwrap(suggestionNode(screen, window, "summarize"))
        XCTAssertEqual(row.label, "Summarize this page")
        XCTAssertTrue(row.traits.contains(.button))
        XCTAssertGreaterThanOrEqual(row.frame.height, 44 - 0.01)
        XCTAssertNotNil(screen.node(id: EditorChatPanelID.suggestion(Self.prefix, "find"), in: window))
        XCTAssertTrue(row.object.accessibilityActivate())
        let replied = await h.waitUntil(timeout: 20) { self.h.provider.requests.count >= 1 && !self.h.vm.isProcessing }
        XCTAssertTrue(replied)
        XCTAssertEqual(h.vm.messages.first { $0.role == .user }?.content, "Summarize this page")
        screen.settle(window, 0.5)
        XCTAssertNil(screen.node(id: EditorChatPanelID.suggestion(Self.prefix, "find"), in: window), "no suggestions once the chat has messages")
    }

    /// A suggestion row: the scroll view's elements are built on the first accessibility walk, so it looks a few times.
    private func suggestionNode(_ screen: ChatScreenHost, _ window: UIWindow, _ suggestionID: String) -> ChatScreenHost.Node? {
        for _ in 0..<5 {
            if let node = screen.node(id: EditorChatPanelID.suggestion(Self.prefix, suggestionID), in: window) { return node }
            screen.settle(window, 0.3)
        }
        return nil
    }

    /// Fix round 1, item 3: a draft in the composer hides the suggestions, so a tap can never overwrite it.
    func testSuggestionsHideWhileDrafting() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let state = EditorPanelState()
        state.suggestions = [EditorPanelSuggestion(id: "summarize", label: "Summarize this page",
                                                   symbol: "doc.text.magnifyingglass", prompt: "Summarize this page")]
        let window = try await hostPanel(session, state: state)
        let screen = try XCTUnwrap(screen)
        // Shown first, so the lookup below can find the row: its absence then means hidden, not "never rendered".
        var shown = false
        for _ in 0..<20 where !shown {
            screen.settle(window, 0.1)
            shown = screen.node(id: EditorChatPanelID.suggestion(Self.prefix, "summarize"), in: window) != nil
        }
        XCTAssertTrue(shown, "an empty composer shows the suggestions")
        h.vm.inputText = "half typed"
        var hidden = false
        for _ in 0..<20 where !hidden {
            screen.settle(window, 0.1)
            hidden = screen.node(id: EditorChatPanelID.suggestion(Self.prefix, "summarize"), in: window) == nil
        }
        XCTAssertTrue(hidden, "a draft hides the suggestions")
        h.vm.inputText = ""
        screen.settle(window, 0.5)
        XCTAssertNotNil(screen.node(id: EditorChatPanelID.suggestion(Self.prefix, "summarize"), in: window))
    }

    /// Fix round 1, minor 2: a suggestion that needs more from the user (Find) fills the composer and doesn't send.
    func testNonSendingSuggestionPrefills() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let state = EditorPanelState()
        state.suggestions = [EditorPanelSuggestion(id: "find", label: "Find on this page", symbol: "magnifyingglass",
                                                   prompt: "Find on this page: ", sends: false)]
        let window = try await hostPanel(session, state: state)
        let screen = try XCTUnwrap(screen)
        let row = try XCTUnwrap(suggestionNode(screen, window, "find"))
        XCTAssertTrue(row.object.accessibilityActivate())
        screen.settle(window, 0.5)
        XCTAssertEqual(h.vm.inputText, "Find on this page: ")
        XCTAssertTrue(h.vm.messages.isEmpty, "nothing sent")
        XCTAssertEqual(h.provider.requests.count, 0)
    }

    func testCloseButtonClosesSession() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let screen = ChatScreenHost()
        try await screen.waitForScene()
        self.screen = screen
        var closed = 0
        let window = screen.host(EditorChatPanel(session: session, state: EditorPanelState(), idPrefix: Self.prefix,
                                                 sideRail: false, onClose: { closed += 1 }), settleFor: 1.0)
        XCTAssertTrue(try XCTUnwrap(screen.node(id: id(.close), in: window)).object.accessibilityActivate())
        screen.settle(window, 0.5)
        XCTAssertFalse(session.isOpen)
        XCTAssertFalse(h.vm.isEmbedded)
        XCTAssertEqual(closed, 1)
    }

    /// Final review I4 (ported from the old card's testWithoutAModelTheCardLinksToAISettings and
    /// testTheProviderRunnerWithNoModelShowsTheSettingsLink): a send that finds no model set up offers "Open AI Settings"
    /// at the top of the conversation, a 44 pt button with an icon and a label that runs the editor's route; it goes
    /// once a reply runs. Android twin: SettingsRow.
    func testNoModelOffersOpenAISettings() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let screen = ChatScreenHost()
        try await screen.waitForScene()
        self.screen = screen
        var opened = 0
        let window = screen.host(EditorChatPanel(session: session, state: EditorPanelState(), idPrefix: Self.prefix,
                                                 sideRail: false, onOpenSettings: { opened += 1 }, onClose: {}),
                                 settleFor: 1.0)
        XCTAssertNil(screen.node(id: id(.settings), in: window), "no route while nothing went wrong")

        let notice = ChatMessage(role: .assistant, content: "", blocks: [])
        notice.error = AgentTurnRunner.noModelNotice
        h.vm.messages.append(notice)
        screen.settle(window, 0.6)
        let route = try XCTUnwrap(screen.node(id: id(.settings), in: window))
        XCTAssertEqual(route.label, AppLocalized("Open AI Settings"))
        XCTAssertGreaterThanOrEqual(route.frame.height, 44 - 0.01)
        XCTAssertTrue(route.traits.contains(.button))
        let transcript = try XCTUnwrap(screen.node(id: id(.transcript), in: window))
        XCTAssertLessThanOrEqual(route.frame.maxY, transcript.frame.minY + 0.5, "at the top of the conversation")
        XCTAssertTrue(route.object.accessibilityActivate())
        screen.settle(window, 0.3)
        XCTAssertEqual(opened, 1, "the editor's route runs")

        h.vm.messages.append(ChatMessage(role: .assistant, content: "Done.", blocks: []))
        screen.settle(window, 0.6)
        XCTAssertNil(screen.node(id: id(.settings), in: window), "a reply that runs takes the route away")
    }

    func testNoModelNoticeIsTheSetupSignal() {
        let notice = ChatMessage(role: .assistant, content: "", blocks: [])
        notice.error = AgentTurnRunner.noModelNotice
        XCTAssertTrue(EditorChatSettings.needsSetup(messages: [ChatMessage(role: .user, content: "Hi", blocks: []), notice]))
        let failed = ChatMessage(role: .assistant, content: "", blocks: [])
        failed.error = "The network went away."
        XCTAssertFalse(EditorChatSettings.needsSetup(messages: [failed]))
        XCTAssertFalse(EditorChatSettings.needsSetup(messages: []))
        XCTAssertEqual(EditorChatSettings.url.absoluteString, "senko://settings/providers")
    }

    func testSidePanelOnIPadSize() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let window = try await hostPanel(session, state: EditorPanelState(), width: 1024, height: 1366)
        let screen = try XCTUnwrap(screen)
        XCTAssertNil(screen.node(id: id(.grabber), in: window))
        XCTAssertNotNil(screen.node(id: id(.panel), in: window))
        XCTAssertNil(screen.node(id: id(.expand), in: window), "no detents beside the document")
        XCTAssertNotNil(screen.node(id: id(.transcript), in: window))
        XCTAssertNotNil(screen.node(id: id(.composer), in: window))
    }

    /// Duo's outer display (R13): the phone sheet, so the document stays in view, with model and ✕ in the side rail and
    /// the size button in the sheet; it still collapses while Senko edits.
    func testDuoRailKeepsTheSheet() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let state = EditorPanelState()
        let window = try await hostPanel(session, state: state, sideRail: true, width: 466, height: 678)
        let screen = try XCTUnwrap(screen)
        XCTAssertNotNil(screen.node(id: id(.grabber), in: window))
        XCTAssertNotNil(screen.node(id: id(.expand), in: window), "the size button stays in the sheet")
        let panel = try XCTUnwrap(screen.node(id: id(.panel), in: window))
        XCTAssertLessThan(panel.frame.height, 600, "the document stays in view above the sheet")
        let header = try XCTUnwrap(screen.node(id: id(.header), in: window))
        let close = try XCTUnwrap(screen.node(id: id(.close), in: window), "✕ in the side rail")
        let model = try XCTUnwrap(screen.node(id: id(.model), in: window))
        XCTAssertFalse(header.frame.intersects(close.frame), "✕ is not in the sheet's header")
        XCTAssertFalse(header.frame.intersects(model.frame), "model is not in the sheet's header")

        state.senkoEditing = true
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertNil(screen.node(id: id(.transcript), in: window), "collapsed while Senko edits")
        XCTAssertNotNil(screen.node(id: id(.composer), in: window))
    }

    // MARK: Fill and the empty slot (Code, Phase 3 Task 2)

    /// `.fill`: the side panel's content over the whole container, with no grabber, detents, size button or ✕ (the
    /// container's own chrome closes nothing), at a phone size and an iPad size alike.
    func testFillHasNoGrabberDetentsOrClose() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let window = try await hostPanel(session, state: EditorPanelState(contextLine: "a.swift · line 3"), placement: .fill)
        let screen = try XCTUnwrap(screen)
        let panel = try XCTUnwrap(screen.node(id: id(.panel), in: window))
        // It fills its container: the whole window, or, where the window is taller than the screen (an 844-pt window on
        // the folded Duo's 678-pt screen), the part of it on screen.
        let visible = min(window.bounds.height, window.windowScene?.screen.bounds.height ?? window.bounds.height)
        XCTAssertGreaterThanOrEqual(panel.frame.height, visible - 1, "it fills its container")
        XCTAssertLessThanOrEqual(panel.frame.height, window.bounds.height + 1)
        for part in [EditorChatPanelID.header, .context, .model, .transcript, .composer, .field] {
            XCTAssertNotNil(screen.node(id: id(part), in: window), part.rawValue)
        }
        for part in [EditorChatPanelID.grabber, .expand, .collapse, .close] {
            XCTAssertNil(screen.node(id: id(part), in: window), part.rawValue)
        }

        screen.tearDown()
        let wide = try await hostPanel(session, state: EditorPanelState(), width: 1024, height: 1366, placement: .fill)
        let again = try XCTUnwrap(self.screen)
        XCTAssertGreaterThan(try XCTUnwrap(again.node(id: id(.panel), in: wide)).frame.width, 1000, "not the 360–420 side panel")
        XCTAssertNil(again.node(id: id(.close), in: wide))
        XCTAssertNil(again.node(id: id(.grabber), in: wide))
    }

    /// Duo's outer display: model goes in the side rail (below the caller's rail items), and there is still no ✕.
    func testFillOnTheRailMovesModelOnly() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let window = try await hostPanel(session, state: EditorPanelState(), sideRail: true, width: 466, height: 678,
                                         placement: .fill)
        let screen = try XCTUnwrap(screen)
        let header = try XCTUnwrap(screen.node(id: id(.header), in: window))
        let model = try XCTUnwrap(screen.node(id: id(.model), in: window), "model in the side rail")
        XCTAssertFalse(header.frame.intersects(model.frame), "model is not in the header")
        XCTAssertNil(screen.node(id: id(.close), in: window))
        XCTAssertNil(screen.node(id: id(.grabber), in: window))
    }

    /// Senko editing never collapses `.fill` (only the sheet collapses by itself).
    func testFillNeverAutoCollapses() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let state = EditorPanelState()
        let window = try await hostPanel(session, state: state, placement: .fill)
        let screen = try XCTUnwrap(screen)
        let before = try XCTUnwrap(screen.node(id: id(.panel), in: window)).frame
        state.senkoEditing = true
        screen.settle(window, 1.0)
        XCTAssertNotNil(screen.node(id: id(.transcript), in: window), "the transcript stays")
        XCTAssertNotNil(screen.node(id: id(.header), in: window))
        XCTAssertEqual(try XCTUnwrap(screen.node(id: id(.panel), in: window)).frame, before, "same size while Senko edits")
        XCTAssertNil(screen.node(id: id(.expand), in: window))
    }

    /// The caller's empty state shows in the transcript's place only while the chat has no messages; a panel without
    /// one shows the transcript as before.
    func testEmptySlotShowsOnlyWithoutMessages() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let empty = AnyView(Text(verbatim: "Nothing yet").accessibilityIdentifier("test.empty"))
        // A chat with no stored session yet.
        let stored = h.vm.sessionId
        h.vm.sessionId = nil
        let window = try await hostPanel(session, state: EditorPanelState(), placement: .fill, emptyState: empty)
        let screen = try XCTUnwrap(screen)
        XCTAssertNotNil(screen.node(id: "test.empty", in: window), "no messages: the empty state")
        XCTAssertNil(screen.node(id: id(.transcript), in: window), "in the transcript's place")
        XCTAssertNotNil(screen.node(id: id(.composer), in: window))

        h.vm.messages.append(ChatMessage(role: .user, content: "Explain this project", blocks: []))
        screen.settle(window, 0.8)
        XCTAssertNil(screen.node(id: "test.empty", in: window), "a message takes it away")
        XCTAssertNotNil(screen.node(id: id(.transcript), in: window))

        // The sheet takes the slot too; with no slot given, an empty chat shows the transcript as today.
        h.vm.messages.removeAll()
        screen.tearDown()
        let sheet = try await hostPanel(session, state: EditorPanelState(), emptyState: empty)
        XCTAssertNotNil(try XCTUnwrap(self.screen).node(id: "test.empty", in: sheet))
        try XCTUnwrap(self.screen).tearDown()
        let plain = try await hostPanel(session, state: EditorPanelState())
        XCTAssertNotNil(try XCTUnwrap(self.screen).node(id: id(.transcript), in: plain))
        XCTAssertNil(try XCTUnwrap(self.screen).node(id: "test.empty", in: plain))

        // A stored session whose history isn't read yet: no empty state (it would flash before the history).
        try XCTUnwrap(self.screen).tearDown()
        h.vm.sessionId = stored
        let unread = try await hostPanel(session, state: EditorPanelState(), placement: .fill, emptyState: empty)
        XCTAssertNil(try XCTUnwrap(self.screen).node(id: "test.empty", in: unread))
        XCTAssertNotNil(try XCTUnwrap(self.screen).node(id: id(.transcript), in: unread))
    }

    /// No override: the phone gets the sheet and the iPad the side panel, exactly as before; `resolve` never gives
    /// `.fill`.
    func testDefaultPlacementUnchanged() async throws {
        for (w, h, idiom, rail) in [(390.0, 844.0, UIUserInterfaceIdiom.phone, false), (466, 678, .phone, true),
                                    (1024, 1366, .pad, false), (1366, 1024, .pad, false), (951, 669, .phone, false)] {
            let placement = EditorChatPanelPlacement.resolve(windowSize: CGSize(width: w, height: h), idiom: idiom, hasSideRail: rail)
            XCTAssertNotEqual(placement, .fill, "\(w)×\(h)")
        }
        let host = FakeEditorHost(documentRef: ref)
        let session = await openHarnessSession(host: host)
        let phone = try await hostPanel(session, state: EditorPanelState())
        let screen = try XCTUnwrap(screen)
        XCTAssertNotNil(screen.node(id: id(.grabber), in: phone), "the phone sheet")
        XCTAssertNotNil(screen.node(id: id(.expand), in: phone))
        XCTAssertNotNil(screen.node(id: id(.close), in: phone))
        XCTAssertLessThan(try XCTUnwrap(screen.node(id: id(.panel), in: phone)).frame.height, 600, "half height")
        screen.tearDown()
        let pad = try await hostPanel(session, state: EditorPanelState(), width: 1024, height: 1366)
        let again = try XCTUnwrap(self.screen)
        let side = try XCTUnwrap(again.node(id: id(.panel), in: pad))
        // The side panel's width follows the window the panel measures (the test window's environment has none, so the
        // key window's); either way it is a column on the trailing edge, not the window.
        XCTAssertLessThan(side.frame.width, 1024 / 2, "the side panel")
        XCTAssertGreaterThan(side.frame.minX, 1024 / 2, "on the trailing edge")
        XCTAssertNotNil(again.node(id: id(.close), in: pad))
        XCTAssertNil(again.node(id: id(.grabber), in: pad))
    }

    // MARK: Latest call wins (review fix 1)

    /// Loads that wait until the test hands each one its view model.
    private var loads: [CheckedContinuation<AIChatViewModel, Never>] = []

    private func suspendedSession(host: FakeEditorHost) -> EditorChatSession {
        EditorChatSession(ref: host.documentRef, host: host, loadVM: { _ in
            await withCheckedContinuation { self.loads.append($0) }
        })
    }

    func testBackgroundDuringLoadClosesThePanelWithoutAttaching() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = suspendedSession(host: host)
        let screen = ChatScreenHost()
        try await screen.waitForScene()
        self.screen = screen
        var closed = 0
        let window = screen.host(EditorChatPanel(session: session, state: EditorPanelState(), idPrefix: Self.prefix,
                                                 sideRail: false, onClose: { closed += 1 }), settleFor: 0.5)
        let loading = await h.waitUntil(timeout: 5) { self.loads.count == 1 }
        XCTAssertTrue(loading, "the panel's open() is loading")
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        screen.settle(window, 0.3)
        XCTAssertEqual(closed, 1, "the panel learns the session closed before it ever attached")
        loads.removeFirst().resume(returning: h.vm)
        screen.settle(window, 0.3)
        XCTAssertFalse(h.vm.isEmbedded, "the cancelled load doesn't attach")
        XCTAssertFalse(session.isOpen)
        XCTAssertEqual(closed, 1)
    }

    func testCloseThenReopenDuringLoadAttachesOnce() async throws {
        let host = FakeEditorHost(documentRef: ref)
        let session = suspendedSession(host: host)
        var closedEvents = 0
        let sub = session.closed.sink { closedEvents += 1 }
        defer { sub.cancel() }
        let first = Task { await session.open() }
        _ = await h.waitUntil(timeout: 5) { self.loads.count == 1 }
        session.close()
        XCTAssertEqual(closedEvents, 1, "closing a pending open is a close")
        let second = Task { await session.open() }
        let both = await h.waitUntil(timeout: 5) { self.loads.count == 2 }
        XCTAssertTrue(both, "the reopen loads instead of being dropped")

        loads.removeFirst().resume(returning: h.vm)
        await first.value
        XCTAssertFalse(h.vm.isEmbedded, "the superseded open doesn't attach")
        XCTAssertFalse(session.isOpen)

        loads.removeFirst().resume(returning: h.vm)
        await second.value
        XCTAssertTrue(h.vm.editorHost === host, "the latest open wins")
        XCTAssertTrue(session.isOpen)
        XCTAssertEqual(closedEvents, 1)
        session.close()
        XCTAssertEqual(closedEvents, 2)
        session.close()
        XCTAssertEqual(closedEvents, 2, "close is idempotent")
    }

    // MARK: Keyboard (review fix 2)

    func testKeyboardOverlapIsMeasuredAgainstTheContainer() {
        let keyboard = CGRect(x: 0, y: 544, width: 390, height: 300)
        // A container that reaches the window bottom: the whole keyboard.
        XCTAssertEqual(EditorChatKeyboard.overlap(keyboard: keyboard, container: CGRect(x: 0, y: 0, width: 390, height: 844)), 300)
        // One that stops 100 pt above it (a bottom toolbar): only what covers it.
        XCTAssertEqual(EditorChatKeyboard.overlap(keyboard: keyboard, container: CGRect(x: 0, y: 0, width: 390, height: 744)), 200)
        // One entirely above the keyboard, or no keyboard.
        XCTAssertEqual(EditorChatKeyboard.overlap(keyboard: keyboard, container: CGRect(x: 0, y: 0, width: 390, height: 500)), 0)
        XCTAssertEqual(EditorChatKeyboard.overlap(keyboard: nil, container: CGRect(x: 0, y: 0, width: 390, height: 844)), 0)
    }
}
