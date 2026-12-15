import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Contract tests for `docs/cleanroom/ios/message-list-holes.md`.
///
/// Each test name carries the number of the hole it pins, or `RF3` for the
/// situations of review focus 3 (rows inserted, changed and removed while the
/// reader is scrolled up, the keyboard, a text-size change). A test that
/// asserts an ordering or a scroll outcome first proves its precondition (for
/// example that the list really was scrolled up). All messages are made up.
@MainActor
final class MessageListHolesTests: XCTestCase {
    private var host: MLListHost!
    private var bareList: BareList?
    private var extraWindows: [UIWindow] = []

    override func setUp() async throws {
        host = MLListHost()
        try await host.start()
    }

    override func tearDown() async throws {
        if let bare = bareList {
            bare.coordinator.sheetPresenter.sheetData = nil
            bare.vm.isProcessing = false
            bare.settle(0.2)
            bare.stop()
        }
        bareList = nil
        for window in extraWindows {
            window.rootViewController = nil
            window.isHidden = true
        }
        extraWindows = []
        host.vm.isProcessing = false
        host.settle(0.1)
        host.stop()
        host = nil
    }

    // MARK: - A list without SwiftUI around it

    /// The list's controller and coordinator wired by hand, the way the
    /// representable does it, but with nothing that re-renders: no update pass
    /// can rebind the view model or flush a deferred snapshot behind a test.
    @MainActor
    private final class BareList {
        let vm = AIChatViewModel()
        let controller = MessageListViewController()
        let coordinator = CollectionViewMessageListV3.Coordinator()
        let window: UIWindow

        init(scene: UIWindowScene, width: CGFloat = 390, height: CGFloat = 700) {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: height)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            coordinator.attach(to: controller, vm: vm)
            coordinator.composerHeightChanged(to: 118, inputBarHeight: 50)
            settle(0.2)
        }

        func stop() {
            window.rootViewController = nil
            window.isHidden = true
        }

        var cv: UICollectionView { controller.collectionView }
        var layout: MessageListLayout { controller.messageListLayout }
        var items: [MessageListItem] { coordinator.dataSource.snapshot().itemIdentifiers }
        var maxOffset: CGFloat { cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom }

        func settle(_ seconds: TimeInterval = 0.4) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                window.layoutIfNeeded()
            }
        }

        func load(_ messages: [ChatMessage], into target: AIChatViewModel? = nil) {
            let vm = target ?? self.vm
            for m in messages where m.role == .assistant {
                for b in m.blocks where b.kind == .text && !b.content.isEmpty { vm.cacheAttributedString(for: b) }
            }
            vm.isLoadingSession = true
            vm.messages = messages
            settle(0.1)
            vm.isLoadingSession = false
            settle(0.8)
        }
    }

    private func bare(width: CGFloat = 390) throws -> BareList {
        let scene = try XCTUnwrap(host.window.windowScene)
        let list = BareList(scene: scene, width: width)
        bareList = list
        return list
    }

    // MARK: - Helpers

    private func drag(_ coordinator: CollectionViewMessageListV3.Coordinator, _ cv: UICollectionView, to y: CGFloat) {
        coordinator.scrollViewWillBeginDragging(cv)
        cv.contentOffset.y = y
        coordinator.scrollViewDidScroll(cv)
        coordinator.scrollViewDidEndDragging(cv, willDecelerate: false)
    }

    private func dragHost(to y: CGFloat) {
        drag(host.coordinator, host.cv, to: y)
        host.settle(0.4)
        host.quiesce()
    }

    private func index(of item: MessageListItem, in items: [MessageListItem],
                       file: StaticString = #filePath, line: UInt = #line) throws -> Int {
        try XCTUnwrap(items.firstIndex(of: item), "row \(item)", file: file, line: line)
    }

    private func hostFrame(of item: MessageListItem, file: StaticString = #filePath, line: UInt = #line) throws -> CGRect {
        let i = try index(of: item, in: host.items, file: file, line: line)
        return try XCTUnwrap(host.layout.layoutAttributesForItem(at: IndexPath(item: i, section: 0)),
                             file: file, line: line).frame
    }

    /// Every accessibility node under `root`, depth first.
    private func walkOnce(under root: NSObject) -> [NSObject] {
        var found: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            found.append(object)
            if let view = object as? UIView { view.subviews.forEach { walk($0, depth + 1) } }
            for child in object.accessibilityElements ?? [] { if let c = child as? NSObject { walk(c, depth + 1) } }
        }
        walk(root, 0)
        return found
    }

    /// SwiftUI fills its accessibility nodes in lazily after a walk asks for
    /// them, so the tree is walked until two walks in a row agree.
    private func accessibilityNodes(under root: NSObject) -> [NSObject] {
        func signature(_ nodes: [NSObject]) -> [String] {
            nodes.map { "\(identifier(of: $0) ?? "")|\($0.accessibilityLabel ?? "")" }
        }
        var previous = walkOnce(under: root)
        for _ in 0..<12 {
            host.settle(0.25)
            let next = walkOnce(under: root)
            if signature(next) == signature(previous) { return next }
            previous = next
        }
        return previous
    }

    /// SwiftUI's nodes answer the selector without declaring the protocol.
    private func identifier(of node: NSObject) -> String? {
        guard node.responds(to: Selector(("accessibilityIdentifier"))) else { return nil }
        return node.value(forKey: "accessibilityIdentifier") as? String
    }

    private func nodes(withIdentifier id: String, under root: NSObject) -> [NSObject] {
        accessibilityNodes(under: root).filter { identifier(of: $0) == id && !($0 is UICollectionViewCell) }
    }

    private func node(labelled label: String, under root: NSObject) -> NSObject? {
        accessibilityNodes(under: root).first { $0.accessibilityLabel == label }
    }

    /// The first value of type `T` anywhere inside `value` (a SwiftUI view tree is nested structs).
    private func find<T>(_ type: T.Type, in value: Any, depth: Int = 0) -> T? {
        if let hit = value as? T { return hit }
        guard depth < 24 else { return nil }
        for child in Mirror(reflecting: value).children {
            if let hit = find(type, in: child.value, depth: depth + 1) { return hit }
        }
        return nil
    }

    /// Hosts one SwiftUI row in its own window (so it renders, observes and builds accessibility nodes).
    private func hostRow<V: View>(_ view: V, width: CGFloat = 390) throws -> UIHostingController<AnyView> {
        let scene = try XCTUnwrap(host.window.windowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 400)
        let controller = UIHostingController(rootView: AnyView(view.appFontScale()))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        extraWindows.append(window)
        host.settle(0.3)
        return controller
    }

    private func fittedHeight<V: View>(_ view: V, width: CGFloat = 390) -> CGFloat {
        UIHostingController(rootView: view.appFontScale())
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    private func footer(_ message: ChatMessage, _ bridge: CellStateBridgeV2) -> BridgedAssistantFooterV3 {
        BridgedAssistantFooterV3(message: message, bridge: bridge, maxWidth: 0)
    }

    private func shortChat() -> (user: ChatMessage, reply: ChatMessage, text: AssistantBlock) {
        let text = MLFixture.text("A short made-up answer.")
        return (MLFixture.user("A made-up question"), MLFixture.assistant([text]), text)
    }

    private func observe(_ name: Notification.Name, _ body: @escaping () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in body() }
    }

    // MARK: - Hole 1: the assistant header row

    func testH1_HeaderRowIsOneLineWithFourPointsAboveAndSixteenAtTheSides() throws {
        let chat = shortChat()
        host.load([chat.user, chat.reply])
        let row = try hostFrame(of: .assistantHeader(chat.reply.id))
        let line = UIFont.preferredFont(forTextStyle: .body).lineHeight
        XCTAssertEqual(row.height, line + 4, accuracy: 1.0, "one body line plus 4pt above, nothing below")

        let id = "assistantHeader.\(chat.reply.id.uuidString)"
        let node = try XCTUnwrap(nodes(withIdentifier: id, under: host.cv).first, "header element \(id)")
        XCTAssertEqual(node.accessibilityLabel, AppLocalized("Open Soul settings"))
        XCTAssertEqual(node.accessibilityHint, AppLocalized("Change the assistant's name, icon and personality"))
        XCTAssertTrue(node.accessibilityTraits.contains(.button))
        let rowOnScreen = host.cv.convert(row, to: nil)
        let box = node.accessibilityFrame
        XCTAssertEqual(box.minX, 16, accuracy: 0.6, "16pt from the leading edge")
        XCTAssertEqual(box.minY, rowOnScreen.minY + 4, accuracy: 0.6, "4pt under the row's top")
        XCTAssertEqual(box.maxY, rowOnScreen.maxY, accuracy: 0.6, "no padding under the name")
        XCTAssertLessThan(box.width, 200, "only the icon and name are the element, not the full-width row")
    }

    /// The width rows lay their content out in: the list's width less its side safe areas.
    private var rowSpan: (minX: CGFloat, maxX: CGFloat) {
        (host.cv.safeAreaInsets.left, host.cv.bounds.width - host.cv.safeAreaInsets.right)
    }

    func testH1_H2_AReadableWidthIsCentredBetweenTheSideInsets() throws {
        host.window.frame.size.width = 700
        host.params.maxContentWidth = 300
        host.settle(0.5)
        let chat = shortChat()
        chat.text.content = "A made-up answer that is long enough to wrap onto more than one line inside the narrow column."
        host.load([chat.user, chat.reply])
        XCTAssertEqual(host.cv.bounds.width, 700, accuracy: 0.5, "precondition: the list is 700pt wide")
        let span = rowSpan
        XCTAssertGreaterThan(span.maxX - span.minX - 32, 300 + 40, "precondition: the row is wider than the column")
        // 16pt at each side, and the 300pt column in the middle of what is left.
        let column = span.minX + 16 + (span.maxX - span.minX - 32 - 300) / 2
        let header = try XCTUnwrap(nodes(withIdentifier: "assistantHeader.\(chat.reply.id.uuidString)", under: host.cv).first)
        XCTAssertEqual(header.accessibilityFrame.minX, column, accuracy: 0.6, "the name starts at the column's leading edge")
        let text = try XCTUnwrap(nodes(withIdentifier: "assistantTextBlock", under: host.cv).first)
        XCTAssertEqual(text.accessibilityFrame.minX, column, accuracy: 0.6)
        XCTAssertEqual(text.accessibilityFrame.width, 300, accuracy: 0.6, "the block is as wide as the column")
    }

    // MARK: - Hole 2: the assistant block row

    func testH2_BlockRowsCarryTheirKindsIdentifierAndFullWidthLessSixteenEachSide() throws {
        let thinking = AssistantBlock(kind: .thinking, content: "Considering the made-up options.")
        let tool = MLFixture.shell("ls", .success)
        let text = MLFixture.text("A short made-up answer.")
        let reply = MLFixture.assistant([thinking, tool, text])
        host.load([MLFixture.user("A made-up question"), reply])
        let ids = Set(accessibilityNodes(under: host.cv).compactMap { identifier(of: $0) })
        for expected in ["userMessage", "assistantThinkingBlock", "assistantShellBlock", "assistantTextBlock", "assistantFooter",
                         "assistantHeader.\(reply.id.uuidString)", "messageCell.assistantHeader(\(reply.id))",
                         "messageCell.assistantBlock(\(reply.id), \(text.id))", "messageCell.assistantFooter(\(reply.id))"] {
            XCTAssertTrue(ids.contains(expected), "\(expected) in \(ids.sorted())")
        }
        let span = rowSpan
        let node = try XCTUnwrap(nodes(withIdentifier: "assistantTextBlock", under: host.cv).first)
        XCTAssertEqual(node.accessibilityFrame.minX, span.minX + 16, accuracy: 0.6, "16pt from the leading edge")
        XCTAssertEqual(node.accessibilityFrame.maxX, span.maxX - 16, accuracy: 0.6, "16pt from the trailing edge")
        let row = host.cv.convert(try hostFrame(of: .assistantBlock(reply.id, text.id)), to: nil)
        XCTAssertEqual(node.accessibilityFrame.midY, row.midY, accuracy: 1.5, "no padding of the row's own above or below")
    }

    func testH2_BlockViewGetsStopStartTimeAndReadAloudOnlyInTheRightStates() throws {
        let block = MLFixture.shell("ls", .running)
        let message = MLFixture.assistant([block])
        let bridge = CellStateBridgeV2()
        var stops = 0, reads = 0, shots = 0
        var spoken: [String] = []
        let started = Date(timeIntervalSince1970: 42)
        bridge.onStop = { stops += 1 }
        bridge.onReadAloud = { reads += 1 }
        bridge.onSpeakText = { spoken.append($0) }
        bridge.commandStartTime = started

        // Not the active message.
        var inner = try XCTUnwrap(find(AssistantBlockView.self,
                                       in: BridgedAssistantBlockV3(block: block, message: message, bridge: bridge, maxWidth: 0).body))
        XCTAssertTrue(inner.block === block)
        XCTAssertTrue(inner.message === message)
        XCTAssertFalse(inner.isActiveMessage)
        XCTAssertNil(inner.onStop, "Stop is only passed for the active message")
        inner.onReadAloud?()
        XCTAssertEqual(reads, 1, "read aloud is offered when nothing streams")
        inner.onSpeakText?("made up")
        XCTAssertEqual(spoken, ["made up"])
        let copy = try XCTUnwrap(inner.onCopyScreenshot, "the screenshot closure is always passed")
        copy()
        XCTAssertEqual(shots, 0, "without a bridge action it does nothing")
        bridge.onCopyScreenshot = { shots += 1 }
        copy()
        XCTAssertEqual(shots, 1, "the action is looked up when called")
        XCTAssertNotNil(inner.onTapBlank)
        inner.detailBlock = block
        XCTAssertTrue(bridge.detailBlock === block, "the detail binding is the bridge's")
        bridge.detailBlock = nil

        // The active message, streaming.
        bridge.isActiveMessage = true
        bridge.isStreaming = true
        inner = try XCTUnwrap(find(AssistantBlockView.self,
                                   in: BridgedAssistantBlockV3(block: block, message: message, bridge: bridge, maxWidth: 0).body))
        XCTAssertTrue(inner.isActiveMessage)
        inner.onStop?()
        XCTAssertEqual(stops, 1)
        XCTAssertNil(inner.onReadAloud, "the whole-reply replay waits for the stream to end")
        XCTAssertNotNil(inner.onSpeakText, "speaking a selection stays available")
    }

    // MARK: - Hole 3: showing and hiding the usage row

    private func tapBlank(_ block: AssistantBlock, _ message: ChatMessage, _ bridge: CellStateBridgeV2) throws {
        let view = BridgedAssistantBlockV3(block: block, message: message, bridge: bridge, maxWidth: 0)
        let inner = try XCTUnwrap(find(AssistantBlockView.self, in: view.body))
        try XCTUnwrap(inner.onTapBlank)(.zero)
    }

    func testH3_WithoutUsageTheTapDoesNothing() throws {
        let chat = shortChat()
        let bridge = CellStateBridgeV2()
        var posts = 0
        let token = observe(.messageListNeedsResnapshot) { posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        try tapBlank(chat.text, chat.reply, bridge)
        host.settle(0.4)
        XCTAssertFalse(bridge.showUsage)
        XCTAssertFalse(bridge.usageContentVisible)
        XCTAssertEqual(posts, 0)
    }

    func testH3_ShowingAsksForARowAtOnceAndFadesTheContentInAfterwards() throws {
        let chat = shortChat()
        chat.reply.usage = TokenUsage(inputTokens: 1200, outputTokens: 34)
        let bridge = CellStateBridgeV2()
        var seen: [Bool] = []
        let token = observe(.messageListNeedsResnapshot) { seen.append(bridge.showUsage) }
        defer { NotificationCenter.default.removeObserver(token) }
        try tapBlank(chat.text, chat.reply, bridge)
        XCTAssertTrue(bridge.showUsage, "the row is wanted at once")
        XCTAssertEqual(seen, [true], "the list is asked once, synchronously, after the flag is set")
        XCTAssertFalse(bridge.usageContentVisible, "the content is still hidden when the row is asked for")
        host.settle(0.02)
        XCTAssertFalse(bridge.usageContentVisible, "precondition: the fade has not started 20ms in")
        host.settle(0.4)
        XCTAssertTrue(bridge.usageContentVisible, "the content shows shortly after")
        XCTAssertEqual(seen, [true], "nothing more is posted")
    }

    func testH3_HidingFadesTheContentOutFirstAndRemovesTheRowAfterwards() throws {
        let chat = shortChat()
        chat.reply.usage = TokenUsage(inputTokens: 1200, outputTokens: 34)
        let bridge = CellStateBridgeV2()
        bridge.showUsage = true
        bridge.usageContentVisible = true
        var seen: [Bool] = []
        let token = observe(.messageListNeedsResnapshot) { seen.append(bridge.showUsage) }
        defer { NotificationCenter.default.removeObserver(token) }
        try tapBlank(chat.text, chat.reply, bridge)
        XCTAssertFalse(bridge.usageContentVisible, "the content hides at once")
        XCTAssertTrue(bridge.showUsage, "the row stays while its content fades")
        XCTAssertEqual(seen, [], "nothing is posted yet")
        host.settle(0.08)
        XCTAssertTrue(bridge.showUsage, "precondition: still there 80ms in")
        host.settle(0.5)
        XCTAssertFalse(bridge.showUsage)
        XCTAssertEqual(seen, [false], "the list is asked once, after the flag is cleared")
    }

    // MARK: - Hole 4: the footer row

    func testH4_AFooterWithNothingToShowTakesNoSpace() throws {
        let chat = shortChat()
        host.load([chat.user, chat.reply])
        let row = try hostFrame(of: .assistantFooter(chat.reply.id))
        XCTAssertEqual(row.height, 0, accuracy: 0.5)
        XCTAssertEqual(fittedHeight(footer(chat.reply, CellStateBridgeV2())), 0, accuracy: 0.5, "no padding either")
    }

    func testH4_RowsStackEightApartInsideTwoPointsOfPadding() throws {
        func message(error: String? = nil, interrupts: Int = 0, blocks: [AssistantBlock] = [MLFixture.text("x")]) -> ChatMessage {
            let m = MLFixture.assistant(blocks)
            m.error = error
            m.streamInterruptCount = interrupts
            return m
        }
        let plain = CellStateBridgeV2()
        let resuming = CellStateBridgeV2()
        resuming.canResume = true
        let active = CellStateBridgeV2()
        active.isActiveMessage = true

        let error = fittedHeight(footer(message(error: "Made-up failure"), plain))
        let badge = fittedHeight(footer(message(interrupts: 2), plain))
        let resume = fittedHeight(footer(message(), resuming))
        let typing = fittedHeight(footer(message(blocks: []), active))
        for (name, h) in [("error", error), ("badge", badge), ("resume", resume), ("typing", typing)] {
            XCTAssertGreaterThan(h, 12, "\(name) row draws something")
        }
        // Each height above is one row plus 2pt above and below; rows are 8pt apart.
        XCTAssertEqual(fittedHeight(footer(message(error: "Made-up failure", interrupts: 2), plain)),
                       error + badge - 4 + 8, accuracy: 1.0, "error then usage row")
        XCTAssertEqual(fittedHeight(footer(message(interrupts: 2), resuming)),
                       resume + badge - 4 + 8, accuracy: 1.0, "resume then usage row")
        XCTAssertEqual(fittedHeight(footer(message(error: "Made-up failure", interrupts: 2, blocks: []), active)),
                       typing + error + badge - 8 + 16, accuracy: 1.5, "typing, error, usage row")
        // An error hides the resume banner.
        XCTAssertEqual(fittedHeight(footer(message(error: "Made-up failure"), resuming)), error, accuracy: 0.5)
        // The typing line needs the active message.
        XCTAssertEqual(fittedHeight(footer(message(blocks: []), plain)), 0, accuracy: 0.5)
    }

    func testH4_TheFooterReportsAChangeOfShapeAfterDrawingItAndNotTheFirstDraw() throws {
        let message = MLFixture.assistant([MLFixture.text("x")])
        let bridge = CellStateBridgeV2()
        var reports = 0
        bridge.onFooterDrawnShapeChange = { reports += 1 }
        _ = try hostRow(footer(message, bridge))
        XCTAssertEqual(reports, 0, "the first draw is not a change")
        message.error = "Made-up failure"
        host.settle(0.4)
        XCTAssertEqual(reports, 1, "the error banner appearing is one change")
        bridge.autoRetryAttempt = 1
        bridge.autoRetryCountdown = 3
        host.settle(0.3)
        bridge.autoRetryCountdown = 2
        host.settle(0.3)
        XCTAssertEqual(reports, 1, "the retry countdown is not a change of shape")
        message.streamInterruptCount = 1
        host.settle(0.4)
        XCTAssertEqual(reports, 2, "the interrupt badge appearing is one change")
        message.error = nil
        message.streamInterruptCount = 0
        host.settle(0.4)
        XCTAssertEqual(reports, 3, "two rows leaving in one update is one change")
    }

    func testH4_TheFooterCarriesItsIdentifier() throws {
        let message = MLFixture.assistant([MLFixture.text("x")])
        message.error = "Made-up failure"
        let controller = try hostRow(footer(message, CellStateBridgeV2()))
        XCTAssertFalse(nodes(withIdentifier: "assistantFooter", under: controller.view).isEmpty)
    }

    // MARK: - Hole 5: the error banner

    func testH5_TheErrorTextOpensTheWholeErrorAndRetryRunsTheBridgeAction() throws {
        let message = MLFixture.assistant([MLFixture.text("x")])
        message.error = "Made-up failure"
        let bridge = CellStateBridgeV2()
        var shown: [String] = []
        var retries = 0
        bridge.onShowFullError = { shown.append($0) }
        bridge.onRetry = { retries += 1 }
        let controller = try hostRow(footer(message, bridge))
        let text = try XCTUnwrap(node(labelled: "Made-up failure", under: controller.view), "the error text")
        XCTAssertTrue(text.accessibilityTraits.contains(.button))
        XCTAssertEqual(text.accessibilityHint, AppLocalized("Shows the whole error"))
        XCTAssertTrue(text.accessibilityActivate())
        XCTAssertEqual(shown, ["Made-up failure"])
        let retry = try XCTUnwrap(node(labelled: AppLocalized("Retry"), under: controller.view), "the Retry button")
        XCTAssertTrue(retry.accessibilityTraits.contains(.button))
        XCTAssertTrue(retry.accessibilityActivate())
        XCTAssertEqual(retries, 1)
        XCTAssertEqual(shown, ["Made-up failure"], "Retry does not open the error")
    }

    func testH5_DuringAnAutomaticRetryTheCountdownReplacesTheButton() throws {
        let message = MLFixture.assistant([MLFixture.text("x")])
        message.error = "Made-up failure"
        let bridge = CellStateBridgeV2()
        bridge.onRetry = {}
        bridge.autoRetryAttempt = 2
        bridge.autoRetryCountdown = 7
        let controller = try hostRow(footer(message, bridge))
        let total = AIChatViewModel.retryDelays.count
        XCTAssertNotNil(node(labelled: "Retry in 7s (2/\(total))", under: controller.view), "countdown, attempt and total")
        XCTAssertNil(node(labelled: AppLocalized("Retry"), under: controller.view), "no button while counting down")
        bridge.autoRetryAttempt = 0
        host.settle(0.4)
        XCTAssertNotNil(node(labelled: AppLocalized("Retry"), under: controller.view), "the button is back at attempt 0")
        bridge.onRetry = nil
        host.settle(0.4)
        XCTAssertNil(node(labelled: AppLocalized("Retry"), under: controller.view), "no action, no button")
        XCTAssertNotNil(node(labelled: "Made-up failure", under: controller.view), "the error text stays")
    }

    // MARK: - Hole 6: the usage capsule

    func testH6_TheUsageCapsuleShowsTheSummaryAndKeepsItsPlaceWhileHidden() throws {
        let message = MLFixture.assistant([MLFixture.text("x")])
        let usage = TokenUsage(inputTokens: 1200, outputTokens: 34, cacheReadTokens: 15000, latestContextTokens: 999)
        message.usage = usage
        let summary = BridgedAssistantFooterV3.usageSummary(usage)
        XCTAssertEqual(summary, "ctx:999 in:1.2k out:34 cache:15k", "precondition: the kept summary text")
        let shown = CellStateBridgeV2()
        shown.showUsage = true
        shown.usageContentVisible = true
        let controller = try hostRow(footer(message, shown))
        XCTAssertNotNil(node(labelled: summary, under: controller.view), "the summary is the capsule's text")
        let hidden = CellStateBridgeV2()
        hidden.showUsage = true
        let visibleHeight = fittedHeight(footer(message, shown))
        XCTAssertGreaterThan(visibleHeight, 12)
        XCTAssertEqual(fittedHeight(footer(message, hidden)), visibleHeight, accuracy: 0.5,
                       "the capsule takes its room before it fades in")
        let none = MLFixture.assistant([MLFixture.text("x")])
        XCTAssertLessThan(fittedHeight(footer(none, shown)), visibleHeight, "no usage on the message, no capsule")
    }

    // MARK: - Hole 7: a tapped tool block

    private func toolChat(_ list: BareList) throws -> (reply: ChatMessage, tool: AssistantBlock, bridge: CellStateBridgeV2) {
        let tool = MLFixture.shell("ls", .success)
        let reply = MLFixture.assistant([tool, MLFixture.text("A short made-up answer.")])
        list.load([MLFixture.user("A made-up question"), reply])
        let bridge = try XCTUnwrap(list.coordinator.cellBridges[reply.id], "the reply's bridge exists once its rows are shown")
        return (reply, tool, bridge)
    }

    func testH7_ATappedToolBlockOpensTheSheetOnALaterMainTurnAndStaysSet() throws {
        let list = try bare()
        let chat = try toolChat(list)
        XCTAssertNil(list.coordinator.openComputer, "precondition: no computer handler")
        chat.bridge.detailBlock = chat.tool
        XCTAssertNil(list.coordinator.sheetPresenter.sheetData, "not in the same turn")
        list.settle(0.3)
        let data = try XCTUnwrap(list.coordinator.sheetPresenter.sheetData)
        XCTAssertEqual(data.id, chat.tool.id)
        XCTAssertTrue(data.block === chat.tool)
        XCTAssertEqual(data.toolBlocks.map(\.id), [chat.tool.id], "only blocks with a tool status")
        XCTAssertTrue(chat.bridge.detailBlock === chat.tool, "the tap is not cleared on this path")
    }

    func testH7_WithAComputerHandlerTheBlockGoesThereAndTheTapIsCleared() throws {
        let list = try bare()
        let chat = try toolChat(list)
        var opened: [UUID] = []
        chat.bridge.detailBlock = chat.tool
        // Set after the tap, before the delivery: the handler is read when the tap is delivered.
        list.coordinator.openComputer = { opened.append($0) }
        XCTAssertEqual(opened, [], "not in the same turn")
        list.settle(0.3)
        XCTAssertEqual(opened, [chat.tool.id])
        XCTAssertNil(chat.bridge.detailBlock, "the tap is cleared")
        XCTAssertNil(list.coordinator.sheetPresenter.sheetData, "no sheet")
        list.settle(0.2)
        XCTAssertEqual(opened, [chat.tool.id], "clearing the tap does not open anything again")
    }

    // MARK: - Hole 8: a different view model

    func testH8_RebindingMovesTheListToTheNewChatInOneCall() throws {
        let list = try bare()
        let first = MLFixture.conversation(turns: 2)
        list.load(first)
        let lastReply = try XCTUnwrap(first.last)
        XCTAssertEqual(list.coordinator.lastMessageId, lastReply.id, "precondition: the old chat's last reply was noted")
        XCTAssertEqual(list.items.first, .wholeMessage(first[0].id))

        let other = AIChatViewModel()
        let second = MLFixture.conversation(turns: 6)
        for m in second where m.role == .assistant { for b in m.blocks { other.cacheAttributedString(for: b) } }
        other.messages = second
        // Leave the bottom so the flags have something to say about the new, longer chat.
        drag(list.coordinator, list.cv, to: -list.cv.adjustedContentInset.top)
        list.settle(0.3)
        XCTAssertTrue(other.isNearBottom, "precondition: the new view model still has its default flag")

        list.coordinator.rebindViewModelIfNeeded(other)
        XCTAssertTrue(list.coordinator.vm === other)
        XCTAssertEqual(list.items.first, .wholeMessage(second[0].id), "the new chat's rows are applied inside the call")
        XCTAssertEqual(list.items.filter { if case .wholeMessage = $0 { return true }; return false }.count, 6)
        XCTAssertNil(list.coordinator.lastMessageId, "the noted reply is forgotten")
        XCTAssertFalse(other.isNearBottom, "the scroll flags are pushed into the new view model inside the call")
        XCTAssertTrue(list.coordinator.sheetOverlayHost?.rootView.vm === other, "the sheets act on the new chat")
        list.settle(0.5)

        // The old view model no longer drives the list.
        let before = list.items
        list.vm.messages.append(MLFixture.user("Made-up message for the old chat"))
        list.vm.forceScrollToBottom.send()
        list.settle(0.5)
        XCTAssertEqual(list.items, before, "the old chat's messages are ignored")
        XCTAssertFalse(list.coordinator.isNearBottom(), "the old chat's jump is ignored")

        // The new one does.
        let added = MLFixture.user("Made-up message for the new chat")
        other.messages.append(added)
        list.settle(0.5)
        XCTAssertEqual(list.items.last, .wholeMessage(added.id))
        other.forceScrollToBottom.send()
        list.settle(1.2)
        XCTAssertTrue(list.coordinator.isNearBottom(), "the new chat's jump works")
    }

    func testH8_TheSameViewModelIsLeftAlone() throws {
        let list = try bare()
        list.load(MLFixture.conversation(turns: 2))
        let marker = UUID()
        list.coordinator.lastMessageId = marker
        let subscriptions = list.coordinator.subscriptions.count
        let generation = list.coordinator.streamGeneration
        list.coordinator.rebindViewModelIfNeeded(list.vm)
        XCTAssertEqual(list.coordinator.lastMessageId, marker)
        XCTAssertEqual(list.coordinator.subscriptions.count, subscriptions)
        XCTAssertEqual(list.coordinator.streamGeneration, generation, "no snapshot is applied")
    }

    func testH8_RebindingToAChatThatIsStillLoadingWaitsForTheLoad() throws {
        let list = try bare()
        let first = MLFixture.conversation(turns: 2)
        list.load(first)
        let other = AIChatViewModel()
        let second = MLFixture.conversation(turns: 3)
        other.isLoadingSession = true
        other.messages = second
        let before = list.items
        list.coordinator.rebindViewModelIfNeeded(other)
        list.settle(0.4)
        XCTAssertTrue(list.coordinator.vm === other)
        XCTAssertEqual(list.items, before, "nothing is applied while the new chat loads")
        other.isLoadingSession = false
        list.settle(0.6)
        XCTAssertEqual(list.items.first, .wholeMessage(second[0].id), "the load's end applies the new chat")
    }

    // MARK: - Hole 9: resuming after a suspension

    private func streamingChat(_ list: BareList) -> (reply: ChatMessage, text: AssistantBlock) {
        list.load(MLFixture.conversation(turns: 2))
        list.vm.isProcessing = true
        list.vm.messages.append(MLFixture.user("A made-up follow-up"))
        let text = MLFixture.text("Start of a made-up reply.")
        let reply = MLFixture.assistant([text])
        list.vm.messages.append(reply)
        list.settle(0.5)
        return (reply, text)
    }

    func testH9_TheResumeHookAppliesADeferredSnapshotInsideTheCall() throws {
        let list = try bare()
        let chat = streamingChat(list)
        list.vm.setStreamingUIUpdatesSuspended(true)
        let tool = MLFixture.shell("ls", .success)
        chat.reply.blocks.append(tool)
        list.settle(0.3)
        XCTAssertTrue(list.coordinator.hasPendingSnapshot, "precondition: the new block was deferred")
        XCTAssertFalse(list.items.contains(.assistantBlock(chat.reply.id, tool.id)), "precondition: its row is not shown")
        let hook = try XCTUnwrap(list.vm.onStreamingUIUpdatesResumed, "the list installs the hook")
        hook()
        XCTAssertTrue(list.items.contains(.assistantBlock(chat.reply.id, tool.id)), "applied synchronously on the main thread")
        XCTAssertFalse(list.coordinator.hasPendingSnapshot)
        let generation = list.coordinator.streamGeneration
        hook()
        XCTAssertEqual(list.coordinator.streamGeneration, generation, "with nothing pending the hook does nothing")
        list.vm.setStreamingUIUpdatesSuspended(false)
    }

    func testH9_AnyPublishAfterTheSuspensionEndedAppliesItOnTheNextMainTurn() throws {
        let list = try bare()
        let chat = streamingChat(list)
        // Suspend and resume by the flag alone, so only the publish subscription can notice.
        list.vm.streamingUIUpdatesSuspended = true
        list.vm.objectWillChange.send()
        list.settle(0.2)
        XCTAssertTrue(list.coordinator.lastSuspendedValue, "precondition: the suspension was seen at a publish")
        let tool = MLFixture.shell("ls", .success)
        chat.reply.blocks.append(tool)
        list.settle(0.3)
        XCTAssertTrue(list.coordinator.hasPendingSnapshot, "precondition: the new block was deferred")

        // Still suspended: a publish changes nothing.
        list.vm.objectWillChange.send()
        list.settle(0.2)
        XCTAssertTrue(list.coordinator.hasPendingSnapshot, "still deferred while suspended")
        XCTAssertFalse(list.items.contains(.assistantBlock(chat.reply.id, tool.id)))

        list.vm.streamingUIUpdatesSuspended = false
        XCTAssertFalse(list.items.contains(.assistantBlock(chat.reply.id, tool.id)), "the flag alone applies nothing")
        list.vm.objectWillChange.send()
        XCTAssertFalse(list.items.contains(.assistantBlock(chat.reply.id, tool.id)), "not inside the publish")
        list.settle(0.2)
        XCTAssertTrue(list.items.contains(.assistantBlock(chat.reply.id, tool.id)), "applied on a later main turn")
        XCTAssertFalse(list.coordinator.hasPendingSnapshot)
        XCTAssertFalse(list.coordinator.lastSuspendedValue)
    }

    // MARK: - Hole 10: observers installed with the first snapshot

    private func loadLongHostChat() -> [ChatMessage] {
        let messages = MLFixture.conversation(turns: 8)
        host.load(messages)
        return messages
    }

    private func assertAllMeasured(file: StaticString = #filePath, line: UInt = #line) {
        for i in host.items.indices where !host.items[i].isFooter {
            XCTAssertNotNil(host.layout.cachedHeight(at: i), "precondition: row \(i) was measured", file: file, line: line)
        }
    }

    func testH10_ObserversAppearWithTheFirstSnapshotAndAreInstalledOnce() throws {
        let fresh = CollectionViewMessageListV3.Coordinator()
        XCTAssertNil(fresh.attachmentSizeChangedSub, "a coordinator starts without them")
        XCTAssertNil(fresh.attachMountSub)
        XCTAssertNil(fresh.thinkingToggleSub)
        fresh.installRowObserversIfNeeded()
        XCTAssertNotNil(fresh.attachmentSizeChangedSub, "the call needs no list or view model")
        XCTAssertNotNil(fresh.attachMountSub)
        XCTAssertNotNil(fresh.thinkingToggleSub)

        let list = try bare()
        list.load(MLFixture.conversation(turns: 1))
        let size = try XCTUnwrap(list.coordinator.attachmentSizeChangedSub)
        let mount = try XCTUnwrap(list.coordinator.attachMountSub)
        let thinking = try XCTUnwrap(list.coordinator.thinkingToggleSub)
        list.coordinator.installRowObserversIfNeeded()
        list.coordinator.rebindViewModelIfNeeded(AIChatViewModel())
        list.settle(0.2)
        XCTAssertTrue(list.coordinator.attachmentSizeChangedSub === size, "kept across calls and a rebind")
        XCTAssertTrue(list.coordinator.attachMountSub === mount)
        XCTAssertTrue(list.coordinator.thinkingToggleSub === thinking)
    }

    func testH10_AttachmentSizeChangesForgetEveryRowsHeightOnALaterTurnAndKeepTheBottom() throws {
        _ = loadLongHostChat()
        assertAllMeasured()
        XCTAssertTrue(host.atBottom, "precondition: at the bottom")
        NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: "made-up-a.png")
        NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: nil)
        NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: "made-up-b.png")
        XCTAssertNotNil(host.layout.cachedHeight(at: 0), "nothing happens inside the post")
        XCTAssertTrue(host.coordinator.pendingAttachmentSizeUrls.isEmpty, "the notification itself arrives a turn later")
        host.settle(0.5)
        host.quiesce()
        XCTAssertNil(host.layout.cachedHeight(at: 0), "an off-screen row's measured height was forgotten")
        XCTAssertNil(host.layout.cachedHeight(at: 1))
        XCTAssertTrue(host.coordinator.pendingAttachmentSizeUrls.isEmpty, "the batch was taken")
        XCTAssertFalse(host.coordinator.attachmentSizeRefreshScheduled)
        XCTAssertTrue(host.atBottom, "a reader at the bottom stays there")
    }

    /// Fixed after the rewrite (known bug 1): the refresh's line counts the sources and names none.
    func testH10_TheAttachmentRefreshLogsNoSource() throws {
        _ = loadLongHostChat()
        let tap = LogTap()
        defer { tap.stop() }
        NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: "senko://workspace/zebra-private-photo.png")
        host.settle(0.5)
        let lines = tap.lines.filter { $0.contains("[AttachmentSize] coalesced") }
        XCTAssertFalse(lines.isEmpty, "the refresh was logged")
        XCTAssertFalse(lines.contains { $0.contains("zebra") || $0.contains("photo.png") }, "\(lines)")
    }

    func testH10_MountedAttachmentsForgetOnlyThatUserRow() throws {
        let messages = loadLongHostChat()
        assertAllMeasured()
        let target = try index(of: .wholeMessage(messages[0].id), in: host.items)
        let other = try index(of: .wholeMessage(messages[2].id), in: host.items)
        XCTAssertNil(host.cv.cellForItem(at: IndexPath(item: target, section: 0)), "precondition: the row is off screen")
        NotificationCenter.default.post(name: .senkoUserAttachmentsMounted, object: "not an id")
        NotificationCenter.default.post(name: .senkoUserAttachmentsMounted, object: UUID())
        host.settle(0.3)
        XCTAssertNotNil(host.layout.cachedHeight(at: target), "a non-id object and an unknown id change nothing")
        NotificationCenter.default.post(name: .senkoUserAttachmentsMounted, object: messages[0].id)
        XCTAssertNotNil(host.layout.cachedHeight(at: target), "not inside the post")
        host.settle(0.3)
        XCTAssertNil(host.layout.cachedHeight(at: target), "that row's measured height was forgotten")
        XCTAssertNotNil(host.layout.cachedHeight(at: other), "other rows keep theirs")
    }

    func testH10_AThinkingToggleForgetsOnlyThatBlocksRow() throws {
        let messages = loadLongHostChat()
        assertAllMeasured()
        let block = messages[1].blocks[0]
        let target = try index(of: .assistantBlock(messages[1].id, block.id), in: host.items)
        let other = try index(of: .assistantBlock(messages[3].id, messages[3].blocks[0].id), in: host.items)
        XCTAssertNil(host.cv.cellForItem(at: IndexPath(item: target, section: 0)), "precondition: the row is off screen")
        NotificationCenter.default.post(name: .thinkingBlockToggled, object: "not an id")
        host.settle(0.3)
        XCTAssertNotNil(host.layout.cachedHeight(at: target), "a non-id object changes nothing")
        NotificationCenter.default.post(name: .thinkingBlockToggled, object: block.id)
        XCTAssertNotNil(host.layout.cachedHeight(at: target), "not inside the post")
        host.settle(0.3)
        XCTAssertNil(host.layout.cachedHeight(at: target), "that row's measured height was forgotten")
        XCTAssertNotNil(host.layout.cachedHeight(at: other), "other rows keep theirs")
    }

    // MARK: - Hole 11: re-measuring the visible rows

    /// Makes both height layers of a row wrong: the layout's measured height
    /// and, when the row is on screen, the height its cell answers with.
    private func plantHeight(_ height: CGFloat, atRow i: Int) throws {
        let layout = host.layout
        let path = IndexPath(item: i, section: 0)
        let original = try XCTUnwrap(layout.layoutAttributesForItem(at: path)).copy() as! UICollectionViewLayoutAttributes
        let preferred = original.copy() as! UICollectionViewLayoutAttributes
        preferred.size.height = height
        if let cell = host.cv.cellForItem(at: path) as? SelfSizingCell {
            cell.clearCachedHeight()
            cell.seedMeasuredHeight(height, width: original.size.width)
        }
        XCTAssertTrue(layout.shouldInvalidateLayout(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original))
        layout.invalidateLayout(with: layout.invalidationContext(forPreferredLayoutAttributes: preferred,
                                                                  withOriginalAttributes: original))
    }

    func testH11_RemeasuringCorrectsWrongHeightsOfVisibleRowsOnly() throws {
        let messages = loadLongHostChat()
        assertAllMeasured()
        let reply = try XCTUnwrap(messages.last)
        let onScreen = try index(of: .assistantBlock(reply.id, reply.blocks[0].id), in: host.items)
        let offScreen = try index(of: .assistantBlock(messages[1].id, messages[1].blocks[0].id), in: host.items)
        XCTAssertNotNil(host.cv.cellForItem(at: IndexPath(item: onScreen, section: 0)), "precondition: the last block is on screen")
        XCTAssertNil(host.cv.cellForItem(at: IndexPath(item: offScreen, section: 0)), "precondition: the first reply is off screen")
        let real = try XCTUnwrap(host.layout.cachedHeight(at: onScreen))
        let realOff = try XCTUnwrap(host.layout.cachedHeight(at: offScreen))
        try plantHeight(real + 100, atRow: onScreen)
        try plantHeight(realOff + 100, atRow: offScreen)
        host.settle(0.6)
        host.quiesce()
        XCTAssertEqual(try XCTUnwrap(host.layout.cachedHeight(at: onScreen)), real + 100, accuracy: 0.6,
                       "precondition: nothing corrects the visible row by itself")
        XCTAssertEqual(try XCTUnwrap(host.layout.cachedHeight(at: offScreen)), realOff + 100, accuracy: 0.6, "precondition")

        host.coordinator.remeasureVisibleCells(reason: "test")
        host.settle(0.6)
        host.quiesce()
        XCTAssertEqual(try XCTUnwrap(host.layout.cachedHeight(at: onScreen)), real, accuracy: 0.6,
                       "the visible row was measured from scratch")
        XCTAssertEqual(try XCTUnwrap(host.layout.cachedHeight(at: offScreen)), realOff + 100, accuracy: 0.6,
                       "the off-screen row was not touched")
        XCTAssertTrue(host.atBottom, "a reader at the bottom stays there")
    }

    // MARK: - Hole 12: following the reply that streams

    func testH12_ANewBlockOnTheStreamingReplyAddsItsRowOnALaterMainTurn() throws {
        let list = try bare()
        let chat = streamingChat(list)
        XCTAssertEqual(list.coordinator.lastMessageId, chat.reply.id, "precondition: the reply is followed")
        XCTAssertNotNil(list.coordinator.lastMessageBlockCountSub)
        let tool = MLFixture.shell("ls", .running)
        let count = list.items.count
        chat.reply.blocks.append(tool)
        XCTAssertEqual(list.items.count, count, "not inside the change")
        list.settle(0.3)
        XCTAssertTrue(list.items.contains(.assistantBlock(chat.reply.id, tool.id)))
    }

    func testH12_TheSameNumberOfBlocksAppliesNothingEvenWhenTheBlocksDiffer() throws {
        let list = try bare()
        let chat = streamingChat(list)
        let generation = list.coordinator.streamGeneration
        chat.reply.blocks = chat.reply.blocks
        list.settle(0.3)
        XCTAssertEqual(list.coordinator.streamGeneration, generation, "the same blocks again: no snapshot")
        let replacement = MLFixture.text("A different made-up block.")
        chat.reply.blocks = [replacement]
        list.settle(0.3)
        XCTAssertEqual(list.coordinator.streamGeneration, generation, "one block replaced by another: still no snapshot")
        XCTAssertTrue(list.items.contains(.assistantBlock(chat.reply.id, chat.text.id)), "the list still shows the old row")
        chat.reply.blocks.append(MLFixture.shell("ls", .running))
        list.settle(0.3)
        XCTAssertGreaterThan(list.coordinator.streamGeneration, generation, "a change of count does apply")
        XCTAssertTrue(list.items.contains(.assistantBlock(chat.reply.id, replacement.id)))
    }

    func testH12_WhileSuspendedANewBlockIsOnlyRecorded() throws {
        let list = try bare()
        let chat = streamingChat(list)
        list.vm.setStreamingUIUpdatesSuspended(true)
        XCTAssertFalse(list.coordinator.hasPendingSnapshot, "precondition")
        let generation = list.coordinator.streamGeneration
        let tool = MLFixture.shell("ls", .running)
        chat.reply.blocks.append(tool)
        list.settle(0.3)
        XCTAssertTrue(list.coordinator.hasPendingSnapshot)
        XCTAssertEqual(list.coordinator.streamGeneration, generation, "no snapshot")
        XCTAssertFalse(list.items.contains(.assistantBlock(chat.reply.id, tool.id)))
        list.vm.setStreamingUIUpdatesSuspended(false)
    }

    func testH12_AReplyIsOnlyFollowedWhileATurnRunsAndAgainWhenOneStarts() throws {
        let list = try bare()
        let messages = MLFixture.conversation(turns: 2)
        list.load(messages)
        let reply = try XCTUnwrap(messages.last)
        XCTAssertEqual(list.coordinator.lastMessageId, reply.id, "the reply is noted even when nothing runs")
        let generation = list.coordinator.streamGeneration
        let first = MLFixture.shell("one", .success)
        reply.blocks.append(first)
        list.settle(0.3)
        XCTAssertEqual(list.coordinator.streamGeneration, generation, "not followed: a new block applies nothing")
        XCTAssertFalse(list.items.contains(.assistantBlock(reply.id, first.id)))

        // A turn starts on the same reply (retry, resume): it is followed from now on.
        list.vm.isProcessing = true
        list.settle(0.3)
        let second = MLFixture.shell("two", .running)
        reply.blocks.append(second)
        list.settle(0.3)
        XCTAssertTrue(list.items.contains(.assistantBlock(reply.id, second.id)))
        XCTAssertTrue(list.items.contains(.assistantBlock(reply.id, first.id)), "the snapshot is built from all its blocks")
    }

    func testH12_TheSameReplyIsNotSubscribedTwice() throws {
        let list = try bare()
        let chat = streamingChat(list)
        let content = try XCTUnwrap(list.coordinator.lastMessageSub)
        let count = try XCTUnwrap(list.coordinator.lastMessageBlockCountSub)
        list.coordinator.followLatestReply(chat.reply)
        list.coordinator.followLatestReply(nil)
        XCTAssertTrue(list.coordinator.lastMessageSub === content)
        XCTAssertTrue(list.coordinator.lastMessageBlockCountSub === count)
        XCTAssertEqual(list.coordinator.lastMessageId, chat.reply.id)
    }

    func testH12_TheFirstChangeAfterTheTurnEndedStopsTheFollowing() throws {
        let list = try bare()
        let chat = streamingChat(list)
        XCTAssertNotNil(list.coordinator.lastMessageSub, "precondition: followed")
        list.vm.isProcessing = false
        list.settle(0.2)
        XCTAssertNotNil(list.coordinator.lastMessageSub, "the end of the turn alone does not stop it")
        chat.reply.objectWillChange.send()
        XCTAssertNotNil(list.coordinator.lastMessageSub, "not inside the change")
        list.settle(0.2)
        XCTAssertNil(list.coordinator.lastMessageSub, "the next change of the reply ends both subscriptions")
        XCTAssertNil(list.coordinator.lastMessageBlockCountSub)
        let generation = list.coordinator.streamGeneration
        chat.reply.blocks.append(MLFixture.shell("late", .success))
        list.settle(0.3)
        XCTAssertEqual(list.coordinator.streamGeneration, generation, "later blocks apply nothing")
    }

    // MARK: - Hole 13: re-flowing for streamed content

    func testH13_TheFirstCallRunsAtOnceAndCallsInsideTheIntervalShareOneTrailingPass() throws {
        let list = try bare()
        _ = streamingChat(list)
        list.settle(0.4)
        XCTAssertEqual(list.coordinator.scrollMode, .autoScrolling, "precondition: following")
        XCTAssertNil(list.coordinator.pendingStreamingLayout, "precondition: nothing waiting")

        list.coordinator.lastStreamingLayoutTime = .distantPast
        list.coordinator.flushStreamingLayout()
        XCTAssertLessThan(Date().timeIntervalSince(list.coordinator.lastStreamingLayoutTime), 0.05, "ran inside the call")
        XCTAssertNil(list.coordinator.pendingStreamingLayout)

        let stamp = list.coordinator.lastStreamingLayoutTime
        list.coordinator.flushStreamingLayout()
        let waiting = try XCTUnwrap(list.coordinator.pendingStreamingLayout, "a call inside 100ms waits")
        XCTAssertEqual(list.coordinator.lastStreamingLayoutTime, stamp, "and does not run now")
        list.coordinator.flushStreamingLayout()
        XCTAssertTrue(list.coordinator.pendingStreamingLayout === waiting, "further calls share the one waiting pass")
        list.settle(0.35)
        XCTAssertNil(list.coordinator.pendingStreamingLayout, "the trailing pass ran")
        XCTAssertGreaterThan(list.coordinator.lastStreamingLayoutTime, stamp)

        // A call after the interval cancels a waiting pass and runs now.
        list.coordinator.flushStreamingLayout()
        list.coordinator.flushStreamingLayout()
        let stale = try XCTUnwrap(list.coordinator.pendingStreamingLayout)
        list.coordinator.lastStreamingLayoutTime = .distantPast
        list.coordinator.flushStreamingLayout()
        XCTAssertTrue(stale.isCancelled)
        XCTAssertNil(list.coordinator.pendingStreamingLayout)
    }

    func testH13_WhileBrowsingTheIntervalIsThreeSeconds() throws {
        let list = try bare()
        _ = streamingChat(list)
        list.coordinator.scrollMode = .userBrowsing
        let stamp = Date().addingTimeInterval(-1)
        list.coordinator.lastStreamingLayoutTime = stamp
        list.coordinator.flushStreamingLayout()
        XCTAssertNotNil(list.coordinator.pendingStreamingLayout, "one second after the last pass is still inside the interval")
        list.settle(1.0)
        XCTAssertNotNil(list.coordinator.pendingStreamingLayout, "precondition: 1s later it has not run (it would after 100ms when following)")
        XCTAssertEqual(list.coordinator.lastStreamingLayoutTime, stamp)
        list.settle(2.4)
        XCTAssertNil(list.coordinator.pendingStreamingLayout, "it runs three seconds after the call")
        XCTAssertGreaterThan(list.coordinator.lastStreamingLayoutTime, stamp)
        list.coordinator.scrollMode = .autoScrolling
    }

    func testH13_ADeferredSnapshotIsAppliedFirstEvenWhenThePassWaits() throws {
        let list = try bare()
        let chat = streamingChat(list)
        list.vm.setStreamingUIUpdatesSuspended(true)
        let tool = MLFixture.shell("ls", .running)
        chat.reply.blocks.append(tool)
        list.settle(0.3)
        XCTAssertTrue(list.coordinator.hasPendingSnapshot, "precondition: deferred")
        list.coordinator.lastStreamingLayoutTime = Date()
        list.coordinator.flushStreamingLayout()
        XCTAssertTrue(list.items.contains(.assistantBlock(chat.reply.id, tool.id)), "applied inside the call")
        XCTAssertNotNil(list.coordinator.pendingStreamingLayout, "precondition: the layout pass itself waited")
        list.vm.setStreamingUIUpdatesSuspended(false)
    }

    // MARK: - Hole 14: scrolling to the last row

    func testH14_ScrollToLastItemShowsTheEndAndLeavesTheModeAlone() throws {
        _ = loadLongHostChat()
        dragHost(to: 100)
        XCTAssertEqual(host.cv.contentOffset.y, 100, accuracy: 0.5, "precondition: scrolled up")
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "precondition: browsing")
        host.coordinator.scrollToLastItem()
        host.cv.layoutIfNeeded()
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 1.0, "the last row rests on the bottom inset")
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "the mode is not changed")
    }

    func testH14_AnEmptyListIsLeftAlone() throws {
        let list = try bare()
        let offset = list.cv.contentOffset.y
        list.coordinator.scrollToLastItem()
        list.coordinator.scrollToLastItem(animated: true)
        list.settle(0.2)
        XCTAssertEqual(list.cv.contentOffset.y, offset)
    }

    // MARK: - Hole 15: landing on the bottom

    func testH15_APlainJumpLandsAndPublishesInsideTheCall() throws {
        _ = loadLongHostChat()
        dragHost(to: 100)
        XCTAssertFalse(host.vm.isNearBottom, "precondition: scrolled up, flag published")
        host.coordinator.scrollToBottomNow()
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.5)
        XCTAssertTrue(host.vm.isNearBottom, "the flag is published inside the call")
    }

    func testH15_APlainJumpDoesNotMarkAnAnimation() throws {
        _ = loadLongHostChat()
        dragHost(to: 100)
        host.coordinator.isAnimatingScrollToBottom = false
        host.coordinator.scrollToBottomNow()
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.5, "precondition: it jumped")
        XCTAssertFalse(host.coordinator.isAnimatingScrollToBottom)
    }

    /// Fixed after the rewrite (known bug 11): a jump with nowhere to go is not marked as animating.
    func testH15_AnAnimatedJumpThatHasNowhereToGoIsNotLeftMarked() throws {
        _ = loadLongHostChat()
        host.coordinator.isAnimatingScrollToBottom = false
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.01, "precondition: exactly on the bottom")
        host.coordinator.scrollToBottomNow(animated: true)
        host.settle(1.2)
        XCTAssertFalse(host.coordinator.isAnimatingScrollToBottom, "no animation runs, so no mark is left behind")
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.5)
    }

    func testH15_AnAnimatedJumpIsMarkedUntilItsAnimationEnds() throws {
        _ = loadLongHostChat()
        dragHost(to: 100)
        XCTAssertFalse(host.vm.isNearBottom, "precondition: scrolled up")
        host.coordinator.scrollToBottomNow(animated: true)
        XCTAssertTrue(host.coordinator.isAnimatingScrollToBottom, "marked inside the call")
        XCTAssertLessThan(host.cv.contentOffset.y, host.maxOffset - 100, "precondition: the animation has not arrived yet")
        host.settle(1.2)
        host.quiesce()
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.5)
        XCTAssertFalse(host.coordinator.isAnimatingScrollToBottom, "cleared when the animation ends")
        XCTAssertTrue(host.vm.isNearBottom)
    }

    // MARK: - Hole 16: the previous user turn

    func testH16_WithoutUserTurnsTheJumpGoesToTheTop() throws {
        let replies = (0..<6).map { i in
            MLFixture.assistant([MLFixture.text("Made-up reply \(i). " + MLFixture.paragraph + MLFixture.paragraph)])
        }
        host.load(replies)
        dragHost(to: host.maxOffset - 40)
        XCTAssertGreaterThan(host.cv.contentOffset.y, 200, "precondition: well below the top")
        host.coordinator.scrollToPreviousUserTurn(animated: false)
        host.settle(0.3)
        XCTAssertEqual(host.cv.contentOffset.y, -host.cv.adjustedContentInset.top, accuracy: 1.0, "the first row at the top")
        XCTAssertNil(host.coordinator.lastJumpedUserId)
    }

    func testH16_EachCallLandsOnAUserMessageOneTurnFurtherBack() throws {
        let messages = loadLongHostChat()
        let users = messages.filter { $0.role == .user }.map(\.id)
        dragHost(to: host.maxOffset - 30)
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "precondition: browsing")
        XCTAssertNil(host.coordinator.lastJumpedUserId, "precondition: no walk in progress")

        host.coordinator.scrollToPreviousUserTurn(animated: false)
        host.settle(0.4)
        let first = try XCTUnwrap(host.coordinator.lastJumpedUserId, "the landing is remembered")
        let position = try XCTUnwrap(users.firstIndex(of: first))
        XCTAssertGreaterThan(position, 0, "precondition: there is an earlier turn to walk to")
        XCTAssertEqual(try XCTUnwrap(host.screenY(of: .wholeMessage(first))), host.cv.adjustedContentInset.top, accuracy: 1.5,
                       "that user message is at the top of the visible area")

        host.coordinator.scrollToPreviousUserTurn(animated: false)
        host.settle(0.4)
        XCTAssertEqual(host.coordinator.lastJumpedUserId, users[position - 1], "one turn further back")
        XCTAssertEqual(try XCTUnwrap(host.screenY(of: .wholeMessage(users[position - 1]))), host.cv.adjustedContentInset.top,
                       accuracy: 1.5)
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "the mode is not changed")
    }

    func testH16_ATargetThatIsNotInTheListChangesNothing() throws {
        let messages = loadLongHostChat()
        dragHost(to: 300)
        // Other messages arrive while a load is announced: the list keeps its rows, the view model has new ones.
        host.vm.isLoadingSession = true
        host.vm.messages = MLFixture.conversation(turns: 2)
        host.settle(0.3)
        XCTAssertEqual(host.items.first, .wholeMessage(messages[0].id), "precondition: the list still shows the old rows")
        let offset = host.cv.contentOffset.y
        host.coordinator.scrollToPreviousUserTurn(animated: false)
        host.settle(0.3)
        XCTAssertNil(host.coordinator.lastJumpedUserId, "nothing is remembered")
        XCTAssertEqual(host.cv.contentOffset.y, offset, accuracy: 0.5, "nothing moves")
        host.vm.messages = messages
        host.vm.isLoadingSession = false
        host.settle(0.5)
    }

    // MARK: - Holes 17 and 18, RF3: releasing the list after a drag

    /// Holds back a 50pt shrink of a measured row above the viewport, as a
    /// cell re-measuring during a drag would.
    private func deferShrink(ofRow i: Int, by amount: CGFloat) throws {
        let layout = host.layout
        XCTAssertTrue(layout.deferSelfSizing, "precondition: a drag is in progress")
        let original = try XCTUnwrap(layout.layoutAttributesForItem(at: IndexPath(item: i, section: 0)))
            .copy() as! UICollectionViewLayoutAttributes
        XCTAssertNotNil(layout.cachedHeight(at: i), "precondition: the row was measured")
        let preferred = original.copy() as! UICollectionViewLayoutAttributes
        preferred.size.height = original.size.height - amount
        XCTAssertFalse(layout.shouldInvalidateLayout(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original),
                       "a shrink during a drag is held back")
        XCTAssertEqual(layout.deferredHeightCount, 1, "precondition: one height is held back")
    }

    /// Fixed after the rewrite (known bug 5): the rows the reader was looking at stay where they were.
    func testH17_RF3_AHeightHeldBackAboveAReaderIsAppliedOnReleaseAndTheReadRowsStayPut() throws {
        let messages = loadLongHostChat()
        let coordinator = host.coordinator, cv = host.cv
        let anchor = MessageListItem.wholeMessage(messages[6].id)
        coordinator.scrollViewWillBeginDragging(cv)
        cv.contentOffset.y = try hostFrame(of: anchor).minY - 150
        coordinator.scrollViewDidScroll(cv)
        host.settle(0.3)
        let offset = cv.contentOffset.y
        XCTAssertLessThan(offset, host.maxOffset - 200, "precondition: scrolled up, away from the bottom")
        XCTAssertTrue(host.vm.streamingUIUpdatesSuspended, "precondition: streaming updates are held during the drag")
        let above = try index(of: .assistantBlock(messages[1].id, messages[1].blocks[0].id), in: host.items)
        let aboveFrame = try XCTUnwrap(host.layout.layoutAttributesForItem(at: IndexPath(item: above, section: 0))).frame
        XCTAssertLessThan(aboveFrame.maxY, offset, "precondition: that row is above the viewport")
        try deferShrink(ofRow: above, by: 50)
        let content = cv.contentSize.height
        let screenBefore = try XCTUnwrap(host.screenY(of: anchor))
        XCTAssertEqual(try hostFrame(of: .assistantBlock(messages[1].id, messages[1].blocks[0].id)).height,
                       aboveFrame.height, accuracy: 0.5, "precondition: the row still has its old height")

        coordinator.scrollViewDidEndDragging(cv, willDecelerate: false)
        XCTAssertTrue(coordinator.settleJustFinished, "hole 18: marked inside the call")
        host.settle(0.2)
        XCTAssertEqual(host.layout.deferredHeightCount, 0, "the held height was applied")
        XCTAssertEqual(cv.contentSize.height, content - 50, accuracy: 1.0, "the content is 50pt shorter")
        XCTAssertEqual(coordinator.scrollMode, .userBrowsing)
        XCTAssertEqual(cv.contentOffset.y, offset - 50, accuracy: 1.0, "the offset follows the shrink above")
        XCTAssertEqual(try XCTUnwrap(host.screenY(of: anchor)), screenBefore, accuracy: 1.0,
                       "the rows the reader was looking at do not move")
        XCTAssertFalse(host.layout.deferSelfSizing)
        XCTAssertFalse(host.layout.suppressContentOffsetAdjustment, "corrections are allowed again")
        XCTAssertFalse(coordinator.isFlushing)
        XCTAssertFalse(host.vm.streamingUIUpdatesSuspended, "streaming updates resume")
    }

    func testH17_RF3_ReleasedFlushWithTheBottomTheListFollowsAgainAndStaysOnTheBottom() throws {
        let messages = loadLongHostChat()
        let coordinator = host.coordinator, cv = host.cv
        coordinator.scrollViewWillBeginDragging(cv)
        cv.contentOffset.y = host.maxOffset - 300
        coordinator.scrollViewDidScroll(cv)
        host.settle(0.2)
        XCTAssertEqual(coordinator.scrollMode, .userBrowsing, "precondition: the drag stopped the following")
        let above = try index(of: .assistantBlock(messages[1].id, messages[1].blocks[0].id), in: host.items)
        try deferShrink(ofRow: above, by: 50)
        cv.contentOffset.y = host.maxOffset
        coordinator.scrollViewDidScroll(cv)
        let content = cv.contentSize.height
        coordinator.scrollViewDidEndDragging(cv, willDecelerate: false)
        XCTAssertEqual(coordinator.scrollMode, .autoScrolling, "within 4pt of the bottom the list follows again")
        host.settle(0.5)
        host.quiesce()
        XCTAssertEqual(cv.contentSize.height, content - 50, accuracy: 1.0, "precondition: the held height was applied")
        XCTAssertEqual(cv.contentOffset.y, host.maxOffset, accuracy: 0.5, "still resting on the bottom")
        XCTAssertTrue(host.vm.isNearBottom)
    }

    func testH17_RF3_ReleasedTenPointsAboveTheBottomTheListKeepsBrowsing() throws {
        _ = loadLongHostChat()
        dragHost(to: host.maxOffset - 10)
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "10pt is outside the 4pt needed to follow again")
        XCTAssertTrue(host.vm.isNearBottom, "but inside the 20pt that count as the bottom")
        dragHost(to: host.maxOffset - 3)
        XCTAssertEqual(host.coordinator.scrollMode, .autoScrolling)
        dragHost(to: host.maxOffset - 30)
        XCTAssertFalse(host.vm.isNearBottom, "30pt up is not the bottom: the jump control shows")
    }

    func testH18_TheJustSettledMarkLastsHalfASecond() throws {
        _ = loadLongHostChat()
        let coordinator = host.coordinator, cv = host.cv
        coordinator.scrollViewWillBeginDragging(cv)
        cv.contentOffset.y = 200
        coordinator.scrollViewDidScroll(cv)
        XCTAssertFalse(coordinator.settleJustFinished, "precondition")
        coordinator.scrollViewDidEndDragging(cv, willDecelerate: false)
        XCTAssertTrue(coordinator.settleJustFinished)
        host.settle(0.3)
        XCTAssertTrue(coordinator.settleJustFinished, "still set after 0.3s")
        host.settle(0.5)
        XCTAssertFalse(coordinator.settleJustFinished, "cleared after 0.5s")
    }

    /// Fixed after the rewrite (known bug 7): a second settle within half a second keeps its own half second.
    func testH18_ASecondSettleKeepsItsMarkForItsOwnHalfSecond() throws {
        _ = loadLongHostChat()
        let coordinator = host.coordinator, cv = host.cv
        coordinator.scrollViewWillBeginDragging(cv)
        cv.contentOffset.y = 200
        coordinator.scrollViewDidScroll(cv)
        coordinator.scrollViewDidEndDragging(cv, willDecelerate: false)
        host.settle(0.3)
        coordinator.scrollViewWillBeginDragging(cv)
        cv.contentOffset.y = 220
        coordinator.scrollViewDidScroll(cv)
        coordinator.scrollViewDidEndDragging(cv, willDecelerate: false)
        host.settle(0.3)
        XCTAssertTrue(coordinator.settleJustFinished, "0.3 s after the second settle, its mark is still there")
        host.settle(0.4)
        XCTAssertFalse(coordinator.settleJustFinished, "cleared 0.5 s after the second settle")
    }

    // MARK: - Hole 19: deceleration diagnostics

    private final class DeceleratingScrollView: UIScrollView {
        var reportsDecelerating = true
        override var isDecelerating: Bool { reportsDecelerating }
    }

    func testH19_SlowGapsBetweenScrollCallbacksAreCountedDuringADeceleration() throws {
        #if DEBUG
        let list = try bare()
        list.load(MLFixture.conversation(turns: 2))
        let coordinator = list.coordinator
        let scroll = DeceleratingScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        // No deceleration announced: nothing is counted.
        coordinator.scrollViewDidScroll(scroll)
        XCTAssertEqual(coordinator.decelFrameCount, 0)
        coordinator.scrollViewWillBeginDecelerating(scroll)
        XCTAssertGreaterThan(coordinator.decelStartTime, 0, "precondition: a deceleration is announced")
        coordinator.scrollViewDidScroll(scroll)
        XCTAssertEqual(coordinator.decelFrameCount, 1)
        XCTAssertEqual(coordinator.decelSlowFrameCount, 0, "a callback right away is not slow")
        Thread.sleep(forTimeInterval: 0.06)
        coordinator.scrollViewDidScroll(scroll)
        XCTAssertEqual(coordinator.decelFrameCount, 2)
        XCTAssertEqual(coordinator.decelSlowFrameCount, 1, "a 60ms gap is over the 32ms limit")
        coordinator.scrollViewDidScroll(scroll)
        XCTAssertEqual(coordinator.decelFrameCount, 3)
        XCTAssertEqual(coordinator.decelSlowFrameCount, 1, "the gap is measured from the previous callback")
        scroll.reportsDecelerating = false
        coordinator.scrollViewDidScroll(scroll)
        XCTAssertEqual(coordinator.decelFrameCount, 3, "nothing is counted when the view is not decelerating")
        coordinator.scrollViewDidEndDecelerating(scroll)
        list.settle(0.2)
        #else
        throw XCTSkip("the counters only exist in DEBUG builds")
        #endif
    }

    // MARK: - Hole 20: no selection in a screenshot

    func testH20_ATurnScreenshotLeavesNoTextSelected() throws {
        let chat = shortChat()
        host.load([chat.user, chat.reply])
        let views = SelfSizingCell.subtree(of: host.cv).compactMap { $0 as? UITextView }.filter { $0.text.count >= 5 }
        let textView = try XCTUnwrap(views.first, "a text view with the reply's text")
        textView.isSelectable = true
        textView.selectedRange = NSRange(location: 0, length: 5)
        XCTAssertEqual(textView.selectedRange.length, 5, "precondition: text is selected")
        let image = host.coordinator.captureScrollingTurnScreenshot(userMessageId: chat.user.id, assistantMessageId: chat.reply.id)
        XCTAssertNotNil(image, "precondition: the capture ran")
        for view in SelfSizingCell.subtree(of: host.cv).compactMap({ $0 as? UITextView }) {
            XCTAssertEqual(view.selectedRange.length, 0, "no text view keeps a selection")
        }
        XCTAssertEqual(textView.selectedRange.length, 0)
    }

    // MARK: - RF3: rows inserted, changed and removed while scrolled up

    private func scrollHostUp(to y: CGFloat = 300) {
        dragHost(to: y)
        XCTAssertEqual(host.cv.contentOffset.y, y, accuracy: 0.5, "precondition: scrolled up")
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "precondition: browsing")
        XCTAssertFalse(host.vm.isNearBottom, "precondition: the jump control shows")
    }

    func testRF3_RowsInsertedAtTheEndWhileScrolledUpDoNotMoveAReader() throws {
        _ = loadLongHostChat()
        scrollHostUp()
        let top = host.topVisibleItem
        let count = host.items.count
        let content = host.cv.contentSize.height
        host.vm.isProcessing = true
        host.append(MLFixture.user("A made-up follow-up"))
        let reply = MLFixture.assistant([MLFixture.text("Made-up reply. " + MLFixture.paragraph)])
        host.vm.cacheAttributedString(for: reply.blocks[0])
        host.append(reply)
        host.settle(0.6)
        host.quiesce()
        XCTAssertEqual(host.items.count, count + 3,
                       "precondition: a user row, header, block and footer were inserted and the previous reply's footer left")
        XCTAssertGreaterThan(host.cv.contentSize.height, content + 50, "precondition: the content grew")
        XCTAssertEqual(host.cv.contentOffset.y, 300, accuracy: 0.5, "the offset is held")
        XCTAssertEqual(host.topVisibleItem, top, "the same row is at the top")
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing)
        XCTAssertFalse(host.vm.isNearBottom)
    }

    func testRF3_AStreamingReplyGrowingWhileScrolledUpDoesNotMoveAReader() throws {
        _ = loadLongHostChat()
        host.vm.isProcessing = true
        host.append(MLFixture.user("A made-up follow-up"))
        let text = MLFixture.text("Start. " + MLFixture.paragraph)
        let reply = MLFixture.assistant([text])
        host.append(reply)
        host.settle(0.8)
        host.quiesce()
        scrollHostUp()
        XCTAssertTrue(host.vm.streamingUIUpdatesSuspended == false, "precondition: the drag has ended and updates resumed")
        let top = host.topVisibleItem
        for i in 0..<3 {
            text.content += "\n\nMore \(i). " + MLFixture.paragraph
            reply.objectWillChange.send()
            host.settle(0.5)
        }
        let tool = MLFixture.shell("ls", .running)
        reply.blocks.append(tool)
        host.names.register([reply])
        host.settle(0.6)
        XCTAssertTrue(host.items.contains(.assistantBlock(reply.id, tool.id)), "precondition: the tool row was inserted")
        XCTAssertEqual(host.cv.contentOffset.y, 300, accuracy: 0.5, "the offset is held")
        XCTAssertEqual(host.topVisibleItem, top)
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing)
    }

    func testRF3_RowsRemovedBelowAReaderLeaveTheOffsetAndRemovedUnderAReaderClampToTheNewEnd() throws {
        let messages = loadLongHostChat()
        scrollHostUp()
        let count = host.items.count
        // The last turn goes away: everything the reader sees is still there.
        host.vm.messages = Array(messages.dropLast(2))
        host.settle(0.6)
        host.quiesce()
        XCTAssertLessThan(host.items.count, count, "precondition: rows were removed")
        XCTAssertGreaterThan(host.maxOffset, 300, "precondition: the offset is still inside the content")
        XCTAssertEqual(host.cv.contentOffset.y, 300, accuracy: 0.5, "the offset is held")
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing)

        // Scroll far down, then remove most of the chat: the offset would be past the end.
        dragHost(to: host.maxOffset - 100)
        let far = host.cv.contentOffset.y
        host.vm.messages = Array(messages.prefix(4))
        host.settle(0.6)
        host.quiesce()
        XCTAssertLessThan(host.maxOffset, far, "precondition: the old offset is past the new end")
        XCTAssertLessThanOrEqual(host.cv.contentOffset.y, max(0, host.maxOffset) + 0.5, "brought back inside the content")
        XCTAssertGreaterThan(host.cv.contentOffset.y, max(0, host.maxOffset) - 20, "to its end, as measured when the rows went")
        XCTAssertTrue(host.vm.isNearBottom)
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "the mode is not changed by the clamp")
    }

    func testRF3_OlderRowsInsertedAboveAReaderPushTheirRowsDown() throws {
        let recent = MLFixture.conversation(turns: 5)
        host.load(recent)
        scrollHostUp(to: 400)
        let anchor = MessageListItem.wholeMessage(recent[4].id)
        let before = try XCTUnwrap(host.screenY(of: anchor))
        let content = host.cv.contentSize.height
        let older = MLFixture.conversation(turns: 3, paragraphs: 2)
        for m in older where m.role == .assistant { for b in m.blocks { host.vm.cacheAttributedString(for: b) } }
        host.vm.messages = older + recent
        host.settle(0.8)
        host.quiesce()
        let added = host.cv.contentSize.height - content
        XCTAssertGreaterThan(added, 300, "precondition: older rows were inserted above")
        let moved = try XCTUnwrap(host.screenY(of: anchor)) - before
        XCTAssertGreaterThan(moved, added * 0.5, "known quirk: the reader is not kept on the row they were reading")
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing)
    }

    func testRF3_AtTheBottomNewRowsAreFollowed() throws {
        _ = loadLongHostChat()
        XCTAssertTrue(host.atBottom, "precondition: at the bottom")
        XCTAssertEqual(host.coordinator.scrollMode, .autoScrolling, "precondition: following")
        let content = host.cv.contentSize.height
        host.vm.isProcessing = true
        host.append(MLFixture.user("A made-up follow-up"))
        let reply = MLFixture.assistant([MLFixture.text("Made-up reply. " + MLFixture.paragraph)])
        host.vm.cacheAttributedString(for: reply.blocks[0])
        host.append(reply)
        host.settle(0.8)
        host.quiesce()
        XCTAssertGreaterThan(host.cv.contentSize.height, content + 50, "precondition: the content grew")
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.5, "the list rests on the new bottom")
        XCTAssertTrue(host.vm.isNearBottom)
    }

    // MARK: - RF3: the keyboard

    func testRF3_TheKeyboardOpeningWhileScrolledUpDoesNotMoveAReader() throws {
        _ = loadLongHostChat()
        scrollHostUp()
        host.params.inputFocused = true
        host.params.inputBarHeight = 128
        host.settle(0.8)
        host.quiesce()
        XCTAssertEqual(host.cv.contentInset.bottom, 128 + 60 + 8, accuracy: 0.5, "precondition: the bottom inset grew with the composer")
        XCTAssertEqual(host.cv.contentOffset.y, 300, accuracy: 0.5, "the offset is held")
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing)
        host.params.inputFocused = false
        host.params.inputBarHeight = 50
        host.settle(0.8)
        XCTAssertEqual(host.cv.contentOffset.y, 300, accuracy: 0.5, "and held when it closes")
    }

    func testRF3_TheKeyboardOpeningAtTheBottomKeepsTheLastRowOnTheComposer() throws {
        _ = loadLongHostChat()
        XCTAssertTrue(host.atBottom, "precondition: at the bottom")
        let before = host.maxOffset
        host.params.inputFocused = true
        host.params.inputBarHeight = 128
        host.settle(1.0)
        host.quiesce()
        XCTAssertEqual(host.maxOffset, before + 78, accuracy: 0.5, "precondition: the end moved by the composer's growth")
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.5, "pinned to the new end")
        XCTAssertEqual(host.coordinator.scrollMode, .autoScrolling)
        host.params.inputFocused = false
        host.params.inputBarHeight = 50
        host.settle(1.0)
        host.quiesce()
        XCTAssertEqual(host.cv.contentOffset.y, before, accuracy: 0.5, "and back when it closes")
    }

    func testRF3_SittingWithinTwentyPointsOfTheBottomAComposerChangeSnapsToTheBottomAndFollows() throws {
        _ = loadLongHostChat()
        dragHost(to: host.maxOffset - 10)
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "precondition: browsing, 10pt above the bottom")
        host.params.inputBarHeight = 128
        host.settle(0.6)
        host.quiesce()
        XCTAssertEqual(host.coordinator.scrollMode, .autoScrolling, "the composer change makes the list follow again")
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.5)
    }

    // MARK: - RF3: a text-size change

    func testRF3_ATextSizeChangeAtTheBottomStaysOnTheBottom() throws {
        let fonts = FontSettings.shared
        let saved = fonts.messageBaseScale
        defer { fonts.messageBaseScale = saved; host.settle(0.3) }
        _ = loadLongHostChat()
        XCTAssertTrue(host.atBottom, "precondition: at the bottom")
        let content = host.cv.contentSize.height
        fonts.messageBaseScale = .large
        host.settle(1.2)
        host.quiesce()
        XCTAssertGreaterThan(host.cv.contentSize.height, content + 100, "precondition: the rows grew")
        XCTAssertEqual(host.cv.contentOffset.y, host.maxOffset, accuracy: 0.5, "still on the bottom")
        XCTAssertEqual(host.coordinator.scrollMode, .autoScrolling)
    }

    func testRF3_ATextSizeChangeWhileScrolledUpDoesNotKeepTheReadersRow() throws {
        let fonts = FontSettings.shared
        let saved = fonts.messageBaseScale
        defer { fonts.messageBaseScale = saved; host.settle(0.3) }
        let messages = loadLongHostChat()
        let anchor = MessageListItem.wholeMessage(messages[8].id)
        let y = try hostFrame(of: anchor).minY - 100
        scrollHostUp(to: y)
        let before = try XCTUnwrap(host.screenY(of: anchor))
        XCTAssertEqual(before, 100, accuracy: 1.0, "precondition: the anchor row is 100pt under the viewport top")
        let rowsBefore = host.layout.cachedHeight(at: 2)
        fonts.messageBaseScale = .large
        host.settle(1.2)
        host.quiesce()
        XCTAssertNotEqual(host.layout.layoutAttributesForItem(at: IndexPath(item: 2, section: 0))?.frame.height, rowsBefore,
                          "precondition: rows above changed height")
        XCTAssertEqual(host.coordinator.scrollMode, .userBrowsing, "the mode is not changed")
        let after = try XCTUnwrap(host.screenY(of: anchor))
        XCTAssertGreaterThan(abs(after - before), 40,
                             "known quirk: every height is forgotten and the row the reader was on is not kept in place")
    }
}
