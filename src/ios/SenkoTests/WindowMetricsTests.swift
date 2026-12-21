import XCTest
@testable import Senko

/// [T-foldable-window-metrics] / [T-foldable-tabletop] Layout decisions for the
/// foldable iPhone (iPhone Duo, iOS 27.1): inner display 669×951pt, outer
/// 466×678pt.
final class WindowMetricsTests: XCTestCase {
    private let duoInnerPortrait = CGSize(width: 669, height: 951)
    private let duoInnerLandscape = CGSize(width: 951, height: 669)
    private let duoOuter = CGSize(width: 466, height: 678)

    // MARK: isExpanded

    func testUnfoldedFoldableIsExpandedInBothOrientations() {
        XCTAssertTrue(WindowMetrics.isExpanded(windowSize: duoInnerPortrait, idiom: .phone))
        XCTAssertTrue(WindowMetrics.isExpanded(windowSize: duoInnerLandscape, idiom: .phone))
    }

    func testFoldedAndSlabPhonesAreNotExpanded() {
        XCTAssertFalse(WindowMetrics.isExpanded(windowSize: duoOuter, idiom: .phone))
        // Pro Max, both orientations.
        XCTAssertFalse(WindowMetrics.isExpanded(windowSize: CGSize(width: 440, height: 956), idiom: .phone))
        XCTAssertFalse(WindowMetrics.isExpanded(windowSize: CGSize(width: 956, height: 440), idiom: .phone))
    }

    func testPadIsAlwaysExpanded() {
        // Narrow Slide Over / Stage Manager windows keep the iPad behavior.
        XCTAssertTrue(WindowMetrics.isExpanded(windowSize: CGSize(width: 320, height: 700), idiom: .pad))
    }

    // MARK: usesSplitNavigation

    func testUnfoldedDuoKeepsInputsInTheDetailColumn() {
        for size in [duoInnerPortrait, duoInnerLandscape] {
            XCTAssertTrue(WindowMetrics.usesSplitNavigation(windowSize: size, idiom: .phone))
        }
    }

    func testFoldedAndSlabPhonesKeepStackNavigation() {
        for size in [duoOuter, CGSize(width: 678, height: 466),
                     CGSize(width: 440, height: 956), CGSize(width: 956, height: 440)] {
            XCTAssertFalse(WindowMetrics.usesSplitNavigation(windowSize: size, idiom: .phone))
        }
    }

    func testPadAndDesktopWindowsRetainTheirSplitThreshold() {
        for idiom in [UIUserInterfaceIdiom.pad, .mac] {
            XCTAssertTrue(WindowMetrics.usesSplitNavigation(windowSize: CGSize(width: 700, height: 480), idiom: idiom))
            XCTAssertFalse(WindowMetrics.usesSplitNavigation(windowSize: CGSize(width: 699, height: 900), idiom: idiom))
            XCTAssertFalse(WindowMetrics.usesSplitNavigation(windowSize: CGSize(width: 900, height: 479), idiom: idiom))
        }
    }

    // MARK: tabletopCrease

    private func crease(_ posture: HingePosture, window: CGSize, frame: CGRect) -> CGFloat? {
        WindowMetrics.tabletopCrease(posture: posture, windowSize: window, frameInWindow: frame)
    }

    func testFullScreenViewInTabletopGetsMidlineCrease() {
        let frame = CGRect(origin: .zero, size: duoInnerLandscape)
        XCTAssertEqual(crease(.partiallyOpen, window: duoInnerLandscape, frame: frame), 334.5)
    }

    func testCreaseIsLocalToTheView() {
        // A sheet starting 60pt down the window sees the crease 60pt higher.
        let frame = CGRect(x: 100, y: 60, width: 600, height: 609)
        XCTAssertEqual(crease(.partiallyOpen, window: duoInnerLandscape, frame: frame), 274.5)
    }

    func testNoTabletopUnlessHalfOpen() {
        let frame = CGRect(origin: .zero, size: duoInnerLandscape)
        for posture in [HingePosture.unavailable, .closed, .fullyOpen] {
            XCTAssertNil(crease(posture, window: duoInnerLandscape, frame: frame), "\(posture)")
        }
    }

    func testNoTabletopInPortraitOrOnSmallWindows() {
        XCTAssertNil(crease(.partiallyOpen, window: duoInnerPortrait, frame: CGRect(origin: .zero, size: duoInnerPortrait)))
        let outerLandscape = CGSize(width: 678, height: 466)
        XCTAssertNil(crease(.partiallyOpen, window: outerLandscape, frame: CGRect(origin: .zero, size: outerLandscape)))
    }

    func testNoTabletopWhenViewDoesNotSpanTheCreaseWithRoom() {
        // Entirely below the crease.
        XCTAssertNil(crease(.partiallyOpen, window: duoInnerLandscape, frame: CGRect(x: 0, y: 400, width: 951, height: 269)))
        // Spans it, but leaves too little room on the lower half for controls.
        XCTAssertNil(crease(.partiallyOpen, window: duoInnerLandscape, frame: CGRect(x: 0, y: 0, width: 951, height: 420)))
        // Not measured yet.
        XCTAssertNil(crease(.partiallyOpen, window: duoInnerLandscape, frame: .zero))
    }

    func testMacIsAlwaysExpanded() {
        XCTAssertTrue(WindowMetrics.isExpanded(windowSize: CGSize(width: 500, height: 500), idiom: .mac))
        XCTAssertTrue(WindowMetrics.usesSplitNavigation(windowSize: CGSize(width: 1180, height: 780), idiom: .mac))
    }
}
