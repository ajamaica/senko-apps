import XCTest
@testable import Senko

final class DeckPlacementTests: XCTestCase {
    private let slide = CGSize(width: 960, height: 540)

    func testEmptySlideCentersTheObject() {
        XCTAssertEqual(DeckPlacement.rect(size: CGSize(width: 200, height: 120), slide: slide, occupied: []), CGRect(x: 380, y: 210, width: 200, height: 120))
    }

    // DeckCraft's 16:9 title slide: title and subtitle placeholders fill the middle.
    private let title = CGRect(x: 120, y: 88, width: 720, height: 188), subtitle = CGRect(x: 120, y: 284, width: 720, height: 130)

    func testTextBoxUsesTheFreeBandAboveTheTitle() {
        let rect = DeckPlacement.rect(size: CGSize(width: 480, height: 48), slide: slide, occupied: [title, subtitle])
        XCTAssertEqual(rect.size, CGSize(width: 480, height: 48))
        XCTAssertTrue(CGRect(origin: .zero, size: slide).insetBy(dx: 24, dy: 24).contains(rect), "\(rect)")
        XCTAssertFalse(rect.intersects(title), "\(rect)"); XCTAssertFalse(rect.intersects(subtitle), "\(rect)")
    }

    func testShapeWithoutAFreeSpotOverlapsAsLittleAsPossible() {
        let rect = DeckPlacement.rect(size: CGSize(width: 200, height: 120), slide: slide, occupied: [title, subtitle])
        XCTAssertTrue(CGRect(origin: .zero, size: slide).insetBy(dx: 24, dy: 24).contains(rect), "\(rect)")
        XCTAssertFalse(rect.intersects(title), "\(rect)")
        let covered = rect.intersection(subtitle)
        XCTAssertLessThan(covered.width * covered.height, 0.25 * 200 * 120, "\(rect)")
    }

    func testRepeatedInsertsDoNotStackOnTheSameSpot() {
        let first = DeckPlacement.rect(size: CGSize(width: 200, height: 120), slide: slide, occupied: [])
        let second = DeckPlacement.rect(size: CGSize(width: 200, height: 120), slide: slide, occupied: [first])
        XCTAssertFalse(second.intersects(first))
    }

    func testFullSlideFallsBackToACascadeInsideTheSlide() {
        let full = [CGRect(x: 0, y: 0, width: 960, height: 540)]
        let one = DeckPlacement.rect(size: CGSize(width: 200, height: 120), slide: slide, occupied: full)
        let two = DeckPlacement.rect(size: CGSize(width: 200, height: 120), slide: slide, occupied: full + [one])
        XCTAssertNotEqual(one.origin, two.origin)
        for rect in [one, two] { XCTAssertTrue(CGRect(origin: .zero, size: slide).contains(rect), "\(rect)") }
    }

    func testOversizedRequestsAreClampedToTheSlide() {
        let rect = DeckPlacement.rect(size: CGSize(width: 2000, height: 900), slide: slide, occupied: [])
        XCTAssertEqual(rect, CGRect(x: 24, y: 24, width: 912, height: 492))
    }
}
