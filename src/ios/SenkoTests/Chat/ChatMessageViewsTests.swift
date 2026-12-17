import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Message rows, assistant blocks and their notifications (chat spec §D.3 to
/// §D.7, gaps D.18 21 to 25 and 28, delta bugs 1 to 5, 7, 8). Black-box:
/// hosted views through the accessibility tree and real menus, or pure rules.
@MainActor
final class ChatMessageViewsTests: XCTestCase {
    private var host: ChatScreenHost!
    private var savedPasteboard: [[String: Any]] = []
    private var savedAutoExpand: Any?
    private var sessions: [String] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var windowContexts: [SenkoWindowContext] = []

    private static let autoExpandKey = "chat.autoExpandThinking"

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        savedPasteboard = UIPasteboard.general.items
        savedAutoExpand = UserDefaults.standard.object(forKey: Self.autoExpandKey)
        UserDefaults.standard.removeObject(forKey: Self.autoExpandKey)
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        UIPasteboard.general.items = savedPasteboard
        UserDefaults.standard.set(savedAutoExpand, forKey: Self.autoExpandKey)
        for id in sessions { ViewModelCache.shared.remove(sessionId: id) }
        subscriptions.removeAll()
        windowContexts.removeAll()
    }

    // MARK: Helpers

    private func labels(_ window: UIWindow) -> [String] {
        host.nodes(in: window).map(\.label).filter { !$0.isEmpty }
    }

    private func buttons(_ window: UIWindow) -> [ChatScreenHost.Node] {
        host.nodes(in: window).filter { $0.traits.contains(.button) }
    }

    private func attachment(_ name: String = "a.pdf") -> InputAttachment {
        InputAttachment(fileName: name, cacheURL: URL(fileURLWithPath: "/dev/null"), kind: .document)
    }

    /// The first context menu found under `window`.
    private func menu(in window: UIWindow) throws -> UIMenu {
        func interactions(_ view: UIView) -> [(UIView, UIContextMenuInteraction)] {
            view.interactions.compactMap { ($0 as? UIContextMenuInteraction).map { (view, $0) } }
                + view.subviews.flatMap(interactions)
        }
        let targets = host.nodes(in: window).map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
        for (view, interaction) in interactions(window) {
            let points = targets.map { view.convert($0, from: nil) } + [CGPoint(x: view.bounds.midX, y: view.bounds.midY)]
            guard let config = points.lazy.compactMap({
                interaction.delegate?.contextMenuInteraction(interaction, configurationForMenuAtLocation: $0)
            }).first, let raw = config.value(forKey: "actionProvider") as AnyObject? else { continue }
            typealias Provider = @convention(block) (NSArray) -> UIMenu?
            if let menu = unsafeBitCast(raw, to: Provider.self)([]) { return menu }
        }
        throw XCTSkip("no context menu could be driven in this host")
    }

    private func actions(_ element: UIMenuElement) -> [UIAction] {
        if let action = element as? UIAction { return [action] }
        return (element as? UIMenu)?.children.flatMap(actions) ?? []
    }

    private func titles(_ menu: UIMenu) -> [String] { actions(menu).map(\.title) }

    private func run(_ title: String, in menu: UIMenu) throws {
        let action = try XCTUnwrap(actions(menu).first { $0.title == title }, "\(titles(menu))")
        action.perform(NSSelectorFromString("performWithSender:target:"), with: nil, with: nil)
    }

    private func blockWindow(_ block: AssistantBlock, streaming: Bool = false, onStop: (() -> Void)? = nil,
                             vm: AIChatViewModel = AIChatViewModel(), reduceMotion: Bool? = nil) -> UIWindow {
        let message = ChatMessage(role: .assistant, content: "", blocks: [block])
        return host.host(AssistantBlockView(block: block, message: message, isActiveMessage: streaming, onStop: onStop,
                                            detailBlock: .constant(nil))
            .padding().environmentObject(vm).environment(\.chatMotionOverride, reduceMotion))
    }

    private func render(_ window: UIWindow) -> Data {
        UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }.pngData() ?? Data()
    }

    private func moves(_ window: UIWindow) -> Bool {
        let first = render(window)
        return (0..<4).contains { _ in
            host.settle(window, 0.13)
            return render(window) != first
        }
    }

    /// A view model with a text block, then a tool block that can be re-run.
    private func ownerOfToolBlock() -> (AIChatViewModel, AssistantBlock) {
        let vm = AIChatViewModel()
        let tool = AssistantBlock(kind: .shellTool(command: "ls"), content: "ok", toolStatus: .success, toolUseId: "t1")
        let text = AssistantBlock(kind: .text, content: "Looking")
        vm.messages = [ChatMessage(role: .user, content: "go"),
                       ChatMessage(role: .assistant, content: "", blocks: [text, tool])]
        return (vm, tool)
    }

    private func countScrolls(_ vm: AIChatViewModel) -> () -> Int {
        var count = 0
        vm.forceScrollToBottom.sink { _ in count += 1 }.store(in: &subscriptions)
        return { count }
    }

    /// The app root publishes each scene's window as `\.senkoWindow`; the
    /// tests fill the context with the window they host in.
    private func sceneWindow<V: View>(_ view: V, settleFor seconds: TimeInterval) -> UIWindow {
        let context = SenkoWindowContext()
        windowContexts.append(context)
        let window = host.host(view.environment(\.senkoWindow, context), settleFor: seconds)
        context.window = window
        return window
    }

    private func chatWindow(_ vm: AIChatViewModel, focus: Binding<Bool>) -> UIWindow {
        sceneWindow(Color.clear.modifier(ChatInputAppendListener(vm: vm, inputFocused: focus)), settleFor: 0.2)
    }

    private func screen() -> (AIChatViewModel, UIWindow) {
        let id = "m2-\(UUID().uuidString)"
        sessions.append(id)
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        vm.kernelStatus = .booted
        vm.messages = [ChatMessage(role: .user, content: "go")]
        let window = sceneWindow(NavigationStack { AIChatView(sessionId: id) }
            .environmentObject(ShareCoordinator.shared), settleFor: 1.2)
        return (vm, window)
    }

    // MARK: Bug 1: withdraw

    func testAttachmentOnlyQueuedRowHasOneWithdrawButton() {
        let message = ChatMessage(role: .user, content: "", isQueued: true)
        message.inputAttachments = [attachment()]
        var withdrawn = 0
        let window = host.host(ChatMessageRow(message: message, isActiveMessage: false, onWithdraw: { withdrawn += 1 }))
        let found = host.nodes(in: window).filter { $0.label == "Withdraw message" }
        XCTAssertEqual(found.count, 1, "\(labels(window))")
        XCTAssertTrue(found.first?.traits.contains(.button) ?? false)
        host.activate("Withdraw message", in: window)
        XCTAssertEqual(withdrawn, 1)
    }

    func testTheEstimatorCountsTheWithdrawLineOfAQueuedMessageWithoutText() {
        var cache: [String: CGFloat] = [:]
        let width: CGFloat = 390
        let tiles = UserAttachmentTileMetrics.blockHeight(count: 1, availableWidth: width - 92)

        let queued = ChatMessage(role: .user, content: "", isQueued: true)
        queued.inputAttachments = [attachment()]
        XCTAssertEqual(MessageListHeightEstimator.userBubbleHeight(queued, width: width, cache: &cache), tiles + 48)

        let sent = ChatMessage(role: .user, content: "")
        sent.inputAttachments = [attachment()]
        XCTAssertEqual(MessageListHeightEstimator.userBubbleHeight(sent, width: width, cache: &cache), tiles)

        XCTAssertNil(MessageListHeightEstimator.userBubbleHeight(ChatMessage(role: .user, content: ""), width: width, cache: &cache))
    }

    func testAQueuedMessageSaysItIsQueued() {
        let queued = host.host(ChatMessageRow(message: ChatMessage(role: .user, content: "later", isQueued: true),
                                              isActiveMessage: false, onWithdraw: {}))
        XCTAssertEqual(host.node("later", in: queued)?.value, "Queued")
        let sent = host.host(ChatMessageRow(message: ChatMessage(role: .user, content: "now"), isActiveMessage: false))
        XCTAssertEqual(host.node("now", in: sent)?.value ?? "", "")
    }

    func testAQueuedRowMeasuresWhatTheEstimatorSays() {
        let message = ChatMessage(role: .user, content: "", isQueued: true)
        message.inputAttachments = [attachment()]
        let controller = UIHostingController(rootView: ChatMessageRow(message: message, isActiveMessage: false, onWithdraw: {}))
        let measured = controller.sizeThatFits(in: CGSize(width: 390, height: 1000)).height
        var cache: [String: CGFloat] = [:]
        let estimate = MessageListHeightEstimator.userBubbleHeight(message, width: 390, cache: &cache) ?? 0
        XCTAssertEqual(estimate, measured, accuracy: 1, "a seed this close does not jump")
    }

    /// Models often send "\n\n" as text before a tool call. That block draws
    /// nothing and its seeds say so, so tool rows sit at the normal spacing.
    func testABlankTextBlockLeavesNoGap() {
        let blank = MLFixture.text("\n \n")
        let reply = MLFixture.assistant([MLFixture.shell("a"), blank, MLFixture.shell("b")])
        let item = MessageListItem.assistantBlock(reply.id, blank.id)
        XCTAssertTrue(blank.isBlankText)
        XCTAssertFalse(MLFixture.text("hi").isBlankText)

        let view = AssistantBlockView(block: blank, message: reply, isActiveMessage: false, detailBlock: .constant(nil))
        let measured = UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 390, height: 1000)).height
        XCTAssertEqual(measured, 0)
        XCTAssertEqual(MessageListHeightEstimator.estimate(item, in: [reply], width: 390), 0)
        let seed = MessageListHeightSeeder().seed(for: item, in: MessageListTranscript([reply]), width: 390,
                                                  contentWidth: 390, footerIsProminent: false)
        guard case .estimate(let height) = seed else { return XCTFail("\(seed)") }
        XCTAssertEqual(height, 0)
    }

    // MARK: Bug 2: displayed text

    func testAnAttachmentOnlyMessageOffersNoCopy() throws {
        let message = ChatMessage(role: .user, content: "<user-attached-files>a</user-attached-files>")
        message.inputAttachments = [attachment()]
        let window = host.host(ChatMessageRow(message: message, isActiveMessage: false, onEdit: {}))
        let items = try titles(menu(in: window))
        XCTAssertFalse(items.contains("Copy"), "\(items)")
        XCTAssertTrue(items.contains("Edit"), "\(items)")
    }

    func testTheMenuKeepsItsOrder() throws {
        let window = host.host(ChatMessageRow(message: ChatMessage(role: .user, content: "hi"), isActiveMessage: false,
                                              onRetry: {}, onEdit: {}, onDeleteFrom: {}, onCompact: {}, onCopyScreenshot: {}))
        XCTAssertEqual(try titles(menu(in: window)),
                       ["Copy", "Copy Screenshot", "Edit", "Retry", "Delete From Here", "Compact Above"])
    }

    // MARK: Stale rows

    private final class RowActions: ObservableObject {
        @Published var onDeleteFrom: (() -> Void)?
    }

    private struct RowHost: View {
        @ObservedObject var actions: RowActions
        let message: ChatMessage
        var body: some View {
            ChatMessageRow(message: message, isActiveMessage: false, onDeleteFrom: actions.onDeleteFrom)
        }
    }

    func testTheDeleteAlertClosesWhenDeletingStopsBeingOffered() throws {
        let actions = RowActions()
        var deleted = 0
        actions.onDeleteFrom = { deleted += 1 }
        let window = host.host(RowHost(actions: actions, message: ChatMessage(role: .user, content: "hi")))
        try run("Delete From Here", in: menu(in: window))
        host.settle(window, 0.6)
        XCTAssertTrue(window.rootViewController?.presentedViewController is UIAlertController)

        actions.onDeleteFrom = nil
        host.settle(window, 0.8)
        XCTAssertNil(window.rootViewController?.presentedViewController)
        XCTAssertEqual(deleted, 0)
    }

    // MARK: Bug 3: full error

    func testTappingTheErrorBannerPresentsTheWholeText() throws {
        let (vm, window) = screen()
        let tail = "the end of a long failure"
        let error = String(repeating: "Provider said no. ", count: 40) + tail
        let reply = ChatMessage(role: .assistant, content: "", blocks: [AssistantBlock(kind: .text, content: "Partly")])
        reply.error = error
        vm.messages.append(reply)
        host.settle(window, 1)

        let banner = try XCTUnwrap(host.nodes(in: window).first { $0.label == error }, "\(labels(window).suffix(12))")
        XCTAssertTrue(banner.traits.contains(.button))
        XCTAssertEqual(banner.object.accessibilityHint, "Shows the whole error")
        _ = banner.object.accessibilityActivate()
        host.settle(window, 1)
        _ = host.dump(window) // Accessibility frames fill in lazily.

        let sheet = (host.nodes(in: window).map(\.label) + host.nodes(in: window).map(\.value)).filter { $0.hasSuffix(tail) }
        XCTAssertFalse(sheet.isEmpty)
        XCTAssertTrue(labels(window).contains("What went wrong"), "\(labels(window).suffix(12))")
        for label in ["Close", "Copy"] {
            let button = try XCTUnwrap(host.nodes(in: window).last { $0.label == label }, label)
            XCTAssertGreaterThan(button.frame.width, 60, "\(label) shows its title as well as its icon")
        }

        // Closing clears the presenter; the sheet keeps its text while it goes.
        let close = try XCTUnwrap(host.nodes(in: window).last { $0.label == "Close" })
        _ = close.object.accessibilityActivate()
        host.settle(window, 0.05)
        _ = host.dump(window)
        let closing = (host.nodes(in: window).map(\.label) + host.nodes(in: window).map(\.value))
        if closing.contains("What went wrong") {
            XCTAssertTrue(closing.contains { $0.hasSuffix(tail) }, "the sheet went blank while closing")
        }
    }

    // MARK: Bug 4: re-run

    func testRerunScrollsOnlyTheViewModelHoldingTheBlock() {
        let (owner, tool) = ownerOfToolBlock()
        let (other, _) = ownerOfToolBlock()
        let ownerScrolls = countScrolls(owner), otherScrolls = countScrolls(other)
        let a = host.host(Color.clear.modifier(RerunFromToolBlockListener(vm: owner)), settleFor: 0.2)
        let b = host.host(Color.clear.modifier(RerunFromToolBlockListener(vm: other)), settleFor: 0.2)

        NotificationCenter.default.post(name: .rerunFromToolBlock, object: nil, userInfo: ["blockId": tool.id])
        host.settle(a, 0.1)
        host.settle(b, 0.1)

        XCTAssertEqual(ownerScrolls(), 1)
        XCTAssertEqual(otherScrolls(), 0)
        XCTAssertEqual(owner.messages.last?.blocks.count, 1, "the owner re-ran from the tool")
        XCTAssertEqual(other.messages.last?.blocks.count, 2)
    }

    func testRerunIgnoresARunningTurnAndABadPayload() {
        let (vm, tool) = ownerOfToolBlock()
        let scrolls = countScrolls(vm)
        vm.isProcessing = true
        RerunFromToolBlockListener.handle(Notification(name: .rerunFromToolBlock, userInfo: ["blockId": tool.id]), vm: vm)
        vm.isProcessing = false
        RerunFromToolBlockListener.handle(Notification(name: .rerunFromToolBlock, userInfo: ["blockId": "nope"]), vm: vm)
        RerunFromToolBlockListener.handle(Notification(name: .rerunFromToolBlock), vm: vm)
        XCTAssertEqual(scrolls(), 0)
        XCTAssertEqual(vm.messages.last?.blocks.count, 2)
    }

    func testTheRerunItemFollowsTheTurnAndPostsItsBlock() throws {
        let (vm, tool) = ownerOfToolBlock()
        vm.isProcessing = true
        let window = blockWindow(tool, vm: vm)
        XCTAssertFalse(try titles(menu(in: window)).contains("Run Again From Here"))

        vm.isProcessing = false
        host.settle(window, 0.3)
        let idle = try menu(in: window)
        XCTAssertTrue(titles(idle).contains("Run Again From Here"), "\(titles(idle))")

        var posted: [UUID] = []
        let token = NotificationCenter.default.addObserver(forName: .rerunFromToolBlock, object: nil, queue: nil) { note in
            if let id = note.userInfo?["blockId"] as? UUID { posted.append(id) }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        // An open menu outlives the key: this item is stale once a turn starts.
        vm.isProcessing = true
        try run("Run Again From Here", in: idle)
        XCTAssertEqual(posted, [])
        vm.isProcessing = false
        try run("Run Again From Here", in: idle)
        XCTAssertEqual(posted, [tool.id])
    }

    // MARK: Memory undo against other writers

    private func memoryFolder() throws -> (MemoryInspectorFiles, String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("m2-memory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let files = MemoryInspectorFiles(root: root)
        return (files, files.name(daysAgo: 0))
    }

    /// What `memory_write` does: read today's log and put a new entry on top.
    private func memoryWrite(_ content: String, into files: MemoryInspectorFiles, _ name: String) throws {
        try files.save(name, text: MemoryText.entry(content, at: Date()) + files.read(name))
    }

    func testUndoKeepsAMemoryWrittenAfterItsSearch() throws {
        let (files, today) = try memoryFolder()
        try memoryWrite("tea", into: files, today)
        try memoryWrite("older", into: files, today)
        let plan = MemoryWriteRevoker.plan(writtenContent: "tea", files: files)
        try memoryWrite("newer", into: files, today)

        XCTAssertEqual(MemoryWriteRevoker.commit(plan, files: files) { _ in }, "Removed from \(today)")
        let text = files.read(today)
        XCTAssertFalse(text.contains("tea\n"), text)
        XCTAssertTrue(text.contains("newer\n"), text)
        XCTAssertTrue(text.contains("older\n"), text)
    }

    func testUndoRacingManyMemoryWritesLosesNothing() async throws {
        let (files, today) = try memoryFolder()
        try memoryWrite("tea", into: files, today)
        let undo = Task { await MemoryWriteRevoker.revoke(writtenContent: "tea", root: files.root) }
        for index in 0..<40 {
            try memoryWrite("note \(index)", into: files, today)
            await Task.yield()
        }
        let result = await undo.value
        XCTAssertEqual(result, "Removed from \(today)")
        let text = files.read(today)
        XCTAssertFalse(text.contains("tea\n"), "the removed entry stays gone")
        for index in 0..<40 {
            XCTAssertTrue(text.contains("note \(index)\n"), "note \(index) survived")
        }
    }

    func testUndoOfAnEntryAlreadyGoneSaysSo() throws {
        let (files, today) = try memoryFolder()
        try memoryWrite("tea", into: files, today)
        let plan = MemoryWriteRevoker.plan(writtenContent: "tea", files: files)
        try files.save(today, text: "")
        XCTAssertEqual(MemoryWriteRevoker.commit(plan, files: files) { _ in },
                       MemoryInspectorFiles.Failure.missing.localizedDescription)
        XCTAssertEqual(files.read(today), "", "nothing written back")
    }

    func testUndoMemoryWriteIsOfferedOnlyForAWriteWithArguments() throws {
        let write = AssistantBlock(kind: .memoryTool(action: "memory_write"), content: "", toolStatus: .success, toolUseId: "m")
        write.toolInputArgs = #"{"content":"tea"}"#
        XCTAssertTrue(try titles(menu(in: blockWindow(write))).contains("Undo Memory Write"))

        let noArgs = AssistantBlock(kind: .memoryTool(action: "memory_write"), content: "", toolStatus: .success, toolUseId: "m")
        XCTAssertFalse(try titles(menu(in: blockWindow(noArgs))).contains("Undo Memory Write"))

        let read = AssistantBlock(kind: .memoryTool(action: "memory_get"), content: "", toolStatus: .success, toolUseId: "m")
        read.toolInputArgs = #"{"content":"tea"}"#
        XCTAssertFalse(try titles(menu(in: blockWindow(read))).contains("Undo Memory Write"))
    }

    // MARK: Bug 5: append

    func testAppendReachesOnlyTheWindowItCameFrom() {
        let first = AIChatViewModel(), second = AIChatViewModel()
        var focus = [false, false]
        let a = chatWindow(first, focus: Binding(get: { focus[0] }, set: { focus[0] = $0 }))
        let b = chatWindow(second, focus: Binding(get: { focus[1] }, set: { focus[1] = $0 }))

        NotificationCenter.default.post(name: .chatInputAppendRequested, object: nil,
                                        userInfo: ChatInputAppendRequest.userInfo(text: "foo", from: a))
        host.settle(a, 0.1)
        XCTAssertTrue(first.inputText.contains("foo"))
        XCTAssertFalse(second.inputText.contains("foo"))
        XCTAssertEqual(focus, [true, false])

        focus = [false, false]
        NotificationCenter.default.post(name: .chatInputAppendRequested, object: nil,
                                        userInfo: ChatInputAppendRequest.userInfo(text: "bar", from: b))
        host.settle(b, 0.1)
        XCTAssertFalse(first.inputText.contains("bar"))
        XCTAssertTrue(second.inputText.contains("bar"))
        XCTAssertEqual(focus, [false, true])
    }

    func testAppendWithNoWindowStaysAccepted() {
        let vm = AIChatViewModel()
        var focused = false
        let window = chatWindow(vm, focus: Binding(get: { focused }, set: { focused = $0 }))
        NotificationCenter.default.post(name: .chatInputAppendRequested, object: nil, userInfo: ["text": "foo"])
        XCTAssertTrue(vm.inputText.hasSuffix("foo") || vm.inputText.hasSuffix("foo "), vm.inputText)
        XCTAssertFalse(focused, "focus lands a main-queue turn later")
        host.settle(window, 0.1)
        XCTAssertTrue(focused)
    }

    func testAppendIgnoresABadPayload() {
        let note = Notification(name: .chatInputAppendRequested, userInfo: ["text": 3])
        XCTAssertNil(ChatInputAppendRequest.text(in: note, forChatIn: nil))
    }

    func testAChatWithNoKnownWindowTakesTheText() {
        let note = Notification(name: .chatInputAppendRequested,
                                userInfo: ChatInputAppendRequest.userInfo(text: "foo", from: UIWindow()))
        XCTAssertEqual(ChatInputAppendRequest.text(in: note, forChatIn: nil), "foo")
    }

    func testTheChatScreenUsesItsSceneWindow() {
        let (first, a) = screen()
        let (second, _) = screen()
        NotificationCenter.default.post(name: .chatInputAppendRequested, object: nil,
                                        userInfo: ChatInputAppendRequest.userInfo(text: "only here", from: a))
        host.settle(a, 0.2)
        XCTAssertTrue(first.inputText.contains("only here"), first.inputText)
        XCTAssertFalse(second.inputText.contains("only here"), second.inputText)
    }

    func testBothPostersNameTheirWindow() throws {
        var seen: [UIWindow] = []
        let token = NotificationCenter.default.addObserver(forName: .chatInputAppendRequested, object: nil, queue: nil) { note in
            if let window = note.userInfo?["window"] as? UIWindow { seen.append(window) }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let window = host.host(Color.clear, settleFor: 0.1)
        let markdown = SelectableMarkdownTextView()
        let cell = TableCellTextView()
        for view in [markdown, cell] as [UITextView] {
            window.addSubview(view)
            view.text = "hello"
            view.selectedRange = NSRange(location: 0, length: 5)
        }
        markdown.addSelectionToChatInput(nil)
        cell.addSelectionToChatInput(nil)
        XCTAssertEqual(seen.count, 2)
        XCTAssertTrue(seen.allSatisfy { $0 === window })
    }

    // MARK: Bug 7: Reduce Motion

    func testReduceMotionStopsTheCapsule() {
        for status: ToolBlockStatus in [.running, .streaming(bytes: 10)] {
            let block = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: status, toolUseId: "t")
            XCTAssertFalse(moves(blockWindow(block, streaming: true, onStop: {}, reduceMotion: true)), "\(status)")
            XCTAssertTrue(moves(blockWindow(block, streaming: true, onStop: {}, reduceMotion: false)), "\(status)")
        }
    }

    func testACapsuleLeftRunningInHistoryStaysStill() {
        for status: ToolBlockStatus in [.running, .streaming(bytes: 10)] {
            let block = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: status, toolUseId: "t")
            let window = blockWindow(block, streaming: false, reduceMotion: false)
            XCTAssertFalse(moves(window), "\(status)")
            if status == .running { XCTAssertEqual(host.node("make", in: window)?.value, "Running") }
        }
    }

    func testRunningStillReadsUnderReduceMotion() {
        let block = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: .running, toolUseId: "t")
        let window = blockWindow(block, onStop: {}, reduceMotion: true)
        XCTAssertEqual(host.node("make", in: window)?.value, "Running")
    }

    func testReduceMotionStopsTheTypingDots() {
        let still = host.host(TypingIndicator().environment(\.chatMotionOverride, true))
        XCTAssertFalse(moves(still))
        let live = host.host(TypingIndicator().environment(\.chatMotionOverride, false))
        XCTAssertTrue(moves(live))
    }

    func testTheDotCurveStaysInRangeAndStaggers() {
        for time in stride(from: -2.0, to: 2.0, by: 0.07) {
            let lift = ChatActivityMotion.lift(time: time, index: 2, duration: 0.4, stagger: 0.15)
            XCTAssertTrue((0...1).contains(lift), "\(time)")
        }
        XCTAssertEqual(ChatActivityMotion.lift(time: 0.4, index: 0, duration: 0.4, stagger: 0.15), 1)
        XCTAssertEqual(ChatActivityMotion.lift(time: 0.55, index: 1, duration: 0.4, stagger: 0.15), 1, accuracy: 0.0001)
        XCTAssertEqual(ChatActivityMotion.lift(time: 1, index: 0, duration: 0, stagger: 0), 0)
        XCTAssertEqual(ChatActivityMotion.sweep(time: 4.2, period: 2.8), 0.5, accuracy: 0.0001)
    }

    // MARK: Bug 8: thinking header, D.18 21 and 22

    func testTheThinkingHeaderIsAButtonWithAnExpandedValue() throws {
        let block = AssistantBlock(kind: .thinking, content: "plan")
        let window = blockWindow(block)
        let collapsed = try XCTUnwrap(buttons(window).first, "\(labels(window))")
        XCTAssertTrue(collapsed.label.contains("Thinking"), collapsed.label)
        XCTAssertEqual(collapsed.value, "Collapsed")

        _ = collapsed.object.accessibilityActivate()
        host.settle(window, 0.4)
        XCTAssertTrue(block.isThinkingExpanded)
        XCTAssertTrue(block.thinkingUserToggled)
        XCTAssertEqual(buttons(window).first?.value, "Expanded")
    }

    func testTheCountReadsAPendingBuffer() {
        let block = AssistantBlock(kind: .thinking, content: "")
        block.appendThinkingDelta(String(repeating: "z", count: 2500))
        XCTAssertTrue(labels(blockWindow(block)).joined(separator: " ").contains("2K"))
    }

    func testTogglingOpenFlushesTheBuffer() throws {
        let block = AssistantBlock(kind: .thinking, content: "")
        block.appendThinkingDelta("flushed")
        let window = blockWindow(block)
        _ = try XCTUnwrap(buttons(window).first).object.accessibilityActivate()
        XCTAssertEqual(block.content, "flushed")
    }

    func testANewlineAtTheEndOfTheWindowFallsBackToTheCut() {
        let window = ThinkingTail.settledWindow
        let content = String(repeating: "a", count: window * 2) + "\n"
        let tail = ThinkingTail(content: content, streaming: false)
        XCTAssertEqual(tail.text.count, window)
        XCTAssertEqual(tail.clipped?.shown, window)

        let early = String(repeating: "b", count: window) + "x\n" + String(repeating: "c", count: window - 10)
        XCTAssertEqual(ThinkingTail(content: early, streaming: false).text, String(repeating: "c", count: window - 10),
                       "a line that starts early still wins")
    }

    func testTheTailWindow() throws {
        let lines = Array(repeating: String(repeating: "a", count: 99), count: 50).joined(separator: "\n")
        XCTAssertEqual(lines.count, 4999)

        let streaming = ThinkingTail(content: lines, streaming: true)
        let clipped = try XCTUnwrap(streaming.clipped)
        XCTAssertLessThanOrEqual(streaming.text.count, 2000)
        XCTAssertEqual(clipped.total, 4999)
        XCTAssertEqual(clipped.shown, streaming.text.count)
        XCTAssertTrue(streaming.text.hasPrefix(String(repeating: "a", count: 99) + "\n"), "starts after a newline")

        XCTAssertNil(ThinkingTail(content: lines, streaming: false).clipped)
        let settled = ThinkingTail(content: String(repeating: "b", count: 9000), streaming: false)
        XCTAssertEqual(settled.text.count, 8000, "no newline: cut at the window")
        XCTAssertEqual(settled.clipped?.total, 9000)
        XCTAssertEqual(ThinkingTail(content: "", streaming: true).text, "")
    }

    func testTheExpandedCardShowsTheHint() {
        let block = AssistantBlock(kind: .thinking, content: String(repeating: "c\n", count: 2500))
        block.isThinkingExpanded = true
        block.thinkingUserToggled = true
        let window = blockWindow(block, streaming: true)
        XCTAssertTrue(labels(window).contains("Latest 1K of 5K characters"), "\(labels(window))")
    }

    private final class ThinkingModel: ObservableObject {
        @Published var block: AssistantBlock
        @Published var message: ChatMessage
        @Published var streaming: Bool
        init(block: AssistantBlock, streaming: Bool) {
            self.block = block
            message = ChatMessage(role: .assistant, content: "", blocks: [block])
            self.streaming = streaming
        }
        func show(_ next: AssistantBlock, streaming nextStreaming: Bool) {
            block = next
            message = ChatMessage(role: .assistant, content: "", blocks: [next])
            streaming = nextStreaming
        }
    }

    /// One view position fed different blocks, as a reused cell is.
    private struct ThinkingHost: View {
        @ObservedObject var model: ThinkingModel
        let vm: AIChatViewModel
        var body: some View {
            AssistantBlockView(block: model.block, message: model.message, isActiveMessage: model.streaming,
                               detailBlock: .constant(nil))
                .environmentObject(vm)
        }
    }

    private func toggles(of block: AssistantBlock) -> () -> Int {
        var count = 0
        NotificationCenter.default.publisher(for: .thinkingBlockToggled)
            .sink { if $0.object as? UUID == block.id { count += 1 } }
            .store(in: &subscriptions)
        return { count }
    }

    func testAStreamingBlockExpandsAndCollapsesAtTheEnd() {
        let block = AssistantBlock(kind: .thinking, content: "plan")
        let posts = toggles(of: block)
        let model = ThinkingModel(block: block, streaming: true)
        let window = host.host(ThinkingHost(model: model, vm: AIChatViewModel()))
        XCTAssertTrue(block.isThinkingExpanded)
        let afterExpand = posts()
        XCTAssertGreaterThanOrEqual(afterExpand, 1)

        model.streaming = false
        host.settle(window, 0.3)
        XCTAssertFalse(block.isThinkingExpanded)
        XCTAssertGreaterThan(posts(), afterExpand, "the list must drop the expanded height")
    }

    func testAnExpandedBlockSettlesWhenItReappearsAfterItsStream() {
        let block = AssistantBlock(kind: .thinking, content: "plan")
        block.isThinkingExpanded = true
        let posts = toggles(of: block)
        _ = blockWindow(block, streaming: false)
        XCTAssertFalse(block.isThinkingExpanded)
        XCTAssertGreaterThanOrEqual(posts(), 1, "the list drops the expanded height")

        let opened = AssistantBlock(kind: .thinking, content: "plan")
        opened.isThinkingExpanded = true
        opened.thinkingUserToggled = true
        _ = blockWindow(opened, streaming: false)
        XCTAssertTrue(opened.isThinkingExpanded, "the user's choice stays")
    }

    func testTheSettingKeepsAStreamingBlockCollapsed() {
        UserDefaults.standard.set(false, forKey: Self.autoExpandKey)
        let block = AssistantBlock(kind: .thinking, content: "plan")
        _ = blockWindow(block, streaming: true)
        XCTAssertFalse(block.isThinkingExpanded)
    }

    func testAUserToggleOutlivesTheStream() throws {
        let block = AssistantBlock(kind: .thinking, content: "plan")
        let model = ThinkingModel(block: block, streaming: true)
        let window = host.host(ThinkingHost(model: model, vm: AIChatViewModel()))
        XCTAssertTrue(block.isThinkingExpanded)
        let header = try XCTUnwrap(buttons(window).first)
        _ = header.object.accessibilityActivate()
        host.settle(window, 0.2)
        _ = try XCTUnwrap(buttons(window).first).object.accessibilityActivate()
        host.settle(window, 0.2)
        XCTAssertTrue(block.isThinkingExpanded)

        model.streaming = false
        host.settle(window, 0.3)
        XCTAssertTrue(block.isThinkingExpanded)
    }

    func testAReusedPositionLeavesTheNextBlockAlone() {
        let streaming = AssistantBlock(kind: .thinking, content: "first")
        // Opened by the user: a settled block left open without a toggle
        // collapses when it appears.
        let settled = AssistantBlock(kind: .thinking, content: "second")
        settled.isThinkingExpanded = true
        settled.thinkingUserToggled = true
        let posts = toggles(of: settled)
        let model = ThinkingModel(block: streaming, streaming: true)
        let window = host.host(ThinkingHost(model: model, vm: AIChatViewModel()))
        XCTAssertTrue(streaming.isThinkingExpanded)

        model.show(settled, streaming: false)
        host.settle(window, 0.3)
        XCTAssertTrue(settled.isThinkingExpanded, "another block's stream end is not this block's")
        XCTAssertEqual(posts(), 0)
    }

    // MARK: D.18 23: tool details

    func testToolDetailsCopiesTheExactDump() throws {
        let block = AssistantBlock(kind: .shellTool(command: "ls"), content: "ok", toolStatus: .success, toolUseId: "t1")
        block.toolInputArgs = #"{"b":1,"a":2}"#
        let window = blockWindow(block)
        UIPasteboard.general.string = "before"
        try run("Copy Details", in: menu(in: window))
        XCTAssertEqual(UIPasteboard.general.string, """
        ## Tool Call
        name: shell_execute
        id: t1
        input:
        {
          "a" : 2,
          "b" : 1
        }

        ## Tool Result
        (2 chars, success)
        ok
        """)
    }

    func testToolDetailsReadsSnapshotsAtTapTime() throws {
        let (vm, _) = ownerOfToolBlock()
        let block = AssistantBlock(kind: .fileReadTool(path: "/a"), content: "", toolStatus: .success, toolUseId: "tu")
        let window = blockWindow(block, vm: vm)
        let opened = try menu(in: window)
        vm.toolSnapshots = [ToolSnapshotItem(id: "tu", toolName: "t",
                                             snapshot: ToolSnapshot(type: .text, text: "later", mediaRef: nil, duration: nil),
                                             mediaResolver: { _ in URL(fileURLWithPath: "/dev/null") })]
        try run("Copy Details", in: opened)
        XCTAssertTrue(UIPasteboard.general.string?.hasSuffix("(5 chars, success)\nlater") ?? false,
                      UIPasteboard.general.string ?? "nil")
    }

    func testToolDetailsVariants() {
        func report(_ kind: AssistantBlockKind, _ status: ToolBlockStatus?, id: String?, args: String?,
                    image: String? = nil, snapshots: [ToolSnapshotItem] = []) -> String {
            let block = AssistantBlock(kind: kind, content: "", toolStatus: status, toolUseId: id)
            block.toolInputArgs = args
            block.imageFilePath = image
            return ToolDetailsReport.text(for: block, snapshots: snapshots)
        }
        XCTAssertTrue(report(.browserTool(action: "go"), .failed(message: "x"), id: nil, args: nil).contains(
            "name: browser_use\nid: (none)\ninput:\n(no input captured)\n\n## Tool Result\n(0 chars, failed)"))
        XCTAssertTrue(report(.readImageTool(path: "/a"), .running, id: "", args: "{broken", image: "/a.png").contains(
            "id: (none)\ninput:\n{broken\n\n## Tool Result\n(0 chars, running, screenshot)"))
        let image = ToolSnapshotItem(id: "i", toolName: "t",
                                     snapshot: ToolSnapshot(type: .image, text: nil, mediaRef: nil, duration: nil),
                                     mediaResolver: { _ in URL(fileURLWithPath: "/dev/null") })
        XCTAssertTrue(report(.memoryTool(action: "memory_get"), nil, id: "i", args: nil, snapshots: [image])
            .contains("(0 chars, unknown, screenshot)"))
        XCTAssertTrue(report(.fileEditTool(path: "/a"), .cancelled, id: "x", args: "[1]").contains("cancelled"))
        XCTAssertEqual(ToolDetailsReport.wireName(for: .text), "unknown")
    }

    func testDurationText() {
        XCTAssertEqual(ToolDurationText.text(0), "0.0s")
        XCTAssertEqual(ToolDurationText.text(59.6), "60s")
        XCTAssertEqual(ToolDurationText.text(60), "1m 0s")
        XCTAssertEqual(ToolDurationText.text(130.9), "2m 10s")
        XCTAssertNil(ToolDurationText.text(.nan))
        XCTAssertNil(ToolDurationText.text(.infinity))
        XCTAssertNil(ToolDurationText.text(-1))
        XCTAssertNotNil(ToolDurationText.text(.greatestFiniteMagnitude))
    }

    // MARK: Capsule

    func testAFailedCapsuleReadsFailedAndAStreamingOneReadsNothing() {
        let failed = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: .failed(message: "no"), toolUseId: "t")
        XCTAssertEqual(host.node("make", in: blockWindow(failed))?.value, "Failed")
        let streaming = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: .streaming(bytes: 1), toolUseId: "t")
        XCTAssertEqual(host.node("make", in: blockWindow(streaming))?.value, "")
    }

    func testStopNeedsAnActionToOffer() {
        let block = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: .running, toolUseId: "t")
        XCTAssertNil(host.node("Stop", in: blockWindow(block)))
        var stopped = 0
        let window = blockWindow(block, onStop: { stopped += 1 })
        host.activate("Stop", in: window)
        XCTAssertEqual(stopped, 1)
    }

    func testActivatingACapsuleOpensItsDetail() {
        let block = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: .success, toolUseId: "t")
        let message = ChatMessage(role: .assistant, content: "", blocks: [block])
        var detail: AssistantBlock?
        let window = host.host(AssistantBlockView(block: block, message: message, isActiveMessage: false,
                                                  detailBlock: Binding(get: { detail }, set: { detail = $0 }))
            .environmentObject(AIChatViewModel()))
        host.activate("make", in: window)
        XCTAssertTrue(detail === block)
    }

    /// Turns enhanced background off for the test and restores it after.
    private func backgroundKeepAliveOff() -> BackgroundKeepAliveManager {
        let manager = BackgroundKeepAliveManager.shared
        let saved = (manager.enhancedBackgroundEnabled, manager.backgroundSpeakEnabled)
        addTeardownBlock { @MainActor in
            manager.enhancedBackgroundEnabled = saved.0
            manager.backgroundSpeakEnabled = saved.1
        }
        manager.enhancedBackgroundEnabled = false
        manager.backgroundSpeakEnabled = false
        return manager
    }

    func testThePauseHintFollowsTheFlag() {
        _ = backgroundKeepAliveOff()
        for flagged in [true, false] {
            let block = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: .cancelled, toolUseId: "t")
            block.wasBackgroundSuspended = flagged
            XCTAssertEqual(host.node("Paused", in: blockWindow(block)) != nil, flagged)
        }
    }

    func testPausedOpensTheBackgroundSettings() throws {
        _ = backgroundKeepAliveOff()
        // The app consumes both right away, so record what was published.
        let links = DeepLinkCoordinator.shared
        var targets: [SettingsDeepLinkTarget?] = []
        var focuses: [[String: Bool?]] = []
        links.$pendingSettingsTarget.dropFirst().sink { targets.append($0) }.store(in: &subscriptions)
        links.$pendingFocus.dropFirst().sink { focuses.append($0) }.store(in: &subscriptions)
        let block = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: .cancelled, toolUseId: "t")
        block.wasBackgroundSuspended = true
        let window = blockWindow(block)
        host.activate("Paused", in: window, settle: 0.6)
        try tapAlert("Open Settings", in: window)
        XCTAssertTrue(targets.contains(.background), "\(targets)")
        let focus = try XCTUnwrap(focuses.first { !$0.isEmpty }, "\(focuses)")
        for key in ["enhancedBackgroundExecution", "backgroundSpeakEnabled", "locationTrackingEnabled"] {
            XCTAssertEqual(focus[key], .some(true), key)
        }
    }

    func testThePauseHintFollowsTheBackgroundSettings() {
        let manager = backgroundKeepAliveOff()
        let block = AssistantBlock(kind: .shellTool(command: "make"), content: "", toolStatus: .cancelled, toolUseId: "t")
        block.wasBackgroundSuspended = true
        let window = blockWindow(block)
        XCTAssertNotNil(host.node("Paused", in: window))

        // Turning enhanced background on also turns Background Speak on.
        manager.enhancedBackgroundEnabled = true
        host.settle(window, 0.3)
        XCTAssertTrue(manager.enhancedBackgroundEffective)
        XCTAssertNil(host.node("Paused", in: window), "a settled capsule drops the hint")

        manager.backgroundSpeakEnabled = false
        host.settle(window, 0.3)
        XCTAssertNotNil(host.node("Paused", in: window), "and regains it")
    }

    // MARK: Undo Memory Write, end to end

    private func presentedAlert(in window: UIWindow) -> UIAlertController? {
        var top = window.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top as? UIAlertController
    }

    /// Runs an alert action's handler, as a tap would.
    private func tapAlert(_ title: String, in window: UIWindow, settle seconds: TimeInterval = 0.6) throws {
        let alert = try XCTUnwrap(presentedAlert(in: window), "no alert")
        let action = try XCTUnwrap(alert.actions.first { $0.title == title }, "\(alert.actions.map(\.title))")
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let handler = try XCTUnwrap(action.value(forKey: "handler") as AnyObject?)
        alert.dismiss(animated: false)
        unsafeBitCast(handler, to: Handler.self)(action)
        host.settle(window, seconds)
    }

    func testUndoMemoryWriteConfirmsRemovesAndReports() throws {
        let root = AIChatViewModel.senkoMemoryPersistentDir
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let files = MemoryInspectorFiles(root: root)
        let today = files.name(daysAgo: 0)
        let original = files.read(today)
        let existed = FileManager.default.fileExists(atPath: root.appendingPathComponent(today).path)
        addTeardownBlock {
            if existed { try? files.save(today, text: original) } else {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(today))
            }
        }
        let content = "m2 undo probe \(UUID().uuidString)"
        try memoryWrite(content, into: files, today)
        var changes = 0
        let token = NotificationCenter.default.addObserver(forName: .memoryFilesDidChange, object: nil, queue: nil) { _ in
            changes += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let write = AssistantBlock(kind: .memoryTool(action: "memory_write"), content: "", toolStatus: .success, toolUseId: "m")
        write.toolInputArgs = #"{"content":"\#(content)"}"#
        let window = blockWindow(write)
        try run("Undo Memory Write", in: menu(in: window))
        host.settle(window, 0.6)
        XCTAssertEqual(presentedAlert(in: window)?.title, "Remove this memory?")
        try tapAlert("Remove", in: window, settle: 1)

        XCTAssertFalse(files.read(today).contains(content), "the entry is gone")
        XCTAssertEqual(presentedAlert(in: window)?.title, "Removed from \(today)")
        XCTAssertEqual(changes, 1, "open memory views hear about it")
    }

    func testUndoTellsSyncWhichDayChanged() throws {
        let (files, today) = try memoryFolder()
        try memoryWrite("tea", into: files, today)
        var days: [String] = []
        let plan = MemoryWriteRevoker.plan(writtenContent: "tea", files: files)
        _ = MemoryWriteRevoker.commit(plan, files: files) { days.append($0) }
        XCTAssertEqual(days, [(today as NSString).deletingPathExtension])

        let missing = MemoryWriteRevoker.plan(writtenContent: "absent", files: files)
        _ = MemoryWriteRevoker.commit(missing, files: files) { days.append($0) }
        XCTAssertEqual(days.count, 1, "nothing changed, nothing announced")
    }

    // MARK: Info card

    func testAFallbackNoticeSplitsItsLines() {
        let notice = FallbackNotice(content: "⚠️ one\n\nSwitched to X\nignored\n⚠️ two")
        XCTAssertEqual(notice.lines, [.reason("⚠️ one"), .reason("⚠️ two")])
        XCTAssertEqual(notice.switched, "Switched to X")
        XCTAssertEqual(FallbackNotice(content: "").lines, [])
        XCTAssertNil(FallbackNotice(content: "").switched)
    }

    func testCopyErrorCopiesTheRawNotice() throws {
        let content = "⚠️ one\nSwitched to X"
        let window = blockWindow(AssistantBlock(kind: .info, content: content))
        try run("Copy Error", in: menu(in: window))
        XCTAssertEqual(UIPasteboard.general.string, content)
    }

    // MARK: Divider and system rows

    func testASummaryButtonWaitsForTheSummary() {
        let message = ChatMessage(role: .compactDivider, content: "Compacted")
        message.compactSummary = "the gist"
        message.isCompactLoading = true
        var shown: [String] = []
        let row = ChatMessageRow(message: message, isActiveMessage: false, onShowCompactSummary: { shown.append($0) })
        let window = host.host(row)
        XCTAssertNil(host.node("Summary", in: window))
        message.isCompactLoading = false
        host.settle(window, 0.3)
        host.activate("Summary", in: window)
        XCTAssertEqual(shown, ["the gist"])
    }

    func testTheCapsuleGlyphGrowsWithTheText() {
        func naturalWidth<V: View>(_ view: V) -> CGFloat {
            UIHostingController(rootView: view.fixedSize()).sizeThatFits(in: CGSize(width: 1000, height: 1000)).width
        }
        // A row's natural width: 2 × 14 padding, the glyph column, 6 spacing, the
        // title, and 6 more before the row's trailing spacer.
        func glyphColumn(_ size: DynamicTypeSize) -> CGFloat {
            let block = AssistantBlock(kind: .shellTool(command: "ls"), content: "", toolStatus: .success, toolUseId: "t")
            let message = ChatMessage(role: .assistant, content: "", blocks: [block])
            let capsule = naturalWidth(AssistantBlockView(block: block, message: message, isActiveMessage: false,
                                                          detailBlock: .constant(nil))
                .dynamicTypeSize(size).environmentObject(AIChatViewModel()))
            let title = naturalWidth(Text(verbatim: "ls").font(.footnote.weight(.medium)).dynamicTypeSize(size))
            return capsule - title - 40
        }
        XCTAssertEqual(glyphColumn(.large), 18, accuracy: 1)
        XCTAssertGreaterThan(glyphColumn(.accessibility3), 24, "the glyph must not outgrow its column")
    }

    func testTheSummaryKeepsItsWordWholeAtLargeText() throws {
        let message = ChatMessage(role: .compactDivider, content: "Earlier messages compacted")
        message.compactSummary = "gist"
        let window = host.host(ChatMessageRow(message: message, isActiveMessage: false, onShowCompactSummary: { _ in })
            .dynamicTypeSize(.accessibility3))
        _ = host.dump(window) // Accessibility frames fill in lazily.
        let summary = try XCTUnwrap(host.node("Summary", in: window))
        XCTAssertGreaterThan(summary.frame.width, summary.frame.height, "one line, not one letter per line")
    }

    func testDividerAndSystemLabelsWrapAtLargeText() {
        let long = String(repeating: "A long compaction label ", count: 8)
        for role in [ChatMessageRole.compactDivider, .systemInfo] {
            let row = ChatMessageRow(message: ChatMessage(role: role, content: long), isActiveMessage: false)
                .dynamicTypeSize(.accessibility3)
            let height = UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: 320, height: 2000)).height
            XCTAssertGreaterThan(height, 100, "\(role)")
        }
    }

    // MARK: D.18 28: preview card

    func testThePreviewCardFitsItsText() {
        let short = MessageContextMenuPreview.cardSize(text: "ok", fontSize: 16.5, windowHeight: 844)
        XCTAssertGreaterThanOrEqual(short.width, 60)
        XCTAssertLessThan(short.width, 360)
        XCTAssertLessThan(short.height, 80)

        let words = Array(repeating: "word", count: 5000).joined(separator: " ")
        let long = MessageContextMenuPreview.cardSize(text: words, fontSize: 16.5, windowHeight: 844)
        XCTAssertEqual(long.width, 360)
        XCTAssertEqual(long.height, 844 * 0.55, accuracy: 0.01)

        let lines = MessageContextMenuPreview.cardSize(text: "one\ntwo\nthree", fontSize: 16.5, windowHeight: 844)
        XCTAssertLessThan(lines.width, 360, "hard line breaks do not widen the card")
        XCTAssertGreaterThan(lines.height, short.height * 1.5)
    }

    func testThePreviewCardIsHostedAtThatSize() {
        let size = CGSize(width: 390, height: 844)
        let controller = UIHostingController(rootView: MessageContextMenuPreview(text: "ok").environment(\.windowSize, size))
        let fitted = controller.sizeThatFits(in: size)
        let expected = MessageContextMenuPreview.cardSize(text: "ok", fontSize: FontSettings.shared.scaledMessage(16.5), windowHeight: 844)
        XCTAssertEqual(fitted.width, expected.width, accuracy: 1)
        XCTAssertEqual(fitted.height, expected.height, accuracy: 1)
    }

    func testAnEmptyPreviewStillHasALine() {
        let controller = UIHostingController(rootView: MessageContextMenuPreview(text: ""))
        XCTAssertGreaterThan(controller.sizeThatFits(in: CGSize(width: 390, height: 844)).height, 40)
    }
}
