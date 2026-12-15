import XCTest
@testable import Senko

/// Effect-catalog strings are looked up under their catalog key for their role (the "Frame" effect is a border, an
/// option "Center" an alignment), translated, with the English as the fallback for anything new.
@MainActor
final class VideoEffectTextTests: XCTestCase {
    private var german: Bundle {
        get throws { try XCTUnwrap(Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:))) }
    }

    func testRolesPickTheirKeys() {
        XCTAssertEqual(videoEffectKey("Frame", .name), "Frame (border)")
        XCTAssertEqual(videoEffectKey("Center", .label), "Center (point)")
        XCTAssertEqual(videoEffectKey("Center", .option), "Center (alignment)")
        XCTAssertEqual(videoEffectKey("Mix", .label), "Mix (wet/dry)")
        XCTAssertEqual(videoEffectKey("Gaussian blur", .name), "Gaussian blur")
    }

    func testTranslatedUnderItsKey() throws {
        let de = try german
        XCTAssertEqual(videoEffectText("Gaussian Blur", .name, bundle: de), "Gaußscher Weichzeichner")
        XCTAssertEqual(videoEffectText("Frame", .name, bundle: de), "Rahmen")
        XCTAssertEqual(videoEffectText("Center", .option, bundle: de), "Mittig")
        XCTAssertEqual(videoEffectText("Center", .label, bundle: de), "Mitte")
    }

    func testEnglishFallbackForAnythingNew() throws {
        XCTAssertEqual(videoEffectText("Brand New Glow…", .name, bundle: try german), "Brand new glow")
        XCTAssertEqual(videoEffectText("31.5 Hz", .label, bundle: try german), "31.5 Hz")
    }
}
