import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The onboarding pictures are cropped around their paper model, not around the middle of the file.
final class IdentityPictureCropTests: XCTestCase {
    private let picture = CGSize(width: 1000, height: 1250)

    func testTheModelsCentreSitsInTheMiddleOfTheBox() {
        // Covering a 400 x 200 box draws the picture 400 x 500; a focus at 60% is 300 down the picture.
        let frame = IdentityPictureCrop.frame(of: picture, in: CGSize(width: 400, height: 200), focus: 0.6)
        XCTAssertEqual(frame, CGRect(x: 0, y: -200, width: 400, height: 500))
    }

    func testThePictureNeverLeavesAGapAtItsTopOrBottom() {
        let box = CGSize(width: 400, height: 200)
        XCTAssertEqual(IdentityPictureCrop.frame(of: picture, in: box, focus: 0.05).minY, 0)
        XCTAssertEqual(IdentityPictureCrop.frame(of: picture, in: box, focus: 0.95).maxY, box.height)
    }

    func testABoxTallerThanThePicturesShapeKeepsTheModelCentredAcross() {
        let frame = IdentityPictureCrop.frame(of: picture, in: CGSize(width: 200, height: 500), focus: 0.5)
        XCTAssertEqual(frame, CGRect(x: -100, y: 0, width: 400, height: 500))
    }

    func testExamplesPairUpOnlyOnTheSideRailAtOrdinaryTextSizes() {
        XCTAssertTrue(SenkoIntroduction.pairsExamples(sideRail: true, at: .large))
        XCTAssertTrue(SenkoIntroduction.pairsExamples(sideRail: true, at: .small))
        XCTAssertFalse(SenkoIntroduction.pairsExamples(sideRail: true, at: .xLarge))
        XCTAssertFalse(SenkoIntroduction.pairsExamples(sideRail: true, at: .accessibility1))
        XCTAssertFalse(SenkoIntroduction.pairsExamples(sideRail: false, at: .large))
    }

    func testASquareBoxShowsAModelsHeightOfThePictureAroundItsCentre() {
        // Side by side the box is square: it shows the full width and as much height, centred on the model.
        let frame = IdentityPictureCrop.frame(of: picture, in: CGSize(width: 100, height: 100 / IdentityPictureCrop.pairedShape),
                                              focus: IdentityPictureCrop.focus[5])
        XCTAssertEqual(frame.width, 100)
        XCTAssertEqual(frame.minY, 50 - 125 * IdentityPictureCrop.focus[5], accuracy: 0.001)
    }

    func testThePictureBoxTakesTheRoomItIsOfferedBetweenItsWidestAndTallestShape() {
        // 300 wide: 150 tall at the widest shape, 200 at the tallest.
        let shapes = IdentityPictureCrop.tallShape...IdentityPictureCrop.shape
        XCTAssertEqual(IdentityPictureCrop.height(forWidth: 300, offered: nil, shapes: shapes), 150)
        XCTAssertEqual(IdentityPictureCrop.height(forWidth: 300, offered: 90, shapes: shapes), 150)
        XCTAssertEqual(IdentityPictureCrop.height(forWidth: 300, offered: 180, shapes: shapes), 180)
        XCTAssertEqual(IdentityPictureCrop.height(forWidth: 300, offered: .infinity, shapes: shapes), 200)
        // Side by side the box stays square whatever it is offered.
        let square = IdentityPictureCrop.pairedShape...IdentityPictureCrop.pairedShape
        XCTAssertEqual(IdentityPictureCrop.height(forWidth: 120, offered: 400, shapes: square), 120)
    }

    func testEachOfTheSixPicturesIsBundledWithAFocusInsideIt() {
        XCTAssertEqual(IdentityPictureCrop.focus.count, 6)
        XCTAssertTrue(IdentityPictureCrop.focus.allSatisfy { $0 > 0 && $0 < 1 })
        for name in ["OnboardingSheets", "OnboardingDocs", "OnboardingPhotos", "OnboardingSlides", "OnboardingWebsites", "OnboardingOrganize"] {
            XCTAssertNotNil(UIImage(named: name), name)
        }
    }
}
