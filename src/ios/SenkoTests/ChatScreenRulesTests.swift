import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Senko

/// The chat screen's pure rules (chat-core PR 8): sending, the resizable
/// composer, composer geometry, swipe to send, refocusing after a reply,
/// link routing, text merges, drops, the markdown gallery and layout.
@MainActor
final class ChatScreenRulesTests: XCTestCase {
    private func attachment(_ state: InputAttachment.LoadState) -> InputAttachment {
        InputAttachment(fileName: "a.png", cacheURL: URL(fileURLWithPath: "/tmp/a.png"), kind: .image, loadState: state)
    }

    private func rules(_ text: String = "", ready: Bool = true, processing: Bool = false, loading: Bool = false,
                       attachments: [InputAttachment] = []) -> ComposerSendRules {
        ComposerSendRules(text: text, isReady: ready, isProcessing: processing, hasLoadingAttachments: loading, attachments: attachments)
    }

    // MARK: Binding on appear

    func testDraftKeepsTheChatItsFirstSendStored() {
        XCTAssertEqual(ChatSessionBinding.stored(viewSessionId: "s1", viewModelSessionId: nil), "s1")
        XCTAssertEqual(ChatSessionBinding.stored(viewSessionId: "s1", viewModelSessionId: "s1"), "s1")
        XCTAssertNil(ChatSessionBinding.stored(viewSessionId: nil, viewModelSessionId: nil), "a fresh draft")
        // The draft view was rebuilt after its send: the view model already has the chat.
        XCTAssertEqual(ChatSessionBinding.stored(viewSessionId: nil, viewModelSessionId: "s2"), "s2")
    }

    // MARK: Sending

    func testCanSendNeedsReadinessAndContent() {
        XCTAssertFalse(rules().canSend)
        XCTAssertFalse(rules("  \n").canSend)
        XCTAssertTrue(rules("hi").canSend)
        XCTAssertFalse(rules("hi", ready: false).canSend)
        XCTAssertFalse(rules("hi", loading: true).canSend)
        XCTAssertTrue(rules(attachments: [attachment(.ready)]).canSend)
        XCTAssertFalse(rules(attachments: [attachment(.failed), attachment(.loading)]).canSend)
        // Sending ignores whether a turn runs (the button decides that).
        XCTAssertTrue(rules("hi", processing: true).canSend)
    }

    func testButtonStateAndQueueing() {
        XCTAssertEqual(rules().buttonState, .send(enabled: false))
        XCTAssertEqual(rules("hi").buttonState, .send(enabled: true))
        XCTAssertEqual(rules(processing: true).buttonState, .stop)
        XCTAssertEqual(rules("hi", processing: true).buttonState, .enqueue)
        XCTAssertEqual(rules(processing: true, attachments: [attachment(.ready)]).buttonState, .stop)
        XCTAssertTrue(rules("x", processing: true).swipeEnqueues == false)
        XCTAssertTrue(rules("x", ready: false, processing: true).swipeEnqueues)
        XCTAssertEqual(ComposerReturnAction.resolve(rules("hi", processing: true)), .enqueue)
        XCTAssertEqual(ComposerReturnAction.resolve(rules("hi")), .send)
        XCTAssertEqual(ComposerReturnAction.resolve(rules()), .nothing)
        XCTAssertTrue(rules(attachments: [attachment(.failed)]).hasMovableContent)
        XCTAssertFalse(rules(" ").hasMovableContent)
    }

    // MARK: Resizable composer

    private func policy(fraction: Double = 0, drag: CGFloat = 0, enabled: Bool = true) -> ComposerHeightPolicy {
        ComposerHeightPolicy(windowHeight: 1000, fraction: fraction, dragOffset: drag, enabled: enabled, defaultHeight: 120)
    }

    func testComposerHeight() {
        XCTAssertNil(policy().textHeight)
        XCTAssertNil(policy(fraction: 0.3, enabled: false).textHeight)
        XCTAssertEqual(policy(fraction: 0.3).textHeight, 300)
        XCTAssertEqual(policy(drag: 30).textHeight, 150)
        XCTAssertEqual(policy(drag: -30).textHeight, 120)
        XCTAssertEqual(policy(fraction: 0.3, drag: 400).textHeight, 500)
        XCTAssertEqual(policy(fraction: 0.05).currentHeight, 120)
        XCTAssertEqual(policy(fraction: 0.8).currentHeight, 500)
        XCTAssertEqual(policy(fraction: 0.3).heightAfterDrag(translation: -50), 350)
        XCTAssertEqual(policy(fraction: 0.3).toggledHeight, 500)
        XCTAssertEqual(policy(fraction: 0.4996).toggledHeight, 120)
        XCTAssertEqual(policy().fractionToStore(for: 120.4), 0)
        XCTAssertEqual(policy().fractionToStore(for: 250), 0.25, accuracy: 1e-9)
    }

    // MARK: Composer geometry

    func testOnscreenComposerFrames() {
        let window = CGRect(x: 0, y: 0, width: 390, height: 844)
        XCTAssertTrue(ComposerGeometryRules.isOnscreen(frame: CGRect(x: 0, y: 700, width: 390, height: 100), window: window))
        XCTAssertTrue(ComposerGeometryRules.isOnscreen(frame: CGRect(x: 90, y: 700, width: 390, height: 100), window: window))
        XCTAssertFalse(ComposerGeometryRules.isOnscreen(frame: CGRect(x: 390, y: 700, width: 390, height: 100), window: window))
        XCTAssertFalse(ComposerGeometryRules.isOnscreen(frame: CGRect(x: -390, y: 700, width: 390, height: 100), window: window))
        // An iPad pane inset by the sidebar is on screen.
        let pad = CGRect(x: 0, y: 0, width: 1180, height: 820)
        XCTAssertTrue(ComposerGeometryRules.isOnscreen(frame: CGRect(x: 320, y: 700, width: 860, height: 100), window: pad))
        // A zero-width frame falls back to the window's width for the slack.
        XCTAssertTrue(ComposerGeometryRules.isOnscreen(frame: CGRect(x: 97, y: 0, width: 0, height: 10), window: window))
    }

    func testReseedAndCorrection() {
        XCTAssertFalse(ComposerGeometryRules.needsReseed(seeded: false, latest: 0, committed: 100))
        XCTAssertTrue(ComposerGeometryRules.needsReseed(seeded: true, latest: 0, committed: 100))
        XCTAssertTrue(ComposerGeometryRules.needsReseed(seeded: true, latest: 101, committed: 100))
        XCTAssertFalse(ComposerGeometryRules.needsReseed(seeded: true, latest: 100.4, committed: 100))
        XCTAssertEqual(ComposerGeometryRules.correction(committed: 100, latest: 120), 120)
        XCTAssertNil(ComposerGeometryRules.correction(committed: 100, latest: 100.3))
        XCTAssertNil(ComposerGeometryRules.correction(committed: 100, latest: 0))
    }

    // MARK: Swipe to send

    private func context(selection: Bool = false, allowed: Bool = true, voice: Bool = false, text: Bool = true) -> SwipeToSend.Context {
        SwipeToSend.Context(hasSelection: selection, swipeAllowed: allowed, voiceActive: voice, hasText: text)
    }

    func testSwipeUpdates() {
        let up = CGSize(width: 2, height: -60)
        XCTAssertEqual(SwipeToSend.changed(context(selection: true), translation: up, location: .zero, progress: 0.3, anchor: -5),
                       SwipeToSend.Update(anchor: .clear))
        XCTAssertEqual(SwipeToSend.changed(context(voice: true), translation: up, location: CGPoint(x: 0, y: 5), progress: 0.3, anchor: nil),
                       SwipeToSend.Update(progress: 0))
        XCTAssertEqual(SwipeToSend.changed(context(voice: true), translation: up, location: CGPoint(x: 0, y: 5), progress: 0, anchor: nil),
                       SwipeToSend.Update())
        XCTAssertEqual(SwipeToSend.changed(context(text: false), translation: up, location: .zero, progress: 0.2, anchor: nil),
                       SwipeToSend.Update(progress: 0))
        // First movement anchors at its own translation, so nothing is pulled yet.
        XCTAssertEqual(SwipeToSend.changed(context(), translation: up, location: .zero, progress: 0, anchor: nil),
                       SwipeToSend.Update(anchor: .set(-60)))
        let pulled = SwipeToSend.changed(context(), translation: CGSize(width: 0, height: -120), location: CGPoint(x: 9, y: -3),
                                         progress: 0.1, anchor: -0)
        XCTAssertEqual(pulled.progress, 1)
        XCTAssertEqual(pulled.location, CGPoint(x: 9, y: -3))
        XCTAssertTrue(pulled.haptic)
        let past = SwipeToSend.changed(context(), translation: CGSize(width: 0, height: -110), location: .zero, progress: 0.9, anchor: 0)
        XCTAssertFalse(past.haptic)
        XCTAssertEqual(past.progress ?? 0, 110 / 120, accuracy: 1e-9)
        // Horizontal drags don't count.
        XCTAssertEqual(SwipeToSend.changed(context(), translation: CGSize(width: 80, height: -40), location: .zero, progress: 0, anchor: nil),
                       SwipeToSend.Update())
    }

    func testSwipeRelease() {
        func end(_ c: SwipeToSend.Context, _ t: CGSize, _ y: CGFloat, anchor: CGFloat? = nil, focused: Bool = false) -> SwipeToSend.Release {
            SwipeToSend.ended(c, translation: t, location: CGPoint(x: 0, y: y), anchor: anchor, inputFocused: focused, composerHeight: 100)
        }
        XCTAssertEqual(end(context(allowed: false), CGSize(width: 0, height: -200), -50), .reset)
        XCTAssertEqual(end(context(voice: true), CGSize(width: 0, height: -200), 10), .ignore)
        XCTAssertEqual(end(context(voice: true), CGSize(width: 0, height: -200), -10), .sendIfArmed)
        XCTAssertEqual(end(context(), CGSize(width: 0, height: -200), -50), .sendIfArmed)
        XCTAssertEqual(end(context(text: false), CGSize(width: 0, height: -200), -50), .focus)
        XCTAssertEqual(end(context(text: false), CGSize(width: 0, height: -200), -50, focused: true), .unfocus)
        XCTAssertEqual(end(context(text: false), CGSize(width: 0, height: 40), 140, focused: true), .unfocus)
        XCTAssertEqual(end(context(text: false), CGSize(width: 0, height: 40), 60, focused: true), .reset)
        // Measured from the hand-off anchor: no further upward pull is no swipe.
        XCTAssertEqual(end(context(), CGSize(width: 0, height: -200), -50, anchor: -200), .reset)
    }

    // MARK: Refocus after a reply

    func testReplyFocusPolicy() {
        XCTAssertTrue(ReplyFocusPolicy.isEnabled(nil))
        XCTAssertFalse(ReplyFocusPolicy.isEnabled(false))
        XCTAssertTrue(ReplyFocusPolicy.isEnabled("yes"))
        XCTAssertEqual(ReplyFocusPolicy.decide(wasRetry: true, hardwareKeyboard: true), .none)
        XCTAssertEqual(ReplyFocusPolicy.decide(wasRetry: false, hardwareKeyboard: true), .focusNow)
        XCTAssertEqual(ReplyFocusPolicy.decide(wasRetry: false, hardwareKeyboard: false), .checkLater)
        XCTAssertTrue(ReplyFocusPolicy.shouldFocusLater(overlay: false, visible: true, processing: false, queueEmpty: true,
                                                        retryStarted: false, lastAssistantLength: 599))
        XCTAssertFalse(ReplyFocusPolicy.shouldFocusLater(overlay: false, visible: true, processing: false, queueEmpty: true,
                                                         retryStarted: false, lastAssistantLength: 600))
        XCTAssertFalse(ReplyFocusPolicy.shouldFocusLater(overlay: true, visible: true, processing: false, queueEmpty: true,
                                                         retryStarted: false, lastAssistantLength: 1))
        XCTAssertFalse(ReplyFocusPolicy.shouldFocusLater(overlay: false, visible: true, processing: false, queueEmpty: false,
                                                         retryStarted: false, lastAssistantLength: 1))
        let reply = ChatMessage(role: .assistant, content: "ignored",
                                blocks: [AssistantBlock(kind: .text, content: "abc"), AssistantBlock(kind: .thinking, content: "de")])
        XCTAssertEqual(ReplyFocusPolicy.lastAssistantLength([ChatMessage(role: .user, content: "q"), reply]), 5)
        XCTAssertEqual(ReplyFocusPolicy.lastAssistantLength([reply, ChatMessage(role: .user, content: "q")]), 0)
        XCTAssertEqual(ReplyFocusPolicy.lastAssistantLength([]), 0)
    }

    // MARK: Links

    func testLinkRoutes() {
        func route(_ s: String) -> ChatLinkRoute { ChatLinkRoute.classify(URL(string: s)!) }
        XCTAssertEqual(route("https://example.com"), .web)
        XCTAssertEqual(route("HTTP://example.com"), .web)
        XCTAssertEqual(route("mailto:a@b.c"), .system)
        XCTAssertEqual(route("SENKO://settings/logs"), .system)
        XCTAssertEqual(route("senko://open_terminal?init_command=ls%20-la"), .terminal(command: "ls -la"))
        XCTAssertEqual(route("senko://open_terminal"), .terminal(command: nil))
        XCTAssertEqual(route("senko://views/alarm"), .alarms)
        XCTAssertEqual(route("senko://views/other"), .resource)
        XCTAssertEqual(route("senko://settings/soul"), .settings)
        XCTAssertEqual(route("senko://session/abc/file.png"), .resource)
        XCTAssertEqual(ChatLinkRoute.missingName(URL(string: "senko://s/a/My%20File.pdf")!), "My File.pdf")
        XCTAssertEqual(ChatLinkRoute.missingName(URL(string: "senko://")!), "senko://")
    }

    /// A chat file's link tapped in a transcript row reaches the chat screen's router; the system only gets a link
    /// that router leaves, or any link before a screen has shown the chat.
    func testRowLinksReachTheChatScreen() async throws {
        var opened: [URL] = []
        let savedOpen = ChatLinkEntry.systemOpen
        ChatLinkEntry.systemOpen = { opened.append($0) }
        defer { ChatLinkEntry.systemOpen = savedOpen }
        let file = try XCTUnwrap(URL(string: "senko://workspace/video.mp4"))
        let mail = try XCTUnwrap(URL(string: "mailto:a@b.c"))
        let vm = AIChatViewModel()
        func tap(_ url: URL) async {
            // Taken at once; delivered once the chat's kind is known.
            _ = ChatLinkEntry.rowAction(vm).handle(url)
            await ChatLinkEntry.lastDecision?.value
        }

        var routed: [URL] = []
        vm.screenLinkRouter = { url in
            routed.append(url)
            return url.scheme == "senko"
        }
        await tap(file)
        XCTAssertEqual(routed, [file])
        XCTAssertTrue(opened.isEmpty, "the chat took its file: \(opened)")
        await tap(mail)
        XCTAssertEqual(routed, [file, mail])
        XCTAssertEqual(opened, [mail], "left by the chat: the system opens it")

        vm.screenLinkRouter = nil
        await tap(file)
        XCTAssertEqual(routed, [file, mail])
        XCTAssertEqual(opened, [mail, file], "no screen has shown the chat: the system, as before")
    }

    func testFilePreviewKinds() {
        XCTAssertEqual(ChatFilePreview.forExtension("PNG"), .image)
        XCTAssertEqual(ChatFilePreview.forExtension("mp4"), .video)
        XCTAssertEqual(ChatFilePreview.forExtension("mp3"), .audio)
        XCTAssertEqual(ChatFilePreview.forExtension("md"), .markdown)
        XCTAssertEqual(ChatFilePreview.forExtension("html"), .html)
        XCTAssertEqual(ChatFilePreview.forExtension("zzz"), .share)
        for ext in senkoTextExtensions where !senkoImageExtensions.contains(ext) && !senkoVideoExtensions.contains(ext)
            && !senkoAudioExtensions.contains(ext) && !senkoMarkdownExtensions.contains(ext) {
            XCTAssertEqual(ChatFilePreview.forExtension(ext), .text, ext)
        }
    }

    // MARK: Text merges

    func testTextMerges() {
        XCTAssertEqual(ComposerTextMerge.sharedAppends("https://a.b", inputEmpty: true), ["https://a.b "])
        XCTAssertEqual(ComposerTextMerge.sharedAppends("note", inputEmpty: false), ["\n", "note"])
        XCTAssertEqual(ComposerTextMerge.applying(ComposerTextMerge.sharedAppends("http://x", inputEmpty: false), to: "draft"),
                       "draft\nhttp://x ")
        XCTAssertEqual(ComposerTextMerge.transferAppends("", inputEmpty: false), [])
        XCTAssertEqual(ComposerTextMerge.transferAppends("moved", inputEmpty: false), ["\n", "moved"])
        XCTAssertEqual(ComposerTextMerge.restoringUnclaimed("moved", inputEmpty: true), .replace("moved"))
        XCTAssertEqual(ComposerTextMerge.restoringUnclaimed("", inputEmpty: true), .replace(""))
        XCTAssertEqual(ComposerTextMerge.restoringUnclaimed("", inputEmpty: false), .none)
        XCTAssertEqual(ComposerTextMerge.restoringUnclaimed("m", inputEmpty: false), .append("\nm"))
        XCTAssertEqual(ComposerTextMerge.appendingPrompt("ask", to: "  \n"), "ask")
        XCTAssertEqual(ComposerTextMerge.appendingPrompt("ask", to: " draft "), "draft\n\nask")
    }

    // MARK: Drops

    func testDropRules() {
        XCTAssertTrue(ChatDropRules.isFile(typeIdentifiers: ["public.png"], suggestedName: nil))
        XCTAssertTrue(ChatDropRules.isFile(typeIdentifiers: ["public.file-url"], suggestedName: nil))
        XCTAssertFalse(ChatDropRules.isFile(typeIdentifiers: ["public.plain-text"], suggestedName: nil))
        XCTAssertFalse(ChatDropRules.isFile(typeIdentifiers: ["public.plain-text"], suggestedName: "notes"))
        XCTAssertTrue(ChatDropRules.isFile(typeIdentifiers: ["public.plain-text"], suggestedName: "notes.txt"))
        XCTAssertTrue(ChatDropRules.isFile(typeIdentifiers: ["com.adobe.pdf"], suggestedName: nil))
        XCTAssertFalse(ChatDropRules.isFile(typeIdentifiers: ["not.a.type"], suggestedName: nil))
        XCTAssertEqual(ChatDropRules.dataType(["public.plain-text", "com.adobe.pdf"]), "public.plain-text")
        XCTAssertNil(ChatDropRules.dataType(["not.a.type"]))
    }

    /// Fixed after the rewrite (known bug 9 of chat-screens-holes.md): a drop reports success only when one of
    /// its items has a way in; plain text alone has none.
    func testDropHandlerPerItem() {
        let text = NSItemProvider(item: "Made-up words" as NSString, typeIdentifier: UTType.plainText.identifier)
        XCTAssertNil(ChatDropRules.handler(for: text), "plain text is not a file")
        let picture = NSItemProvider(object: UIImage(systemName: "star")!)
        XCTAssertEqual(ChatDropRules.handler(for: picture), .image)
        let pdf = NSItemProvider(item: Data("%PDF-1.4".utf8) as NSData, typeIdentifier: UTType.pdf.identifier)
        XCTAssertEqual(ChatDropRules.handler(for: pdf), .fileRepresentation(UTType.pdf.identifier))
        let file = NSItemProvider(item: URL(fileURLWithPath: "/made/up/file.txt") as NSURL, typeIdentifier: UTType.fileURL.identifier)
        XCTAssertEqual(ChatDropRules.handler(for: file), .fileURL)
    }

    // MARK: Gallery

    func testMarkdownGalleryIndex() {
        let a = ChatMessage(role: .assistant, content: "", blocks: [
            AssistantBlock(kind: .text, content: "![one](senko://s/1.png) and ![](https://x.io/pics/two.jpg) ![v](clip.mp4)"),
            AssistantBlock(kind: .shellTool(command: "x"), content: "![no](tool.png)", toolStatus: .success),
        ])
        let user = ChatMessage(role: .user, content: "![user](u.png)")
        let b = ChatMessage(role: .assistant, content: "", blocks: [AssistantBlock(kind: .text, content: "![one again](senko://s/1.png)")])
        let refs = MarkdownGalleryIndex.references(in: [a, user, b])
        XCTAssertEqual(refs.map(\.title), ["one", "two.jpg", "one again"])
        XCTAssertEqual(MarkdownGalleryIndex.startIndex(refs, messageId: b.id, source: "senko://s/1.png"), 2)
        XCTAssertEqual(MarkdownGalleryIndex.startIndex(refs, messageId: UUID(), source: "senko://s/1.png"), 0)
        XCTAssertEqual(MarkdownGalleryIndex.startIndex(refs, messageId: UUID(), source: "missing"), 0)
    }

    // MARK: Layout

    func testLayoutAndToolSteps() {
        XCTAssertEqual(ChatLayoutRules.maxContentWidth(regular: true), 900)
        XCTAssertNil(ChatLayoutRules.maxContentWidth(regular: false))
        XCTAssertFalse(ChatLayoutRules.canDockComputer(expanded: true, width: 779))
        XCTAssertTrue(ChatLayoutRules.canDockComputer(expanded: true, width: 780))
        XCTAssertFalse(ChatLayoutRules.canDockComputer(expanded: false, width: 2000))
        XCTAssertEqual(ChatLayoutRules.dockedComputerWidth(1000), 440)
        XCTAssertEqual(ChatLayoutRules.dockedComputerWidth(2000), 520)
        XCTAssertEqual(ChatLayoutRules.titleWidthCap(windowWidth: 200), 120)
        XCTAssertEqual(ChatLayoutRules.titleWidthCap(windowWidth: 390), 250)
        XCTAssertEqual(ChatLayoutRules.floatingButtonsInset(composerHeight: 100, toolBarShown: true), 180)
        XCTAssertEqual(ChatLayoutRules.fieldTopPadding(hasAttachments: false, loadingVideos: 0), 16)
        XCTAssertEqual(ChatLayoutRules.fieldTopPadding(hasAttachments: false, loadingVideos: 1), 11)
        let tool = AssistantBlock(kind: .shellTool(command: "x"), content: "", toolStatus: .running)
        let compacted = ChatMessage(role: .assistant, content: "", blocks: [AssistantBlock(kind: .shellTool(command: "y"), content: "", toolStatus: .success)])
        compacted.isCompactedHistory = true
        let live = ChatMessage(role: .assistant, content: "", blocks: [AssistantBlock(kind: .text, content: "t"), tool])
        XCTAssertEqual(ChatToolSteps.blocks(in: [compacted, live]).map(\.id), [tool.id])
        XCTAssertTrue(ChatToolSteps.showsFloatingBar(processing: true, takeover: false, messages: [live]))
        XCTAssertFalse(ChatToolSteps.showsFloatingBar(processing: false, takeover: false, messages: [live]))
        XCTAssertFalse(ChatToolSteps.showsFloatingBar(processing: true, takeover: false, messages: [compacted]))
        XCTAssertTrue(SessionEntryLoading.isShown(hasSessionId: true, messagesEmpty: true, hasCompletedInitialLoad: false, isLoadingSession: false))
        XCTAssertFalse(SessionEntryLoading.isShown(hasSessionId: true, messagesEmpty: false, hasCompletedInitialLoad: false, isLoadingSession: true))
        XCTAssertTrue(SessionEntryLoading.isShown(hasSessionId: false, messagesEmpty: true, hasCompletedInitialLoad: true, isLoadingSession: true))
        XCTAssertFalse(SessionEntryLoading.isShown(hasSessionId: false, messagesEmpty: true, hasCompletedInitialLoad: false, isLoadingSession: false))
    }

    func testFastModeEligibility() {
        XCTAssertTrue(FastModeEligibility.supports(providerType: .openAIResponses, credentialType: .apiKey, customBaseURL: "https://relay", modelId: "GPT-5.5"))
        XCTAssertFalse(FastModeEligibility.supports(providerType: .openAIResponses, credentialType: .apiKey, customBaseURL: nil, modelId: "o3"))
        XCTAssertTrue(FastModeEligibility.supports(providerType: .openAI, credentialType: .oauth, customBaseURL: "", modelId: "gpt-5.4"))
        XCTAssertFalse(FastModeEligibility.supports(providerType: .openAI, credentialType: .oauth, customBaseURL: "https://x", modelId: "gpt-5.4"))
        XCTAssertFalse(FastModeEligibility.supports(providerType: .openAI, credentialType: .apiKey, customBaseURL: nil, modelId: "gpt-5.4"))
    }

    func testTitleIsTheChatsOwnOrSenko() {
        XCTAssertEqual(ChatLayoutRules.titleText(sessionTitle: " Trip to Oaxaca ", locked: false), "Trip to Oaxaca")
        XCTAssertEqual(ChatLayoutRules.titleText(sessionTitle: nil, locked: false), "Senko")
        XCTAssertEqual(ChatLayoutRules.titleText(sessionTitle: "  ", locked: false), "Senko")
        XCTAssertEqual(ChatLayoutRules.titleText(sessionTitle: "Trip to Oaxaca", locked: true), "Senko")
    }

    func testShortLastWordStaysWithTheOneBefore() {
        XCTAssertEqual(ChatLayoutRules.keepingLastWordTogether("add a file with +."), "add a file with\u{00A0}+.")
        XCTAssertEqual(ChatLayoutRules.keepingLastWordTogether("add a photo or file"), "add a photo or file")
        XCTAssertEqual(ChatLayoutRules.keepingLastWordTogether("Senko"), "Senko")
    }

    func testEmptyHintTakesTheLargestShapeThatFits() {
        func fitting(_ room: CGFloat) -> ChatEmptyHintShape? {
            ChatEmptyHintShape.fitting(room: room, mark: 32, title: 28, line: 44, spacing: 10)
        }
        XCTAssertEqual(fitting(400), .full)
        XCTAssertEqual(fitting(124), .full)
        // The keyboard leaves a smaller shape rather than nothing.
        XCTAssertEqual(fitting(123), .markAndTitle)
        XCTAssertEqual(fitting(70), .markAndTitle)
        XCTAssertEqual(fitting(69), .title)
        XCTAssertEqual(fitting(28), .title)
        XCTAssertNil(fitting(27))
    }

    func testEmptyHintWaitsForItsTextToBeMeasured() {
        XCTAssertNil(ChatEmptyHintShape.fitting(room: 400, mark: 32, title: 0, line: 0, spacing: 10))
        XCTAssertEqual(ChatEmptyHintShape.fitting(room: 400, mark: 32, title: 28, line: 0, spacing: 10), .markAndTitle)
    }
}
