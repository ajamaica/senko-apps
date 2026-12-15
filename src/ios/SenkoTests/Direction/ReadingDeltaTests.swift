import SwiftUI
import XCTest
@testable import Senko

final class ReadingDeltaTests: XCTestCase {
    func testRightToLeftNegatesForwardDelta() {
        XCTAssertEqual(readingDelta(10, in: .rightToLeft), -10)
    }

    func testLeftToRightKeepsForwardDelta() {
        XCTAssertEqual(readingDelta(10, in: .leftToRight), 10)
    }

    func testReadingXMeasuresFromTheLeadingEdge() {
        XCTAssertEqual(readingX(30, width: 200, in: .leftToRight), 30)
        XCTAssertEqual(readingX(30, width: 200, in: .rightToLeft), 170)
        XCTAssertEqual(readingX(0, width: 200, in: .rightToLeft), 200)
    }

    /// The conversion is its own inverse in both directions.
    func testReadingXRoundTrips() {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            for x in [0, 30, 100, 200] as [CGFloat] {
                XCTAssertEqual(readingX(readingX(x, width: 200, in: direction), width: 200, in: direction), x)
            }
        }
    }
}
