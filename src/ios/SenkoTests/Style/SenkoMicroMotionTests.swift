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
}
