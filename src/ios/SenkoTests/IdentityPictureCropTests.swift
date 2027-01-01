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

    func testEachOfTheSixPicturesIsBundledWithAFocusInsideIt() {
        XCTAssertEqual(IdentityPictureCrop.focus.count, 6)
        XCTAssertTrue(IdentityPictureCrop.focus.allSatisfy { $0 > 0 && $0 < 1 })
        for name in ["OnboardingSheets", "OnboardingDocs", "OnboardingPhotos", "OnboardingSlides", "OnboardingWebsites", "OnboardingOrganize"] {
            XCTAssertNotNil(UIImage(named: name), name)
        }
    }
}
