import UIKit
import XCTest
@testable import Senko

/// "Senko is working" appears under a finished tool pill between rounds.
/// The footer row must grow to hold it and keep the normal gap: a row left at
/// its empty height draws the line centred over the pill above.
@MainActor
final class MessageListFooterRemeasureTests: XCTestCase {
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

    /// A running turn whose only block is a finished tool: nothing is drawn
    /// in the footer until the model is awaited again.
    private func loadTurnBetweenRounds() -> (reply: ChatMessage, tool: AssistantBlock) {
        let tool = MLFixture.shell("ls", .success)
        let reply = MLFixture.assistant([tool])
        host.vm.isProcessing = true
        host.load([MLFixture.user("list the files"), reply], warm: false)
        host.coordinator.updateLastCellBridge()
        host.settle(0.5)
        host.quiesce()
        return (reply, tool)
    }

    private func frame(of item: MessageListItem, file: StaticString = #filePath, line: UInt = #line) throws -> CGRect {
        let index = try XCTUnwrap(host.items.firstIndex(of: item), "row \(item)", file: file, line: line)
        let attributes = host.layout.layoutAttributesForItem(at: IndexPath(item: index, section: 0))
        return try XCTUnwrap(attributes, file: file, line: line).frame
    }

    private func assertWorkingLineHasRoom(_ reply: ChatMessage, _ tool: AssistantBlock,
                                          file: StaticString = #filePath, line: UInt = #line) throws {
        host.settle(0.6)
        host.quiesce()
        let pill = try frame(of: .assistantBlock(reply.id, tool.id), file: file, line: line)
        let footer = try frame(of: .assistantFooter(reply.id), file: file, line: line)
        // One line of 15pt text; the row also has 4pt of padding.
        let oneLine = UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 20)
        XCTAssertGreaterThanOrEqual(footer.height, oneLine, "footer row holds the working line", file: file, line: line)
        XCTAssertGreaterThanOrEqual(footer.minY - pill.maxY, 7, "normal gap under the tool pill", file: file, line: line)
    }

    func testQuietFooterBetweenRoundsIsShort() throws {
        let (reply, _) = loadTurnBetweenRounds()
        XCTAssertFalse(reply.shouldShowTypingIndicator)
        let footer = try frame(of: .assistantFooter(reply.id))
        XCTAssertLessThan(footer.height, 12)
    }

    func testWorkingLineAppearingOnTheMessageGrowsTheFooter() throws {
        let (reply, tool) = loadTurnBetweenRounds()
        reply.isAwaitingModelResponse = true
        try assertWorkingLineHasRoom(reply, tool)
    }

    /// The bridge refresh sees the new shape before the message observer runs,
    /// so the observer finds nothing changed. The refresh must measure itself.
    func testWorkingLineGrowsTheFooterWhenTheBridgeRefreshRunsFirst() throws {
        let (reply, tool) = loadTurnBetweenRounds()
        reply.isAwaitingModelResponse = true
        host.coordinator.updateLastCellBridge()
        try assertWorkingLineHasRoom(reply, tool)
    }

    /// Turning the turn active is a bridge change only: no message publisher fires.
    func testWorkingLineGrowsTheFooterWhenOnlyTheBridgeChanges() throws {
        let tool = MLFixture.shell("ls", .success)
        let reply = MLFixture.assistant([tool])
        reply.isAwaitingModelResponse = true
        host.load([MLFixture.user("list the files"), reply], warm: false)
        host.settle(0.4)
        host.vm.isProcessing = true
        host.coordinator.updateLastCellBridge()
        try assertWorkingLineHasRoom(reply, tool)
    }

    func testFooterShrinksAgainWhenTheWorkingLineLeaves() throws {
        let (reply, tool) = loadTurnBetweenRounds()
        reply.isAwaitingModelResponse = true
        try assertWorkingLineHasRoom(reply, tool)
        reply.isAwaitingModelResponse = false
        host.settle(0.6)
        host.quiesce()
        XCTAssertLessThan(try frame(of: .assistantFooter(reply.id)).height, 12)
    }
}
