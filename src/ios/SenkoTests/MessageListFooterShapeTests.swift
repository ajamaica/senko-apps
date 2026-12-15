import XCTest
import SwiftUI
@testable import Senko

/// The footer row re-measures only when its `FooterShape` changes, so every
/// row the footer can draw has to be part of the shape. A missing field left
/// "Senko is thinking…" and the retry badge drawn over the row above.
@MainActor
final class MessageListFooterShapeTests: XCTestCase {
    private typealias Shape = CollectionViewMessageListV3.Coordinator.FooterShape

    private func activeBridge() -> CellStateBridgeV2 {
        let bridge = CellStateBridgeV2()
        bridge.isActiveMessage = true
        return bridge
    }

    func testInterruptBadgeChangesTheShape() {
        let bridge = activeBridge()
        let message = ChatMessage(role: .assistant, content: "")
        let before = Shape(bridge: bridge, message: message)
        message.streamInterruptCount = 1
        XCTAssertNotEqual(Shape(bridge: bridge, message: message), before)
    }

    func testErrorBannerChangesTheShape() {
        let bridge = activeBridge()
        let message = ChatMessage(role: .assistant, content: "")
        let before = Shape(bridge: bridge, message: message)
        message.error = "Network connection lost"
        XCTAssertNotEqual(Shape(bridge: bridge, message: message), before)
    }

    func testTypingIndicatorBetweenRoundsChangesTheShape() {
        let bridge = activeBridge()
        let message = ChatMessage(role: .assistant, content: "", blocks: [AssistantBlock(kind: .text, content: "Done.")])
        let quiet = Shape(bridge: bridge, message: message)
        XCTAssertFalse(quiet.showsTypingIndicator)
        message.isAwaitingModelResponse = true
        let waiting = Shape(bridge: bridge, message: message)
        XCTAssertTrue(waiting.showsTypingIndicator)
        XCTAssertNotEqual(waiting, quiet)
    }

    func testUnchangedStateKeepsTheShape() {
        let bridge = activeBridge()
        let message = ChatMessage(role: .assistant, content: "")
        XCTAssertEqual(Shape(bridge: bridge, message: message), Shape(bridge: bridge, message: message))
    }

    // MARK: Height floor

    /// A footer measured before its working line rendered comes back near
    /// zero; the line then draws centred over the tool pill above.
    func testMeasureUnderHalfTheFloorTakesTheFloorAndIsNotKept() {
        let result = SelfSizingShortcut.floored(0, floor: 24)
        XCTAssertEqual(result.height, 24)
        XCTAssertFalse(result.trusted)
        XCTAssertFalse(SelfSizingShortcut.floored(4, floor: 24).trusted)
    }

    func testRealMeasuresAndUnflooredRowsAreLeftAlone() {
        XCTAssertEqual(SelfSizingShortcut.floored(22, floor: 24).height, 22)
        XCTAssertTrue(SelfSizingShortcut.floored(22, floor: 24).trusted)
        XCTAssertEqual(SelfSizingShortcut.floored(60, floor: 24).height, 60)
        XCTAssertEqual(SelfSizingShortcut.floored(0, floor: 0).height, 0)
        XCTAssertTrue(SelfSizingShortcut.floored(0, floor: 0).trusted)
    }

    /// The cell applies the floor on every sizing pass, including one that
    /// would answer from a height kept before the working line appeared.
    func testFooterCellNeverSizesUnderItsFloorWhileAttached() {
        let layout = UICollectionViewFlowLayout()
        let collection = UICollectionView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), collectionViewLayout: layout)
        let window = UIWindow(frame: collection.frame)
        window.addSubview(collection)
        window.isHidden = false
        let cell = AssistantFooterCellV3(frame: CGRect(x: 0, y: 0, width: 390, height: 0))
        cell.applyContentConfiguration(UIHostingConfiguration { EmptyView() }.margins(.all, 0))
        collection.addSubview(cell)
        let proposal = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        proposal.size = CGSize(width: 390, height: 4)

        XCTAssertLessThan(cell.preferredLayoutAttributesFitting(proposal).size.height, 12)
        cell.heightFloor = { 24 }
        XCTAssertEqual(cell.preferredLayoutAttributesFitting(proposal).size.height, 24)
        XCTAssertEqual(cell.preferredLayoutAttributesFitting(proposal).size.height, 24)
        cell.heightFloor = { 0 }
        XCTAssertLessThan(cell.preferredLayoutAttributesFitting(proposal).size.height, 12)
    }
}
