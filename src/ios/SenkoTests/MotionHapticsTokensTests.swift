import SwiftUI
import XCTest
@testable import Senko

/// The shared motion tokens: four durations, one curve, and nothing moving under Reduce Motion.
final class SenkoMotionTokenTests: XCTestCase {
    func testEachTokenHasItsDuration() {
        XCTAssertEqual(SenkoMotion.Token.quick.duration, 0.12)
        XCTAssertEqual(SenkoMotion.Token.standard.duration, 0.22)
        XCTAssertEqual(SenkoMotion.Token.emphasized.duration, 0.32)
        XCTAssertEqual(SenkoMotion.Token.entrance.duration, 0.48)
        XCTAssertEqual(SenkoMotion.Token.allCases.map(\.duration), [SenkoMotion.quick, SenkoMotion.standard,
                                                                    SenkoMotion.emphasized, SenkoMotion.entrance])
    }

    func testATokenIsTheSharedEaseOutCurveAtItsDuration() {
        for token in SenkoMotion.Token.allCases {
            XCTAssertEqual(Animation.senko(token), SenkoMotion.ease(token.duration), "\(token)")
            XCTAssertEqual(SenkoMotion.animation(token, reduceMotion: false), .senko(token), "\(token)")
        }
        XCTAssertNotEqual(Animation.senko(.quick), .senko(.standard))
    }

    func testReduceMotionGivesNoAnimation() {
        for token in SenkoMotion.Token.allCases {
            XCTAssertNil(SenkoMotion.animation(token, reduceMotion: true), "\(token)")
        }
    }

    @MainActor func testUIKitChangesLandAtOnceUnderReduceMotion() {
        let view = UIView()
        view.alpha = 0
        var finished = false
        SenkoMotion.animate(.standard, reduceMotion: true, animations: { view.alpha = 1 }, completion: { finished = true })
        XCTAssertEqual(view.alpha, 1)
        XCTAssertTrue(finished)
    }
}

/// One rule for every pull-away surface: far enough, or flicked.
final class DismissGestureTests: XCTestCase {
    func testDistanceAloneDismisses() {
        XCTAssertFalse(DismissGesture.shouldDismiss(translation: 79))
        XCTAssertTrue(DismissGesture.shouldDismiss(translation: 80))
        XCTAssertFalse(DismissGesture.shouldDismiss(translation: 39, surface: .small))
        XCTAssertTrue(DismissGesture.shouldDismiss(translation: 40, surface: .small))
    }

    func testAFlickDismissesBeforeTheDistance() {
        // 20 pt travelled, heading 0.2 s further at 700 pt/s: 160 pt.
        XCTAssertTrue(DismissGesture.shouldDismiss(translation: 20, velocity: 700))
        XCTAssertFalse(DismissGesture.shouldDismiss(translation: 20, velocity: 600))
        XCTAssertTrue(DismissGesture.shouldDismiss(translation: 10, velocity: 350, surface: .small))
        XCTAssertFalse(DismissGesture.shouldDismiss(translation: 10, velocity: 300, surface: .small))
    }

    func testADragThatEndsBehindItsStartNeverDismisses() {
        XCTAssertFalse(DismissGesture.shouldDismiss(translation: 0, velocity: 5000))
        XCTAssertFalse(DismissGesture.shouldDismiss(translation: -30, velocity: 5000))
        XCTAssertFalse(DismissGesture.shouldDismiss(translation: -120, surface: .small))
    }

    func testPastTheDistanceDismissesEvenWhileSlowingBack() {
        XCTAssertTrue(DismissGesture.shouldDismiss(translation: 120, velocity: -400))
    }

    func testArmedIsTheDistanceWithoutVelocity() {
        XCTAssertFalse(DismissGesture.isArmed(translation: 79.5))
        XCTAssertTrue(DismissGesture.isArmed(translation: 80))
        XCTAssertTrue(DismissGesture.isArmed(translation: 40, surface: .small))
        XCTAssertFalse(DismissGesture.isArmed(translation: 40))
    }

    @MainActor func testTheImageViewerTicksOnceOnArmingAndAFlickDismisses() {
        var events: [SenkoHaptics.Event] = []
        SenkoHaptics.observer = { events.append($0) }
        defer { SenkoHaptics.observer = nil }
        let view = NativeImageViewport(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        var dismissed = 0
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in }
        view.configure(image: picture, maximum: 3, verticalOnly: false, dismiss: { dismissed += 1 }, tap: nil)
        view.updatePull(.changed, translation: CGPoint(x: 0, y: 30))
        XCTAssertEqual(events, [])
        view.updatePull(.changed, translation: CGPoint(x: 0, y: 90))
        view.updatePull(.changed, translation: CGPoint(x: 0, y: 130))
        XCTAssertEqual(events, [.thresholdCrossed])
        view.updatePull(.changed, translation: CGPoint(x: 0, y: 30))
        view.updatePull(.ended, translation: CGPoint(x: 0, y: 30))
        XCTAssertEqual(dismissed, 0)
        view.updatePull(.ended, translation: CGPoint(x: 0, y: 30), velocity: CGPoint(x: 0, y: 900))
        XCTAssertEqual(dismissed, 1)
    }
}

/// Haptics by meaning, and one tick for a swipe-to-send.
@MainActor final class SenkoHapticsTests: XCTestCase {
    /// Runs `body` and returns the haptics it played.
    private func played(_ body: () -> Void) -> [SenkoHaptics.Event] {
        var events: [SenkoHaptics.Event] = []
        SenkoHaptics.observer = { events.append($0) }
        defer { SenkoHaptics.observer = nil }
        body()
        return events
    }

    func testEveryEventPlays() {
        let events = played { SenkoHaptics.Event.allCases.forEach { SenkoHaptics.play($0) } }
        XCTAssertEqual(events, SenkoHaptics.Event.allCases)
    }

    func testASwipeSendTicksOnArmingAndNotAgainOnSend() {
        // What the composer does: the arming update plays, the send it releases into is silenced.
        let context = SwipeToSend.Context(hasSelection: false, swipeAllowed: true, voiceActive: false, hasText: true)
        let armed = SwipeToSend.changed(context, translation: CGSize(width: 0, height: -SwipeToSend.threshold),
                                        location: .zero, progress: 0, anchor: 0)
        XCTAssertTrue(armed.haptic)
        let events = played {
            if armed.haptic { SenkoHaptics.play(.thresholdCrossed) }
            SenkoHaptics.silenced { SenkoHaptics.play(.lightTap) }
        }
        XCTAssertEqual(events, [.thresholdCrossed])
    }

    func testAnOrdinarySendStillTaps() {
        let events = played {
            SenkoHaptics.silenced {}
            SenkoHaptics.play(.lightTap)
        }
        XCTAssertEqual(events, [.lightTap])
    }
}
