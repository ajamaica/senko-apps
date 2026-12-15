import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The saved web app's swipe back: which edge it starts from, and when a finished swipe dismisses.
final class WebAppSwipeBackTests: XCTestCase {
    func testStartsFromTheEdgeWhereReadingStarts() {
        XCTAssertEqual(WebAppSwipeBack.edges(in: .leftToRight), .left)
        XCTAssertEqual(WebAppSwipeBack.edges(in: .rightToLeft), .right)
    }

    func testAGrazeOfTheEdgeDoesNotDismiss() {
        XCTAssertFalse(WebAppSwipeBack.dismisses(translationX: 0, velocityX: 0, in: .leftToRight))
        XCTAssertFalse(WebAppSwipeBack.dismisses(translationX: 12, velocityX: 40, in: .leftToRight))
        XCTAssertFalse(WebAppSwipeBack.dismisses(translationX: WebAppSwipeBack.minimumTravel - 1,
                                                 velocityX: WebAppSwipeBack.minimumSpeed - 1, in: .leftToRight))
    }

    func testEnoughTravelOrAFlickDismisses() {
        XCTAssertTrue(WebAppSwipeBack.dismisses(translationX: WebAppSwipeBack.minimumTravel, velocityX: 0, in: .leftToRight))
        XCTAssertTrue(WebAppSwipeBack.dismisses(translationX: 20, velocityX: WebAppSwipeBack.minimumSpeed, in: .leftToRight))
    }

    func testASwipeDrawnBackDoesNotDismiss() {
        XCTAssertFalse(WebAppSwipeBack.dismisses(translationX: 200, velocityX: -300, in: .leftToRight))
        XCTAssertFalse(WebAppSwipeBack.dismisses(translationX: -200, velocityX: -900, in: .leftToRight))
    }

    func testRightToLeftMirrorsTheSwipe() {
        XCTAssertTrue(WebAppSwipeBack.dismisses(translationX: -120, velocityX: -10, in: .rightToLeft))
        XCTAssertTrue(WebAppSwipeBack.dismisses(translationX: -20, velocityX: -600, in: .rightToLeft))
        XCTAssertFalse(WebAppSwipeBack.dismisses(translationX: 120, velocityX: 600, in: .rightToLeft))
        XCTAssertFalse(WebAppSwipeBack.dismisses(translationX: -120, velocityX: 300, in: .rightToLeft))
    }
}

/// When the Translate transcript follows a change to its bottom, and whether it animates.
final class VoiceTranscriptFollowTests: XCTestCase {
    private func action(_ change: VoiceTranscriptFollow.Change, up: Bool, reduce: Bool = false) -> VoiceTranscriptFollow.Action {
        VoiceTranscriptFollow.action(for: change, scrolledUp: up, reduceMotion: reduce)
    }

    func testAReaderWhoScrolledUpIsLeftAlone() {
        for change in [VoiceTranscriptFollow.Change.newTurn, .turnUpdate, .preview] {
            XCTAssertEqual(action(change, up: true), .stay, "\(change)")
            XCTAssertEqual(action(change, up: true, reduce: true), .stay, "\(change)")
        }
    }

    func testStreamedTextAndTheTypingPreviewFollowWithoutAnimation() {
        XCTAssertEqual(action(.turnUpdate, up: false), .jump)
        XCTAssertEqual(action(.preview, up: false), .jump)
    }

    func testANewTurnGlidesAtTheBottom() {
        XCTAssertEqual(action(.newTurn, up: false), .glide)
    }

    func testTheEditorAndTheJumpButtonAlwaysGoToTheBottom() {
        XCTAssertEqual(action(.typing, up: true), .glide)
        XCTAssertEqual(action(.jumpButton, up: true), .glide)
    }

    func testReduceMotionNeverAnimates() {
        for change in [VoiceTranscriptFollow.Change.newTurn, .turnUpdate, .typing, .preview, .jumpButton] {
            for up in [false, true] {
                XCTAssertNotEqual(action(change, up: up, reduce: true), .glide, "\(change) scrolledUp=\(up)")
            }
        }
        XCTAssertEqual(action(.newTurn, up: false, reduce: true), .jump)
        XCTAssertEqual(action(.jumpButton, up: true, reduce: true), .jump)
    }
}

/// Streamed chat text under Reduce Motion: no fade is scheduled, and none is left part-way.
final class TextFadeReduceMotionTests: XCTestCase {
    private func colors(_ storage: NSTextStorage) -> [UIColor?] {
        (0..<storage.length).map { storage.attribute(.foregroundColor, at: $0, effectiveRange: nil) as? UIColor }
    }

    func testReduceMotionSchedulesNothing() {
        let storage = NSTextStorage(string: "hello, world", attributes: [.foregroundColor: UIColor.red])
        var redraws = 0
        let animator = TextFadeAnimator(reduceMotion: { true }, requestRedraw: { redraws += 1 })
        animator.scheduleAnimation(for: NSRange(location: 0, length: storage.length), in: storage)
        XCTAssertTrue(colors(storage).allSatisfy { $0 == UIColor.red }, "text stays at full colour")
        XCTAssertEqual(redraws, 0, "nothing was touched, so nothing redraws")
    }

    func testTurningReduceMotionOnMidFadeRestoresTheTextAtOnce() {
        let storage = NSTextStorage(string: "one two three", attributes: [.foregroundColor: UIColor.blue])
        var reduce = false
        let animator = TextFadeAnimator(reduceMotion: { reduce }, requestRedraw: {})
        animator.scheduleAnimation(for: NSRange(location: 0, length: 7), in: storage)
        XCTAssertNotEqual(colors(storage).first ?? nil, UIColor.blue, "the fade began")

        reduce = true
        animator.scheduleAnimation(for: NSRange(location: 7, length: 6), in: storage)
        XCTAssertTrue(colors(storage).allSatisfy { $0 == UIColor.blue }, "\(colors(storage))")
    }
}
