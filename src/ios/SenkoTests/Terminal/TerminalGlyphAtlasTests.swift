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
        // No emoji presentation by default, but only the colour font draws it.
        XCTAssertTrue(atlas.slot(for: "\u{1F5D1}", face: 0, width: 1).isColour)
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
        let kept: [(character: Character, width: Int)] = [("A", 1), ("\u{3042}", 2)]
        for glyph in kept { _ = atlas.slot(for: glyph.character, face: 0, width: glyph.width) }
        XCTAssertEqual(atlas.generation, 0)

        // The cells handed out since the last reset.
        var taken = Set<String>()
        func cells(_ slot: TerminalAtlasSlot, _ width: Int) -> Set<String> {
            Set((0..<width).map { "\(Int(slot.x) + $0 * atlas.cellWidth),\(slot.y)" })
        }
        for offset in 0...slots {
            let character = Character(try XCTUnwrap(Unicode.Scalar(0x4E00 + offset)))
            let generation = atlas.generation
            let slot = atlas.slot(for: character, face: 0, width: 2)
            XCTAssertNotEqual(slot, .blank)
            if atlas.generation != generation { taken = [] }
            taken.formUnion(cells(slot, 2))
        }
        XCTAssertGreaterThan(atlas.generation, 0)

        // Asked for again, they must not land on a slot something else now holds.
        for glyph in kept {
            let slot = atlas.slot(for: glyph.character, face: 0, width: glyph.width)
            XCTAssertNotEqual(slot, .blank)
            XCTAssertTrue(taken.isDisjoint(with: cells(slot, glyph.width)), "\(glyph.character)")
            taken.formUnion(cells(slot, glyph.width))
            XCTAssertEqual(atlas.slot(for: glyph.character, face: 0, width: glyph.width), slot)
        }
    }

    func testTextureHoldsTheRasterisedGlyphAtItsSlot() throws {
        let atlas = try atlas()
        // Fill the first row's start so the glyphs read back are away from the origin.
        _ = atlas.slot(for: "x", face: 0, width: 1)
        for (character, face, width) in [(Character("g"), 1, 1), (Character("\u{4E00}"), 0, 2)] {
            let slot = atlas.slot(for: character, face: face, width: width)
            let pixelsWide = width * atlas.cellWidth
            var read = [UInt8](repeating: 0, count: pixelsWide * atlas.cellHeight * 4)
            read.withUnsafeMutableBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                atlas.texture.getBytes(base, bytesPerRow: pixelsWide * 4,
                                       from: MTLRegionMake2D(Int(slot.x), Int(slot.y),
                                                             pixelsWide, atlas.cellHeight),
                                       mipmapLevel: 0)
            }
            XCTAssertEqual(read, TerminalGlyphAtlas.rasterise(character, face: face, span: width,
                                                              metrics: .shared, scale: 2))
        }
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
