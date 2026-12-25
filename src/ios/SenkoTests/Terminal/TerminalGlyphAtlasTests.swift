import Metal
import XCTest
@testable import Senko

/// Slot allocation and glyph drawing for the grid renderer's atlas.
@MainActor
final class TerminalGlyphAtlasTests: XCTestCase {

    /// Four columns by four rows of slots.
    private func smallLayout() -> TerminalAtlasLayout {
        TerminalAtlasLayout(side: 64, cellWidth: 16, cellHeight: 16)
    }

    private func device() throws -> MTLDevice {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        return device
    }

    private func atlas(scale: CGFloat = 2) throws -> TerminalGlyphAtlas {
        try XCTUnwrap(TerminalGlyphAtlas(device: device(), scale: scale))
    }

    private func hasInk(_ character: Character) -> Bool {
        let pixels = TerminalGlyphAtlas.rasterise(character, face: 0, span: 1,
                                                  metrics: .shared, scale: 2)
        return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 }
    }

    private func assertSlot(_ slot: (x: Int, y: Int)?, _ x: Int, _ y: Int,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(slot?.x, x, file: file, line: line)
        XCTAssertEqual(slot?.y, y, file: file, line: line)
    }

    func testLayoutNeverHandsOutSlotZeroAndWrapsRows() {
        var layout = smallLayout()
        assertSlot(layout.allocate(span: 1), 16, 0)
        assertSlot(layout.allocate(span: 1), 32, 0)
        assertSlot(layout.allocate(span: 1), 48, 0)
        assertSlot(layout.allocate(span: 1), 0, 16)
    }

    func testWideSlotDoesNotStraddleARow() {
        var layout = smallLayout()
        _ = layout.allocate(span: 1)
        _ = layout.allocate(span: 1)
        assertSlot(layout.allocate(span: 2), 0, 16)
        assertSlot(layout.allocate(span: 1), 32, 16)
    }

    func testLayoutReportsFullThenResets() {
        var layout = smallLayout()
        for _ in 0..<15 { XCTAssertNotNil(layout.allocate(span: 1)) }
        XCTAssertNil(layout.allocate(span: 1))
        XCTAssertNil(layout.allocate(span: 2))
        layout.reset()
        assertSlot(layout.allocate(span: 1), 16, 0)
    }

    func testRasterisedGlyphHasInkAndBlankDoesNot() {
        XCTAssertTrue(hasInk("A"))
        XCTAssertFalse(hasInk(" "))
    }

    func testEmojiIsColourAndLettersAreNot() throws {
        let atlas = try atlas()
        XCTAssertTrue(atlas.slot(for: "\u{1F600}", face: 0, width: 2).isColour)
        XCTAssertTrue(atlas.slot(for: "\u{2764}\u{FE0F}", face: 0, width: 2).isColour)
        XCTAssertFalse(atlas.slot(for: "A", face: 0, width: 1).isColour)
        XCTAssertFalse(atlas.slot(for: "\u{4E00}", face: 0, width: 2).isColour)
    }

    func testSameGlyphReusesItsSlotAndFacesDiffer() throws {
        let atlas = try atlas()
        for (character, width) in [(Character("A"), 1), (Character("\u{4E00}"), 2)] {
            let regular = atlas.slot(for: character, face: 0, width: width)
            XCTAssertNotEqual(regular, .blank)
            XCTAssertEqual(atlas.slot(for: character, face: 0, width: width), regular)
            let others = (1...3).map { atlas.slot(for: character, face: $0, width: width) }
            let origins = ([regular] + others).map { "\($0.x),\($0.y)" }
            XCTAssertEqual(Set(origins).count, 4)
        }
    }

    func testFullAtlasResetsAndKeepsServingCorrectSlots() throws {
        let atlas = try atlas(scale: 3)
        let slots = (TerminalGlyphAtlas.side / atlas.cellWidth) * (TerminalGlyphAtlas.side / atlas.cellHeight)
        XCTAssertEqual(atlas.generation, 0)
        for offset in 0...slots {
            let character = Character(try XCTUnwrap(Unicode.Scalar(0x4E00 + offset)))
            XCTAssertNotEqual(atlas.slot(for: character, face: 0, width: 2), .blank)
        }
        XCTAssertGreaterThan(atlas.generation, 0)
        XCTAssertEqual(atlas.slot(for: "A", face: 0, width: 1), atlas.slot(for: "A", face: 0, width: 1))
    }

    func testScaleSetsPixelCellSize() throws {
        let metrics = TerminalCellMetrics.shared
        for scale: CGFloat in [2, 3] {
            let atlas = try atlas(scale: scale)
            XCTAssertEqual(atlas.scale, scale)
            XCTAssertEqual(atlas.cellWidth, Int(metrics.cellWidth * scale))
            XCTAssertEqual(atlas.cellHeight, Int(metrics.cellHeight * scale))
        }
    }
}
