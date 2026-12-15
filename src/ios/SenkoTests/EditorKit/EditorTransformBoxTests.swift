import XCTest
@testable import Senko

/// The shared transform box (Photos' Move, Videos' preview handles): its placement rule and handle set.
final class EditorTransformBoxTests: XCTestCase {
    func testChipSitsBelowLowestCorner() {
        let square = [CGPoint(x: 10, y: 20), CGPoint(x: 110, y: 20), CGPoint(x: 110, y: 80), CGPoint(x: 10, y: 80)]
        XCTAssertEqual(EditorTransformBox.chipCenter(corners: square), CGPoint(x: 60, y: 102))
        // A rotated quad: the lowest corner sets y, the corners' horizontal extent sets x.
        let diamond = [CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 50), CGPoint(x: 50, y: 100), CGPoint(x: 0, y: 50)]
        XCTAssertEqual(EditorTransformBox.chipCenter(corners: diamond), CGPoint(x: 50, y: 122))
        XCTAssertEqual(EditorTransformBox.chipCenter(corners: []), .zero)
    }

    func testPhotosSizes() {
        XCTAssertEqual(EditorTransformBox.outlineWidth, 2)
        XCTAssertEqual(EditorTransformBox.handleDiameter, 12)
        XCTAssertEqual(EditorTransformBox.handleRing, 2)
        XCTAssertEqual(EditorTransformBox.stemWidth, 1)
        XCTAssertEqual(EditorTransformBox.guideWidth, 1)
        XCTAssertEqual(EditorTransformBox.chipGap, 22)
    }

    /// Photos' handles and Videos' handles land on box handles of the same name.
    func testImagesAndVideoHandlesMapOneToOne() {
        for handle in ImagesHandle.allCases { XCTAssertNotNil(EditorBoxHandle(rawValue: handle.rawValue), handle.rawValue) }
        for handle in VideoHandle.allCases { XCTAssertNotNil(EditorBoxHandle(rawValue: handle.rawValue), handle.rawValue) }
        XCTAssertEqual(EditorBoxHandle.allCases.last, .rotate, "The knob draws last")
    }
}
