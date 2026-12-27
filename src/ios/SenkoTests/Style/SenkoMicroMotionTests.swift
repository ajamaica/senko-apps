import SwiftUI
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

    func testADisabledOrLoadingActionButtonDoesNotScale() {
        XCTAssertTrue(SenkoActionButtonStyle.pressed(true, enabled: true, loading: false))
        XCTAssertFalse(SenkoActionButtonStyle.pressed(true, enabled: false, loading: false))
        XCTAssertFalse(SenkoActionButtonStyle.pressed(true, enabled: true, loading: true))
        XCTAssertFalse(SenkoActionButtonStyle.pressed(true, enabled: false, loading: true))
        XCTAssertFalse(SenkoActionButtonStyle.pressed(false, enabled: true, loading: false))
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

    // MARK: Confirm in place

    func testAConfirmationIsIgnoredWhileOneIsShowing() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        XCTAssertTrue(SenkoConfirmationClock.starts(showingUntil: nil, now: now))
        XCTAssertFalse(SenkoConfirmationClock.starts(showingUntil: now.addingTimeInterval(1), now: now))
        XCTAssertTrue(SenkoConfirmationClock.starts(showingUntil: now.addingTimeInterval(-0.01), now: now))
    }

    func testAConfirmationWordIsAPlainPhrase() {
        XCTAssertTrue(SenkoConfirmation.isPlainPhrase("Copied"))
        XCTAssertFalse(SenkoConfirmation.isPlainPhrase("%lld copied"))
        XCTAssertFalse(SenkoConfirmation.isPlainPhrase("Copied %@"))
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

    func testChevronTurnsAQuarterToPointDown() {
        XCTAssertEqual(SenkoMotion.chevronDegrees(isOpen: false), 0)
        XCTAssertEqual(SenkoMotion.chevronDegrees(isOpen: true), 90)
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

    // MARK: Passing note

    func testThePassingNoteRisesByTheRiseTokenAndNotUnderReduceMotion() {
        XCTAssertEqual(SenkoMotion.noteRise(reduceMotion: false), 8)
        XCTAssertEqual(SenkoMotion.noteRise(reduceMotion: false), SenkoMotion.rise)
        XCTAssertEqual(SenkoMotion.noteRise(reduceMotion: true), 0)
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

    /// A hard flick would carry the surface past its stop, so the settle starts no faster than would cover the
    /// distance left in the projection time. A gentler release keeps its speed.
    func testAHardFlickIsHeldToTheSpeedThatDoesNotPassTheStop() {
        XCTAssertEqual(SenkoSettle.startVelocity(400, distance: 200), 400)
        XCTAssertEqual(SenkoSettle.startVelocity(1000, distance: 200), 1000)
        XCTAssertEqual(SenkoSettle.startVelocity(4000, distance: 200), 1000)
        XCTAssertEqual(SenkoSettle.startVelocity(4000, distance: 20), 100)
        XCTAssertEqual(SenkoSettle.startVelocity(-4000, distance: -200), -1000)
        XCTAssertEqual(SenkoSettle.animation(velocity: 4000, distance: 200, reduceMotion: false),
                       SenkoSettle.animation(velocity: 1000, distance: 200, reduceMotion: false))
    }

    /// Moving away from the target is not what passes it: that speed is kept.
    func testAReleaseMovingAwayFromItsTargetKeepsItsSpeed() {
        XCTAssertEqual(SenkoSettle.startVelocity(-4000, distance: 200), -4000)
        XCTAssertEqual(SenkoSettle.startVelocity(4000, distance: -200), 4000)
    }

    func testASettleStartSpeedThatIsNotANumberCountsAsStill() {
        XCTAssertEqual(SenkoSettle.startVelocity(.nan, distance: 200), 0)
        XCTAssertEqual(SenkoSettle.startVelocity(.infinity, distance: 200), 0)
        XCTAssertEqual(SenkoSettle.startVelocity(500, distance: 0), 0)
    }

    /// The settle spring's own equation, stepped: started at the limit it passes its stop by under 1 % of the
    /// travel, which is what it does from rest.
    func testTheSettleSpringAtTheLimitDoesNotVisiblyPassItsStop() {
        let omega = 2 * Double.pi / SenkoMotion.settleResponse
        func passes(startingAt relative: Double) -> Double {
            var left = 1.0, speed = -relative, furthest = 0.0
            let step = 0.0001
            for _ in 0..<20_000 {
                speed += (-omega * omega * left - 2 * SenkoMotion.settleDamping * omega * speed) * step
                left += speed * step
                furthest = min(furthest, left)
            }
            return -furthest
        }
        let limit = Double(SenkoSettle.startVelocity(.greatestFiniteMagnitude, distance: 1))
        XCTAssertEqual(limit, 1 / SenkoSettle.projectionTime)
        XCTAssertLessThan(passes(startingAt: limit), 0.01)
        XCTAssertGreaterThan(passes(startingAt: 30), 0.1, "what a hard flick did before")
    }

    // MARK: Loops

    func testLoopsStopUnderReduceMotion() {
        for loop in [SenkoMotion.Loop.cycle, .pulse, .pass, .wave(order: 1)] {
            XCTAssertNil(SenkoMotion.loop(loop, reduceMotion: true))
            XCTAssertNotNil(SenkoMotion.loop(loop, reduceMotion: false))
        }
    }

    func testLoopsAreBuiltFromTheTokens() {
        XCTAssertEqual(SenkoMotion.loop(.cycle, reduceMotion: false),
                       Animation.linear(duration: SenkoMotion.loopCycle).repeatForever(autoreverses: false))
        XCTAssertEqual(SenkoMotion.loop(.pulse, reduceMotion: false),
                       SenkoMotion.ease(SenkoMotion.loopPulse).repeatForever(autoreverses: true))
        XCTAssertEqual(SenkoMotion.loop(.pass, reduceMotion: false),
                       Animation.linear(duration: SenkoMotion.loopPass).repeatForever(autoreverses: false))
        XCTAssertEqual(SenkoMotion.loop(.wave(order: 2), reduceMotion: false),
                       SenkoMotion.ease(SenkoMotion.entrance).repeatForever(autoreverses: true).delay(2 * SenkoMotion.quick))
        XCTAssertEqual(SenkoMotion.loop(.wave(order: 0), reduceMotion: false), SenkoMotion.loop(.wave(order: -3), reduceMotion: false))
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
