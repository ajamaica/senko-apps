import XCTest
@testable import Senko

/// Where the slide thumbnails go in the Office app shell. The layout itself is the shell's (OfficeShellRulesTests).
final class SlidesLayoutTests: XCTestCase {
    private struct Row { let layout: OfficeShellLayout; let w, h: Double; let rail, strip: Bool }
    private let rows: [Row] = [
        Row(layout: .phone, w: 393, h: 852, rail: false, strip: true),     // iPhone portrait
        Row(layout: .phone, w: 852, h: 393, rail: true, strip: false),     // iPhone landscape
        Row(layout: .phone, w: 800, h: 450, rail: false, strip: true),     // just roomy
        Row(layout: .phone, w: 700, h: 419, rail: true, strip: false),     // just under roomy
        Row(layout: .phone, w: 700, h: 420, rail: false, strip: true),     // roomy threshold
        Row(layout: .phone, w: 560, h: 400, rail: false, strip: false),    // short and narrow: neither
        Row(layout: .folded, w: 466, h: 678, rail: false, strip: true),    // iPhone Duo outer
        Row(layout: .wide, w: 669, h: 951, rail: true, strip: false),      // iPhone Duo inner
        Row(layout: .wide, w: 1366, h: 1024, rail: true, strip: false),    // iPad landscape
    ]

    func testTheThumbnailsFollowTheShellsLayoutAndTheWindow() {
        for row in rows {
            let size = CGSize(width: row.w, height: row.h), at = "\(row.layout) \(row.w)×\(row.h)"
            XCTAssertEqual(SlidesLayout.usesRail(row.layout, size: size), row.rail, "rail at \(at)")
            XCTAssertEqual(SlidesLayout.usesStrip(row.layout, size: size, typing: false), row.strip, "strip at \(at)")
            XCTAssertFalse(SlidesLayout.usesStrip(row.layout, size: size, typing: true), "typed notes take the strip's room at \(at)")
        }
    }

    func testTheStripsHeights() {
        XCTAssertEqual(SlidesLayout.stripHeight(.folded), 58)
        XCTAssertEqual(SlidesLayout.stripHeight(.phone), 64)
    }
}
