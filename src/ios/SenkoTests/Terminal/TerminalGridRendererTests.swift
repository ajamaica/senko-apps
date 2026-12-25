import Metal
import UIKit
import XCTest
@testable import Senko

/// Draws small screens into a texture and reads the pixels back.
@MainActor
final class TerminalGridRendererTests: XCTestCase {

    /// A drawn texture. Colours are packed as in `TerminalGridCell`.
    private struct Picture: Equatable {
        let width: Int, height: Int
        let cellWidth: Int, cellHeight: Int
        let pixels: [UInt32]

        /// The pixel at `x`, `y` inside the cell at `col`, `row`.
        func pixel(_ col: Int, _ row: Int, x: Int, y: Int) -> UInt32 {
            pixels[(row * cellHeight + y) * width + col * cellWidth + x]
        }

        func centre(_ col: Int, _ row: Int) -> UInt32 {
            pixel(col, row, x: cellWidth / 2, y: cellHeight / 2)
        }

        func cell(_ col: Int, _ row: Int) -> [UInt32] {
            (0..<cellHeight).flatMap { y in (0..<cellWidth).map { pixel(col, row, x: $0, y: y) } }
        }

        /// The cell's pixel rows that are `colour` from edge to edge.
        func rows(of colour: UInt32, _ col: Int, _ row: Int) -> [Int] {
            (0..<cellHeight).filter { y in
                (0..<cellWidth).allSatisfy { pixel(col, row, x: $0, y: y) == colour }
            }
        }

        /// The cell's pixel columns that are `colour` from top to bottom.
        func columns(of colour: UInt32, _ col: Int, _ row: Int) -> [Int] {
            (0..<cellWidth).filter { x in
                (0..<cellHeight).allSatisfy { pixel(col, row, x: x, y: $0) == colour }
            }
        }
    }

    private let metrics = TerminalCellMetrics.shared
    private let background = TerminalGridCells.pack(TerminalPalette.defaultBackground)
    private let foreground = TerminalGridCells.pack(TerminalPalette.defaultForeground)
    private let white: UInt32 = 0xFFFF_FFFF

    private func renderer(scale: CGFloat = 2, atlasSide: Int = TerminalGlyphAtlas.side) throws -> TerminalGridRenderer {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        return try XCTUnwrap(TerminalGridRenderer(scale: scale, atlasSide: atlasSide))
    }

    private func frame(_ text: String, cols: Int = 6, rows: Int = 2, top: CGFloat = 0, padding: CGFloat = 0,
                       showsCursor: Bool = false, links: [TerminalGridLink] = []) -> TerminalGridFrame {
        let emulator = TerminalEmulator(cols: cols, rows: rows)
        emulator.feed(Data(text.utf8))
        return TerminalGridFrame(snapshot: TerminalGridSnapshot(emulator), top: top, padding: padding,
                                 showsCursor: showsCursor, links: links)
    }

    /// `frame` in a texture of `cols` × `rows` cells.
    private func draw(_ frame: TerminalGridFrame, cols: Int = 6, rows: Int = 2, scale: CGFloat = 2,
                      with renderer: TerminalGridRenderer) throws -> Picture {
        let cellWidth = Int(metrics.cellWidth * scale), cellHeight = Int(metrics.cellHeight * scale)
        let width = cols * cellWidth, height = rows * cellHeight
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(renderer.device?.makeTexture(descriptor: descriptor))
        renderer.draw(frame, into: texture)

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let pixels = stride(from: 0, to: bytes.count, by: 4).map { index in
            UInt32(bytes[index + 2]) | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index]) << 16
                | UInt32(bytes[index + 3]) << 24
        }
        return Picture(width: width, height: height, cellWidth: cellWidth, cellHeight: cellHeight, pixels: pixels)
    }

    private func draw(_ frame: TerminalGridFrame) throws -> Picture {
        try draw(frame, with: renderer())
    }

    private func isClose(_ first: UInt32, _ second: UInt32, within tolerance: Int) -> Bool {
        [UInt32(0), 8, 16, 24].allSatisfy { shift in
            abs(Int((first >> shift) & 255) - Int((second >> shift) & 255)) <= tolerance
        }
    }

    /// Whether `cell` is `plain` mixed 50% with white, the block cursor's look.
    private func isLightened(_ cell: [UInt32], from plain: [UInt32]) -> Bool {
        zip(cell, plain).allSatisfy { drawn, before in
            let mixed = [UInt32(0), 8, 16].reduce(255 << 24 as UInt32) { mixed, shift in
                mixed | ((((before >> shift) & 255) + 255) / 2) << shift
            }
            return isClose(drawn, mixed, within: 2)
        }
    }

    func testVisibleRows() {
        let atTop = TerminalGridRenderer.visibleRows(top: 0, padding: 16, viewHeight: 100, cellHeight: 14)
        XCTAssertEqual(atTop.firstLine, -2)
        XCTAssertEqual(atTop.rowCount, 9)
        let scrolled = TerminalGridRenderer.visibleRows(top: 30, padding: 16, viewHeight: 100, cellHeight: 14)
        XCTAssertEqual(scrolled.firstLine, 1)
        XCTAssertEqual(scrolled.rowCount, 9)
    }

    func testCISimulatorMetalAvailabilityIsReported() {
        let device = MTLCreateSystemDefaultDevice()
        print("terminal-grid: metal device \(device == nil ? "missing" : "present")")
    }

    func testEmptyScreenIsTheDefaultBackground() throws {
        let picture = try draw(frame(""))
        XCTAssertEqual(Set(picture.pixels), [background])
    }

    func testBackgroundColourFillsItsCell() throws {
        let picture = try draw(frame("\u{1B}[41m \u{1B}[0m"))
        let red = TerminalGridCells.pack(TerminalPalette.colors[1])
        XCTAssertEqual(picture.centre(0, 0), red)
        XCTAssertEqual(Set(picture.cell(0, 0)), [red])
        XCTAssertEqual(picture.centre(2, 0), background)
        XCTAssertEqual(Set(picture.cell(1, 0)), [background])
        XCTAssertEqual(Set(picture.cell(0, 1)), [background])
    }

    func testGlyphInkUsesTheForeground() throws {
        let picture = try draw(frame("\u{1B}[32mM"))
        let green = TerminalGridCells.pack(TerminalPalette.colors[2])
        XCTAssertTrue(picture.cell(0, 0).contains { isClose($0, green, within: 2) })
        XCTAssertTrue(picture.cell(0, 0).contains(background))
        XCTAssertEqual(Set(picture.cell(1, 0)), [background])
    }

    func testWideGlyphSpansTwoCells() throws {
        let picture = try draw(frame("\u{4E2D}"))
        for col in 0...1 {
            XCTAssertTrue(picture.cell(col, 0).contains { isClose($0, foreground, within: 2) }, "column \(col)")
        }
        XCTAssertEqual(Set(picture.cell(2, 0)), [background])
    }

    func testCursorShapes() throws {
        let block = try draw(frame("", showsCursor: true))
        // Halfway from 0x201E1A to white.
        let lightened: UInt32 = 0x90 | 0x8F << 8 | 0x8D << 16 | 255 << 24
        XCTAssertTrue(block.cell(0, 0).allSatisfy { isClose($0, lightened, within: 1) })
        XCTAssertEqual(Set(block.cell(1, 0)), [background])

        // Two points thick: four pixels at scale 2.
        let underline = try draw(frame("\u{1B}[4 q", showsCursor: true))
        let height = underline.cellHeight
        XCTAssertEqual(underline.rows(of: white, 0, 0), Array(height - 4..<height))
        XCTAssertEqual(underline.rows(of: background, 0, 0), Array(0..<height - 4))

        let bar = try draw(frame("\u{1B}[6 q", showsCursor: true))
        XCTAssertEqual(bar.columns(of: white, 0, 0), Array(0..<4))
        XCTAssertEqual(bar.columns(of: background, 0, 0), Array(4..<bar.cellWidth))
    }

    func testBlockCursorLightensTheGlyphAndLinesUnderIt() throws {
        let red = TerminalGridCells.pack(TerminalPalette.colors[1])
        let plain = try draw(frame("\u{1B}[4;9;31mM"))
        let picture = try draw(frame("\u{1B}[4;9;31mM\u{1B}[H", showsCursor: true))
        XCTAssertTrue(plain.cell(0, 0).contains(red))
        XCTAssertTrue(isLightened(picture.cell(0, 0), from: plain.cell(0, 0)))
    }

    func testCursorOnAWideGlyphCoversOnlyItsOwnColumn() throws {
        let plain = try draw(frame("\u{4E2D}"))
        for col in 0...1 {
            let block = try draw(frame("\u{4E2D}\u{1B}[1;\(col + 1)H", showsCursor: true))
            XCTAssertTrue(isLightened(block.cell(col, 0), from: plain.cell(col, 0)), "column \(col)")
            XCTAssertTrue(block.cell(1 - col, 0) == plain.cell(1 - col, 0), "column \(col)")
        }
        let underline = try draw(frame("\u{4E2D}\u{1B}[4 q\u{1B}[H", showsCursor: true))
        let height = underline.cellHeight
        XCTAssertEqual(underline.rows(of: white, 0, 0), Array(height - 4..<height))
        XCTAssertTrue(underline.cell(1, 0) == plain.cell(1, 0))
    }

    func testColourGlyphKeepsItsOwnColours() throws {
        let red = try draw(frame("\u{1B}[31m\u{1F600}"))
        let green = try draw(frame("\u{1B}[32m\u{1F600}"))
        XCTAssertTrue(red == green, "the foreground does not tint it")
        // The face is yellow.
        XCTAssertTrue(red.cell(0, 0).contains { pixel in
            pixel & 255 > 200 && (pixel >> 8) & 255 > 150 && (pixel >> 16) & 255 < 120
        })
    }

    func testCursorOnAWideGlyphsRightHalfKeepsItsInk() throws {
        let plain = try draw(frame("\u{4E2D}"))
        for (shape, name) in [("4", "underline"), ("6", "bar")] {
            let picture = try draw(frame("\u{4E2D}\u{1B}[\(shape) q\u{1B}[1;2H", showsCursor: true))
            XCTAssertTrue(picture.cell(1, 0).contains(white), name)
            XCTAssertTrue(picture.cell(1, 0).contains { isClose($0, foreground, within: 2) }, name)
            // Outside the cursor nothing differs from the glyph without one.
            let isUnchanged = zip(picture.cell(1, 0), plain.cell(1, 0)).allSatisfy { $0 == white || $0 == $1 }
            XCTAssertTrue(isUnchanged, name)
            XCTAssertTrue(picture.cell(0, 0) == plain.cell(0, 0), name)
        }
    }

    func testUnderlineStrikethroughAndLinkRows() throws {
        let picture = try draw(frame("\u{1B}[4;31m \u{1B}[0;9;32m ",
                                     links: [TerminalGridLink(line: 1, columns: 0..<1)]))
        let height = picture.cellHeight
        let lines: [(name: String, col: Int, row: Int, colour: UInt32, rows: [Int])] = [
            ("underline", 0, 0, TerminalGridCells.pack(TerminalPalette.colors[1]), [height - 4, height - 3]),
            ("strikethrough", 1, 0, TerminalGridCells.pack(TerminalPalette.colors[2]), [height / 2, height / 2 + 1]),
            ("link", 0, 1, TerminalGridCells.pack(TerminalPalette.selectionTint), [height - 4, height - 3]),
        ]
        for line in lines {
            XCTAssertEqual(picture.rows(of: line.colour, line.col, line.row), line.rows, line.name)
            XCTAssertEqual(picture.rows(of: background, line.col, line.row).count, height - 2, line.name)
        }
    }

    func testScrolledTopOffsetsRowsByWholePixels() throws {
        // Line n has the background colour n + 1; line 3 is the grid's second row.
        let text = (0..<4).map { "\u{1B}[4\($0 + 1)m      \u{1B}[0m" }.joined(separator: "\r\n")
        let padding: CGFloat = 16
        let top = padding + 3 * metrics.cellHeight
        let left = Int(padding * 2)
        func picture(_ top: CGFloat) throws -> Picture {
            try draw(frame(text, top: top, padding: padding))
        }
        func column(_ picture: Picture) -> [UInt32] {
            (0..<picture.height).map { picture.pixels[$0 * picture.width + left] }
        }
        let third = TerminalGridCells.pack(TerminalPalette.colors[3])
        let fourth = TerminalGridCells.pack(TerminalPalette.colors[4])

        let exact = try picture(top)
        let height = exact.cellHeight
        let expected = Array(repeating: fourth, count: height) + Array(repeating: background, count: height)
        XCTAssertEqual(column(exact), expected)
        XCTAssertEqual(exact.pixels[left - 1], background, "the padding")
        // Less than half a pixel moves nothing; one point up moves two pixels.
        XCTAssertTrue(try picture(top + 0.2) == exact)
        XCTAssertEqual(try column(picture(top - 1)), [third, third] + expected.dropLast(2))
    }

    func testAtlasResetDuringAFrameLeavesNoStaleGlyph() throws {
        // Seven usable slots. The first frame takes six; in the second, "A" is
        // still cached when "Y" starts the atlas over and takes its slot.
        let renderer = try renderer(atlasSide: 64)
        _ = try draw(frame("ABCDEF"), with: renderer)
        let second = frame("AXYZ")
        XCTAssertTrue(try draw(second, with: renderer) == draw(second))
    }

    func testScaleMustBePositive() throws {
        let renderer = try renderer()
        let frame = frame("Mg")
        let before = try draw(frame, with: renderer)
        for scale: CGFloat in [0, -1] {
            XCTAssertNil(TerminalGridRenderer(scale: scale))
            renderer.setScale(scale)
            XCTAssertTrue(try draw(frame, with: renderer) == before)
        }
    }

    func testSetScaleRedrawsGlyphsAtTheNewScale() throws {
        let changed = try renderer(scale: 2)
        let frame = frame("Mg")
        _ = try draw(frame, with: changed)
        changed.setScale(3)
        XCTAssertTrue(try draw(frame, scale: 3, with: changed) == draw(frame, scale: 3, with: renderer(scale: 3)))
    }
}
