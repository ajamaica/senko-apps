import XCTest
@testable import Senko

/// The values behind the micro-animation patterns, one section per pattern.
final class SenkoMicroMotionTests: XCTestCase {
    // MARK: Press

    func testPressAtRestIsUntouched() {
        for dims in [true, false] {
            for reduceMotion in [true, false] {
                XCTAssertEqual(SenkoMotion.press(isPressed: false, dims: dims, reduceMotion: reduceMotion),
                               SenkoPressValues(scale: 1, opacity: 1), "dims \(dims), reduceMotion \(reduceMotion)")
            }
        }
    }

    func testPressShrinksAndDims() {
        XCTAssertEqual(SenkoMotion.press(isPressed: true, dims: true, reduceMotion: false),
                       SenkoPressValues(scale: SenkoMotion.pressScale, opacity: 0.85))
    }

    func testPressWithoutDimmingOnlyShrinks() {
        XCTAssertEqual(SenkoMotion.press(isPressed: true, dims: false, reduceMotion: false),
                       SenkoPressValues(scale: SenkoMotion.pressScale, opacity: 1))
    }

    func testPressUnderReduceMotionKeepsOnlyTheDimming() {
        XCTAssertEqual(SenkoMotion.press(isPressed: true, dims: true, reduceMotion: true),
                       SenkoPressValues(scale: 1, opacity: 0.85))
        XCTAssertEqual(SenkoMotion.press(isPressed: true, dims: false, reduceMotion: true),
                       SenkoPressValues(scale: 1, opacity: 1))
    }

    func testQuickAnimationIsDroppedUnderReduceMotion() {
        XCTAssertNil(SenkoMotion.animation(.quick, reduceMotion: true))
        XCTAssertNotNil(SenkoMotion.animation(.quick, reduceMotion: false))
    }

    // MARK: Glyph swap

    private let shown = SenkoGlyphLayer(opacity: 1, scale: 1, degrees: 0)

    func testToggleOff() {
        let layers = SenkoGlyphSwapStyle.toggle.layers(isOn: false, reduceMotion: false)
        XCTAssertEqual(layers.off, shown)
        XCTAssertEqual(layers.on, SenkoGlyphLayer(opacity: 0, scale: SenkoMotion.swapScale, degrees: 0))
    }

    func testToggleOn() {
        let layers = SenkoGlyphSwapStyle.toggle.layers(isOn: true, reduceMotion: false)
        XCTAssertEqual(layers.off, SenkoGlyphLayer(opacity: 0, scale: 1, degrees: 0))
        XCTAssertEqual(layers.on, shown)
    }

    func testReplaceOff() {
        let layers = SenkoGlyphSwapStyle.replace.layers(isOn: false, reduceMotion: false)
        XCTAssertEqual(layers.off, shown)
        XCTAssertEqual(layers.on, SenkoGlyphLayer(opacity: 0, scale: 0.5, degrees: 0))
    }

    func testReplaceOn() {
        let layers = SenkoGlyphSwapStyle.replace.layers(isOn: true, reduceMotion: false)
        XCTAssertEqual(layers.off, SenkoGlyphLayer(opacity: 0, scale: 0.5, degrees: 90))
        XCTAssertEqual(layers.on, shown)
    }

    func testGlyphSwapUnderReduceMotionOnlyChangesOpacity() {
        let hidden = SenkoGlyphLayer(opacity: 0, scale: 1, degrees: 0)
        for style in [SenkoGlyphSwapStyle.toggle, .replace] {
            let off = style.layers(isOn: false, reduceMotion: true)
            XCTAssertEqual(off.off, shown, "\(style) off")
            XCTAssertEqual(off.on, hidden, "\(style) off")
            let on = style.layers(isOn: true, reduceMotion: true)
            XCTAssertEqual(on.off, hidden, "\(style) on")
            XCTAssertEqual(on.on, shown, "\(style) on")
        }
    }

    func testGlyphSwapHasNoMemoryOfTheLastTap() {
        for style in [SenkoGlyphSwapStyle.toggle, .replace] {
            let resting = style.layers(isOn: false, reduceMotion: false)
            _ = style.layers(isOn: true, reduceMotion: false)
            let after = style.layers(isOn: false, reduceMotion: false)
            XCTAssertEqual(after.off, resting.off, "\(style)")
            XCTAssertEqual(after.on, resting.on, "\(style)")
        }
    }
}
