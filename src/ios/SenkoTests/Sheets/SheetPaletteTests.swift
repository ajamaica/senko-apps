import XCTest
@testable import Senko

/// The grid's dark-mode colours (`SheetPalette`, the same rule as Android).
final class SheetPaletteTests: XCTestCase {
    /// SenkoColor's dark surface, ink and line.
    private let dark = SheetPalette(dark: true, surface: SheetColor(rgb: 0x292620), ink: SheetColor(rgb: 0xF2EADF), line: SheetColor(rgb: 0x534A3F))
    private let black = SheetColor(rgb: 0x000000)
    private let red = SheetColor(rgb: 0xFF0000)

    func testAutomaticAndBlackTextBecomeTheDarkInk() {
        XCTAssertEqual(dark.text(nil, onFill: false), dark.ink)
        XCTAssertEqual(dark.text(black, onFill: false), dark.ink)
        // Light mode draws the file as it is.
        XCTAssertEqual(SheetPalette.light.text(nil, onFill: false), black)
        XCTAssertEqual(SheetPalette.light.text(red, onFill: false), red)
    }

    func testRedTextKeepsItsHueAndReachesThreeToOne() {
        // Pure red already has 3:1 on the dark surface: it stays exactly red.
        XCTAssertGreaterThanOrEqual(SheetPalette.contrast(red, dark.surface), 3)
        XCTAssertEqual(dark.text(red, onFill: false), red)
        // Excel's dark red doesn't: same hue, brighter, until 3:1.
        let darkRed = SheetColor(rgb: 0xC00000)
        XCTAssertLessThan(SheetPalette.contrast(darkRed, dark.surface), 3)
        let shown = dark.text(darkRed, onFill: false)
        XCTAssertGreaterThanOrEqual(SheetPalette.contrast(shown, dark.surface), 3)
        XCTAssertLessThan(SheetPalette.contrast(shown, dark.surface), 3.2, "no lighter than it needs")
        let (h, s, l) = SheetPalette.hsl(shown)
        let (h0, s0, l0) = SheetPalette.hsl(darkRed)
        XCTAssertEqual(h, h0, accuracy: 0.01, "same hue")
        XCTAssertEqual(s, s0, accuracy: 0.02)
        XCTAssertGreaterThan(l, l0, "lighter")
        XCTAssertGreaterThan(shown.red, shown.green)
    }

    func testAnExplicitFillKeepsTheFilesColours() {
        // Automatic text on a fill stays black; an explicit colour stays as is.
        XCTAssertEqual(dark.text(nil, onFill: true), black)
        let navy = SheetColor(rgb: 0x1F4E79)
        XCTAssertEqual(dark.text(navy, onFill: true), navy)
    }

    func testAutomaticBordersAreTheInkAtReducedAlpha() {
        let automatic = dark.border(nil, besideFill: false)
        XCTAssertEqual(automatic.color, dark.ink)
        XCTAssertEqual(automatic.alpha, SheetPalette.borderAlpha)
        XCTAssertLessThan(automatic.alpha, 1)
        XCTAssertEqual(dark.border(black, besideFill: false).color, dark.ink)
        // A coloured border lightens like text; beside a fill nothing changes.
        let purple = SheetColor(rgb: 0x7030A0)
        let lifted = dark.border(purple, besideFill: false)
        XCTAssertGreaterThanOrEqual(SheetPalette.contrast(lifted.color, dark.surface), 3)
        XCTAssertEqual(lifted.alpha, 1)
        XCTAssertEqual(dark.border(nil, besideFill: true).color, black)
        XCTAssertEqual(dark.border(purple, besideFill: true).color, purple)
    }

    func testHSLRoundTrips() {
        for rgb: UInt32 in [0x000000, 0xFFFFFF, 0xFF0000, 0x1F4E79, 0x70AD47, 0xC00000, 0x808080] {
            let (h, s, l) = SheetPalette.hsl(SheetColor(rgb: rgb))
            XCTAssertEqual(SheetPalette.rgb(h, s, l), SheetColor(rgb: rgb), String(rgb, radix: 16))
        }
    }

    func testLighteningIsMemoizedAndBounded() {
        let darkRed = SheetColor(rgb: 0xC00000)
        let first = dark.lifted(darkRed)
        XCTAssertEqual(dark.lifted(darkRed), first)
        for rgb in 0..<UInt32(SheetPalette.Memo.limit + 10) { _ = dark.lifted(SheetColor(rgb: rgb)) }
        XCTAssertLessThanOrEqual(SheetPalette.memo.count, SheetPalette.Memo.limit)
        XCTAssertEqual(dark.lifted(darkRed), first, "the same answer after the memo was cleared")
    }
}
