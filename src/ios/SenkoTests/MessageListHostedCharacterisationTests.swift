import UIKit
import XCTest
@testable import Senko

/// The real chat transcript (`CollectionViewMessageListV3`) hosted in a window
/// and driven through scripted message sequences. After every step the
/// transcript records contentOffset.y, content height, max offset, bottom
/// inset, the visible index paths, the scroll mode and the bottom flags, plus
/// the item list and streaming spans at key points. Recorded on the code
/// before the chat-core PR 7 rewrite; geometry compares within ±0.5pt.
@MainActor
final class MessageListHostedCharacterisationTests: XCTestCase {
    private var host: MLListHost!

    override func setUp() async throws {
        host = MLListHost()
        try await host.start()
    }

    override func tearDown() async throws {
        host.vm.isProcessing = false
        host.settle(0.1)
        host.stop()
        host = nil
    }

    // MARK: Helpers

    private var out = ""

    private func step(_ label: String, wait: TimeInterval = 0.5) {
        host.settle(wait)
        host.quiesce()
        out += host.snap(label)
    }

    /// The first text into a fresh empty block sometimes is not laid out until
    /// the next content change (old and new code alike; see the inventory), so
    /// that step records flags only.
    private func firstFillStep(_ label: String) {
        host.settle(1.2)
        host.quiesce()
        out += host.flags(label)
    }

    private func items(_ label: String) {
        out += host.state(label)
    }

    /// An up jump while the list follows the bottom: the animated scroll and
    /// the bottom pin take turns frame by frame, so the list comes to rest
    /// anywhere from the bottom itself to a few points above it. It keeps
    /// following and stays near the bottom either way; whether it rests
    /// exactly on the bottom is down to frame timing and is not recorded.
    private func followingJumpStep(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        host.settle(0.7)
        host.quiesce()
        let mode = host.coordinator.scrollMode == .autoScrolling ? "auto" : "browse"
        out += "\(label): mode=\(mode) nearBottom=\(host.vm.isNearBottom)\n"
        XCTAssertLessThan(host.maxOffset - host.cv.contentOffset.y, MessageListScrollPolicy.nearBottomThreshold,
                          "\(label): the jump left the list near the bottom", file: file, line: line)
    }

    private func grow(_ block: AssistantBlock, in message: ChatMessage, by text: String) {
        let wasEmpty = block.content.isEmpty
        block.content += text
        message.objectWillChange.send()
        if wasEmpty { host.vm.blockContentFilledSignal.send((messageId: message.id, blockId: block.id)) }
    }

    private func drag(to y: CGFloat) {
        let coord = host.coordinator, cv = host.cv
        coord.scrollViewWillBeginDragging(cv)
        cv.contentOffset.y = y
        coord.scrollViewDidScroll(cv)
        coord.scrollViewDidEndDragging(cv, willDecelerate: false)
    }

    private func finishStream(_ reply: ChatMessage) {
        host.vm.isProcessing = false
        for b in reply.blocks where b.kind == .text { host.vm.cacheAttributedString(for: b) }
        reply.objectWillChange.send()
    }

    // MARK: Environment

    /// Rows are hosted through `UIHostingConfiguration`, which inherits no
    /// SwiftUI environment, so the owning chat's id must be injected per row.
    /// The harness root sets no `\.chatSessionId`; an inline image only ends up
    /// owned by this chat if the hosted row itself supplied the id.
    func testHostedRowsCarryTheOwningChatSessionId() throws {
        // The finished text is rendered up front with no owner (a cached string
        // built before the id is known, or by a fresh renderer); only the hosted
        // row's own environment can stamp the image with this chat when the row
        // first renders. `load` would re-render with the id, so load by hand.
        host.vm.sessionId = nil
        let reply = MLFixture.assistant([MLFixture.text("Here is a picture.\n\n![chart](chart-test.png)\n\nDone.")])
        let messages = [MLFixture.user("Show me"), reply]
        host.names.register(messages)
        for b in reply.blocks where b.kind == .text { host.vm.cacheAttributedString(for: b) }
        host.vm.sessionId = "window-a-chat"
        host.vm.isLoadingSession = true
        host.vm.messages = messages
        host.settle(0.1)
        host.vm.isLoadingSession = false
        host.settle(0.8)
        host.quiesce()

        func attachments(in v: UIView) -> [ImageAttachment] {
            var found: [ImageAttachment] = []
            if let tv = v as? SelectableMarkdownTextView {
                let storage = tv.textStorage
                storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                    if let a = value as? ImageAttachment { found.append(a) }
                }
            }
            for s in v.subviews { found += attachments(in: s) }
            return found
        }
        let images = attachments(in: host.window)
        XCTAssertFalse(images.isEmpty, "the transcript should render the inline image")
        for image in images {
            XCTAssertEqual(image.sessionId, "window-a-chat", "inline media must belong to the hosting chat, not the active one")
        }
    }

    // MARK: Scenarios

    func testLongSessionLoadLandsAtBottom() {
        host.load(MLFixture.conversation(turns: 30), warm: false)
        items("loaded")
        // Which rows measured during the load is timing-dependent; the flags are not.
        out += host.flags("loaded")
        host.warm()
        out += host.snap("warmed")
        out += "top=\(host.topVisibleItem)\nids: \(host.visibleIdentifiers)\n"
        step("settled", wait: 0.6)
        MLGolden.checkHosted("hostedLoad", out, MLGoldens.hostedLoad, host: host)
    }

    func testStreamingPinnedThenToolsThenDone() {
        host.load(MLFixture.conversation(turns: 4))
        out += host.snap("loaded")
        host.vm.isProcessing = true
        host.append(MLFixture.user("Next question, please answer at length."))
        let reply = MLFixture.assistant([])
        host.append(reply)
        step("awaiting")
        items("awaiting")
        let text = MLFixture.text("")
        reply.blocks.append(text)
        host.names.register([reply])
        step("empty-text")
        for i in 0..<6 {
            grow(text, in: reply, by: "Step \(i). " + MLFixture.paragraph + "\n\n")
            if i == 0 { firstFillStep("grow\(i)") } else { step("grow\(i)", wait: 1.2) }
        }
        let tool = MLFixture.shell("make build", .running)
        reply.blocks.append(tool)
        host.names.register([reply])
        step("tool-inserted")
        items("tool-inserted")
        tool.toolStatus = .success
        let second = MLFixture.shell("make test", .running)
        reply.blocks.append(second)
        host.names.register([reply])
        step("second-tool")
        second.toolStatus = .success
        let more = MLFixture.text("")
        reply.blocks.append(more)
        host.names.register([reply])
        step("after-tools-text")
        for i in 0..<3 {
            grow(more, in: reply, by: "After tool \(i). " + MLFixture.paragraph)
            if i == 0 { firstFillStep("after-grow\(i)") } else { step("after-grow\(i)", wait: 1.2) }
        }
        finishStream(reply)
        step("done", wait: 0.6)
        items("done")
        out += "ids: \(host.visibleIdentifiers)\n"
        MLGolden.checkHosted("hostedStreaming", out, MLGoldens.hostedStreaming, host: host)
    }

    func testStreamingWhileScrolledUpDoesNotMoveOffset() {
        host.load(MLFixture.conversation(turns: 6))
        host.vm.isProcessing = true
        host.append(MLFixture.user("Stream something long"))
        let text = MLFixture.text("")
        let reply = MLFixture.assistant([text])
        host.append(reply)
        step("reply-added")
        grow(text, in: reply, by: MLFixture.paragraph)
        firstFillStep("first-text")
        // The next change always lands both chunks.
        grow(text, in: reply, by: " " + MLFixture.paragraph)
        step("second-text", wait: 1.2)
        drag(to: 300)
        step("browsing")
        out += "suspended=\(host.vm.streamingUIUpdatesSuspended)\n"
        for i in 0..<4 {
            grow(text, in: reply, by: "\n\nMore \(i). " + MLFixture.paragraph)
            step("browse-grow\(i)", wait: 1.2)
        }
        let tool = MLFixture.shell("ls", .running)
        reply.blocks.append(tool)
        host.names.register([reply])
        step("browse-tool", wait: 0.5)
        // In any environment: growth and a new row never move a browsing reader.
        let browsingOffset = host.offsets["browsing"] ?? .nan
        for label in ["browse-grow0", "browse-grow1", "browse-grow2", "browse-grow3", "browse-tool"] {
            XCTAssertEqual(host.offsets[label] ?? .nan, browsingOffset, accuracy: 0.5, "\(label): offset held")
        }
        items("browse-tool")
        drag(to: host.maxOffset)
        step("back-at-bottom")
        drag(to: host.maxOffset - 10)
        step("nudged-up")
        host.vm.forceScrollToBottom.send()
        step("force-bottom", wait: 0.8)
        MLGolden.checkHosted("hostedBrowse", out, MLGoldens.hostedBrowse, host: host)
    }

    func testJumpButtonsWalkUserTurns() {
        host.load(MLFixture.conversation(turns: 6), warm: false)
        let vm = host.vm
        out += host.flags("loaded")
        // Inside the post-load clamp window, still following the bottom: the
        // jump is pulled back (see `followingJumpStep`).
        vm.forceScrollToTop.send()
        followingJumpStep("clamped-up")
        host.warm()
        out += host.snap("warmed")
        // Still auto-scrolling with every row measured: pulled back the same way.
        vm.forceScrollToTop.send()
        followingJumpStep("auto-up")
        // Once browsing, the walk works.
        drag(to: host.maxOffset - 300)
        step("browsing")
        for tap in 0..<7 {
            vm.forceScrollToTop.send()
            step("up\(tap)", wait: 0.7)
            out += "  top=\(host.topVisibleItem) atFirstTurn=\(vm.isAtFirstTurn)\n"
        }
        vm.forceScrollToBottom.send()
        step("down", wait: 0.8)
        vm.forceScrollToTop.send()
        followingJumpStep("up-after-down")
        MLGolden.checkHosted("hostedJumps", out, MLGoldens.hostedJumps, host: host)
    }

    func testOlderPagePrependWhileBrowsing() {
        let recent = MLFixture.conversation(turns: 5)
        host.load(recent)
        drag(to: 400)
        step("browsing")
        let anchor = MessageListItem.wholeMessage(recent[2].id)
        let screenBefore = host.screenY(of: anchor) ?? .nan
        let contentBefore = host.cv.contentSize.height
        out += "anchor screenY=\(host.screenY(of: anchor).map(MLGolden.f) ?? "nil") top=\(host.topVisibleItem)\n"
        let older = MLFixture.conversation(turns: 3, paragraphs: 2)
        host.names.register(older)
        for m in older where m.role == .assistant {
            for b in m.blocks { host.vm.cacheAttributedString(for: b) }
        }
        host.vm.messages = older + recent
        step("prepended", wait: 0.8)
        out += "anchor screenY=\(host.screenY(of: anchor).map(MLGolden.f) ?? "nil") top=\(host.topVisibleItem)\n"
        // In any environment (pinned old behaviour): no anchoring on prepend —
        // the anchor row is pushed down by most of the inserted height.
        let added = host.cv.contentSize.height - contentBefore
        let moved = (host.screenY(of: anchor) ?? .nan) - screenBefore
        XCTAssertGreaterThan(added, 300, "older rows were inserted")
        XCTAssertGreaterThan(moved, added * 0.5, "the reader is not kept in place on prepend")
        items("prepended")
        MLGolden.checkHosted("hostedPrepend", out, MLGoldens.hostedPrepend, host: host)
    }

    func testWidthChanges() {
        host.load(MLFixture.conversation(turns: 6))
        out += host.snap("narrow")
        host.window.frame.size.width = 700
        step("wide", wait: 1.0)
        host.window.frame.size.width = 390
        step("narrow-again", wait: 1.0)
        drag(to: 500)
        step("browsing")
        host.window.frame.size.width = 600
        step("browsing-wide", wait: 1.0)
        // Re-measuring at a new width lands on 1/3pt steps that vary run to run
        // (old vs old differs by 0.3pt), hence the wider tolerance.
        MLGolden.checkHosted("hostedWidth", out, MLGoldens.hostedWidth, host: host, tolerance: 1.0)
    }

    func testDynamicTypeChange() {
        let fonts = FontSettings.shared
        let saved = fonts.messageBaseScale
        defer { fonts.messageBaseScale = saved; host.settle(0.3) }
        host.load(MLFixture.conversation(turns: 5))
        out += host.snap("default")
        fonts.messageBaseScale = .large
        step("large", wait: 1.0)
        drag(to: 200)
        step("browsing")
        fonts.messageBaseScale = saved
        step("restored", wait: 1.0)
        MLGolden.checkHosted("hostedDynamicType", out, MLGoldens.hostedDynamicType, host: host)
    }

    func testFootersAndFilteredMessages() {
        let vm = host.vm
        let u0 = MLFixture.user("first")
        let errored = MLFixture.assistant([MLFixture.text("partial")])
        errored.error = "Network error"
        let u1 = MLFixture.user("second")
        let retried = MLFixture.assistant([MLFixture.text("retried reply")])
        retried.streamInterruptCount = 2
        let u2 = MLFixture.user("third")
        let plain = MLFixture.assistant([MLFixture.text("plain reply")])
        let divider = ChatMessage(role: .compactDivider, content: "")
        let info = ChatMessage(role: .systemInfo, content: "Model switched")
        let bridge = ChatMessage(role: .assistant, content: "",
                                 blocks: [MLFixture.text(RawMessage.internalBridgeTexts.first ?? "")])
        let tail = MLFixture.user("unanswered")
        let msgs = [u0, errored, u1, retried, u2, plain, divider, info, bridge, tail]
        host.load(msgs)
        items("idle")
        out += host.snap("idle")
        vm.canResume = true
        vm.messages = msgs
        step("canResume")
        items("canResume")
        vm.canResume = false
        vm.messages = msgs
        step("resumed")
        items("resumed")
        NotificationCenter.default.post(name: .messageListNeedsResnapshot, object: nil)
        step("resnapshot")
        let empty = MLFixture.assistant([])
        vm.isProcessing = true
        host.append(empty)
        step("processing")
        items("processing")
        MLGolden.checkHosted("hostedFooters", out, MLGoldens.hostedFooters, host: host)
    }

    func testShortTranscriptInsetsAndGrowth() {
        let vm = host.vm
        host.load([MLFixture.user("hi"), MLFixture.assistant([MLFixture.text("Hello there.")])])
        out += host.snap("short")
        vm.isProcessing = true
        host.append(MLFixture.user("Tell me more"))
        let text = MLFixture.text("")
        let reply = MLFixture.assistant([text])
        host.append(reply)
        step("reply-added")
        for i in 0..<6 {
            grow(text, in: reply, by: MLFixture.paragraph + "\n\n")
            if i == 0 { firstFillStep("grow\(i)") } else { step("grow\(i)", wait: 1.2) }
        }
        finishStream(reply)
        step("done", wait: 0.5)
        vm.messages = Array(vm.messages.prefix(2))
        step("shrunk", wait: 0.5)
        items("shrunk")
        MLGolden.checkHosted("hostedShort", out, MLGoldens.hostedShort, host: host)
    }

    func testComposerAndFocusChanges() {
        host.load(MLFixture.conversation(turns: 5))
        out += host.snap("loaded")
        host.params.inputBarHeight = 128
        step("composer-taller")
        host.params.inputBarHeight = 50
        step("composer-back")
        host.params.inputFocused = true
        step("focused", wait: 0.6)
        host.params.inputFocused = false
        step("unfocused", wait: 0.6)
        drag(to: 100)
        step("browsing")
        host.params.inputBarHeight = 128
        step("browsing-composer-taller")
        host.params.inputBarHeight = 50
        step("browsing-composer-back")
        for label in ["browsing-composer-taller", "browsing-composer-back"] {
            XCTAssertEqual(host.offsets[label] ?? .nan, host.offsets["browsing"] ?? .nan, accuracy: 0.5,
                           "\(label): a composer resize does not move a browsing reader")
        }
        MLGolden.checkHosted("hostedComposer", out, MLGoldens.hostedComposer, host: host)
    }

    func testNotificationsAndSignalsKeepPin() {
        let vm = host.vm
        host.load(MLFixture.conversation(turns: 4))
        let msgs = vm.messages
        out += host.snap("loaded")
        let lastReply = msgs.last!
        NotificationCenter.default.post(name: .thinkingBlockToggled, object: lastReply.blocks[0].id)
        step("thinking-toggled")
        NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: "https://example.com/a.png")
        NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: "https://example.com/b.png")
        step("attachment-size")
        NotificationCenter.default.post(name: .senkoUserAttachmentsMounted, object: msgs[msgs.count - 2].id)
        step("attachments-mounted")
        NotificationCenter.default.post(name: .fontSettingsMessageBaseChanged, object: nil)
        step("font-changed", wait: 0.6)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        lastReply.blocks[0].content += " Appended while away."
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        step("foreground")
        // In-place block removal followed by the retry reload signal.
        lastReply.blocks.append(MLFixture.shell("echo", .success))
        vm.retrySnapshotReloadSignal.send()
        step("retry-reload-grow")
        items("retry-reload-grow")
        lastReply.blocks.removeLast()
        vm.retrySnapshotReloadSignal.send()
        step("retry-reload-cut")
        items("retry-reload-cut")
        vm.isCompacting = true
        host.settle(0.1)
        vm.isCompacting = false
        step("compact-ended")
        host.coordinator.scrollViewDidScrollToTop(host.cv)
        step("scrolled-to-top-callback")
        MLGolden.checkHosted("hostedSignals", out, MLGoldens.hostedSignals, host: host)
    }

    func testSuspendedSnapshotFlushesOnResume() {
        let vm = host.vm
        host.load(MLFixture.conversation(turns: 3))
        vm.isProcessing = true
        let reply = MLFixture.assistant([MLFixture.text("start")])
        host.append(reply)
        step("streaming")
        vm.setStreamingUIUpdatesSuspended(true)
        for i in 0..<3 {
            reply.blocks.append(MLFixture.shell("cmd\(i)", .success))
            host.names.register([reply])
            host.settle(0.2)
        }
        items("suspended")
        vm.setStreamingUIUpdatesSuspended(false)
        step("resumed")
        items("resumed")
        vm.setStreamingUIUpdatesSuspended(true)
        reply.blocks.append(MLFixture.text("tail"))
        host.names.register([reply])
        host.settle(0.2)
        vm.isProcessing = false
        reply.objectWillChange.send()
        host.settle(0.3)
        items("ended-while-suspended")
        vm.setStreamingUIUpdatesSuspended(false)
        step("resumed-after-end")
        items("resumed-after-end")
        MLGolden.checkHosted("hostedSuspend", out, MLGoldens.hostedSuspend, host: host)
    }
}
