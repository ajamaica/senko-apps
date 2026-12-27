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

    // MARK: Drawn check

    func testCheckDrawsOverStandardAfterAQuickDelay() {
        XCTAssertEqual(SenkoMotion.checkDraw(isOn: true, reduceMotion: false),
                       SenkoCheckDraw(duration: 220, delay: 120))
    }

    func testCheckLeavesQuicklyWithoutDelay() {
        XCTAssertEqual(SenkoMotion.checkDraw(isOn: false, reduceMotion: false),
                       SenkoCheckDraw(duration: 120, delay: 0))
    }

    func testCheckDoesNotDrawUnderReduceMotion() {
        for isOn in [true, false] {
            XCTAssertEqual(SenkoMotion.checkDraw(isOn: isOn, reduceMotion: true),
                           SenkoCheckDraw(duration: 0, delay: 0), "isOn \(isOn)")
        }
    }

    func testCheckPointsAreFractionsInsideTheUnitSquare() {
        XCTAssertEqual(SenkoCheckShape.points,
                       [CGPoint(x: 0.21, y: 0.52), CGPoint(x: 0.40, y: 0.71), CGPoint(x: 0.79, y: 0.31)])
        for point in SenkoCheckShape.points {
            XCTAssertTrue((0...1).contains(point.x) && (0...1).contains(point.y), "\(point)")
        }
    }

    func testCheckPathStaysInsideItsRect() {
        let rect = CGRect(x: 0, y: 0, width: 18, height: 18)
        let bounds = SenkoCheckShape().path(in: rect).boundingRect
        XCTAssertFalse(bounds.isEmpty)
        XCTAssertTrue(rect.contains(bounds), "\(bounds)")
    }

    // MARK: Rolling count

    func testCountRollsUpWhenItGrows() {
        XCTAssertEqual(SenkoMotion.roll(from: 2, to: 3), .up)
        XCTAssertEqual(SenkoMotion.roll(from: 9, to: 10), .up)
        XCTAssertEqual(SenkoMotion.roll(from: Int.max - 1, to: Int.max), .up)
    }

    func testCountRollsDownWhenItShrinks() {
        XCTAssertEqual(SenkoMotion.roll(from: 3, to: 2), .down)
        XCTAssertEqual(SenkoMotion.roll(from: 100, to: 99), .down)
        XCTAssertEqual(SenkoMotion.roll(from: 0, to: -1), .down)
    }

    func testAnUnchangedCountDoesNotRoll() {
        XCTAssertEqual(SenkoMotion.roll(from: 5, to: 5), SenkoRollDirection.none)
    }

    // MARK: Reveal

    func testARevealClosesFasterThanItOpens() {
        XCTAssertEqual(SenkoMotion.Token.emphasized.exit, .standard)
    }

    func testChevronTurnsToPointDownInBothDirections() {
        for rightToLeft in [false, true] {
            XCTAssertEqual(SenkoMotion.chevronDegrees(isOpen: false, rightToLeft: rightToLeft), 0)
        }
        XCTAssertEqual(SenkoMotion.chevronDegrees(isOpen: true, rightToLeft: false), 90)
        XCTAssertEqual(SenkoMotion.chevronDegrees(isOpen: true, rightToLeft: true), -90)
    }

    // MARK: Row change

    func testARowChangeRunsItsBodyOnceAndReturnsItsValue() {
        var runs = 0
        let result = withSenkoRowChange { () -> String in
            runs += 1
            return "removed"
        }
        XCTAssertEqual(result, "removed")
        XCTAssertEqual(runs, 1)
    }

    // MARK: Staggered entrance

    func testEntranceDelaysStepByOrderAndStopAtTheSixthItem() {
        XCTAssertEqual(SenkoMotion.staggerDelay(order: 0), 0)
        XCTAssertEqual(SenkoMotion.staggerDelay(order: 1), 0.045, accuracy: 1e-9)
        XCTAssertEqual(SenkoMotion.staggerDelay(order: 5), 0.225, accuracy: 1e-9)
        XCTAssertEqual(SenkoMotion.staggerDelay(order: 6), 0.225, accuracy: 1e-9)
        XCTAssertEqual(SenkoMotion.staggerDelay(order: 40), 0.225, accuracy: 1e-9)
        XCTAssertEqual(SenkoMotion.staggerDelay(order: -3), 0)
    }

    func testANewEntranceHasNotPlayed() {
        XCTAssertFalse(SenkoEntrance().hasPlayed)
    }

    func testAPlayedEntranceStaysPlayed() {
        let entrance = SenkoEntrance()
        entrance.markPlayed()
        entrance.markPlayed()
        XCTAssertTrue(entrance.hasPlayed)
    }

    // MARK: Settle

    func testASlowReleaseRestsAtTheNearestStop() {
        XCTAssertEqual(SenkoSettle.target(position: 100, velocity: 0, stops: [0, 300]), 0)
    }

    func testAFlickCarriesToTheStopItIsHeadingFor() {
        XCTAssertEqual(SenkoSettle.target(position: 100, velocity: 400, stops: [0, 300]), 300)
    }

    func testATieGoesToTheLowerStopInAnyOrder() {
        XCTAssertEqual(SenkoSettle.target(position: 150, velocity: 0, stops: [0, 300]), 0)
        XCTAssertEqual(SenkoSettle.target(position: 150, velocity: 0, stops: [300, 0, 300, 0]), 0)
    }

    func testWithNoStopsTheSurfaceStaysWhereItIs() {
        XCTAssertEqual(SenkoSettle.target(position: 50, velocity: 0, stops: []), 50)
        XCTAssertEqual(SenkoSettle.target(position: 50, velocity: 900, stops: []), 50)
    }

    func testTheOnlyStopAlwaysWins() {
        XCTAssertEqual(SenkoSettle.target(position: 50, velocity: 900, stops: [70]), 70)
    }

    func testAVelocityThatIsNotANumberCountsAsStill() {
        for velocity in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertEqual(SenkoSettle.target(position: 200, velocity: velocity, stops: [0, 300]), 300, "\(velocity)")
            XCTAssertEqual(SenkoSettle.target(position: 50, velocity: velocity, stops: [0, 300]), 0, "\(velocity)")
        }
    }

    func testADragPastAnEndIsResisted() {
        XCTAssertEqual(SenkoSettle.resisted(-10, in: 0...300), -3, accuracy: 1e-9)
        XCTAssertEqual(SenkoSettle.resisted(310, in: 0...300), 303, accuracy: 1e-9)
        XCTAssertEqual(SenkoSettle.resisted(120, in: 0...300), 120)
    }

    func testTheSettleSpringStartsAtTheReleaseVelocityRelativeToTheDistance() {
        XCTAssertEqual(SenkoSettle.animation(velocity: 500, distance: 250, reduceMotion: false),
                       SenkoSettle.animation(velocity: 2, distance: 1, reduceMotion: false))
        XCTAssertNotEqual(SenkoSettle.animation(velocity: 500, distance: 250, reduceMotion: false),
                          SenkoSettle.animation(velocity: 0, distance: 250, reduceMotion: false))
    }

    func testASettleWithNowhereToGoHasNoStartingVelocity() {
        let still = SenkoSettle.animation(velocity: 0, distance: 1, reduceMotion: false)
        XCTAssertNotNil(still)
        XCTAssertEqual(SenkoSettle.animation(velocity: 500, distance: 0, reduceMotion: false), still)
        XCTAssertEqual(SenkoSettle.animation(velocity: .nan, distance: 100, reduceMotion: false), still)
    }

    func testReduceMotionLandsASettleAtOnce() {
        XCTAssertNil(SenkoSettle.animation(velocity: 500, distance: 100, reduceMotion: true))
    }
}
