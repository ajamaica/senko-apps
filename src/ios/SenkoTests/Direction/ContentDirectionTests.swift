import SwiftUI
import XCTest
@testable import Senko

final class ContentDirectionTests: XCTestCase {
    func testCases() {
        let cases: [(String, LayoutDirection?)] = [
            ("مرحبا hello", .rightToLeft),
            ("hello مرحبا", .leftToRight),
            ("123 — مرحبا", .rightToLeft),
            ("  42 ", nil),
            ("", nil),
            ("שלום", .rightToLeft),
            ("ܫܠܡܐ", .rightToLeft),
            ("ދިވެހި", .rightToLeft),
            ("\u{FEFB}", .rightToLeft),
            ("١٢٣ abc", .leftToRight),
            ("😀 مرحبا", .rightToLeft),
            ("Привет", .leftToRight),
            ("你好", .leftToRight),
            ("؟ hello", .rightToLeft),
            ("\u{05BE}abc", .rightToLeft),
            ("\u{200F}hello", .rightToLeft),
            ("\u{200E}مرحبا", .leftToRight),
            ("\u{064E}abc", .leftToRight),
            ("\u{05B0}abc", .leftToRight),
            ("\u{061C}abc", .rightToLeft),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(ContentDirection.of(input), expected, "input: \(input.debugDescription)")
        }
    }
}
