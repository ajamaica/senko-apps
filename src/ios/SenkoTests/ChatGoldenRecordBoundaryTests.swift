import XCTest

final class ChatGoldenRecordBoundaryTests: XCTestCase {
    private let row = "- \"Hello\" id=userMessage traits=text"

    func testOptionalFinalSeparatorDoesNotChangeTheRecord() {
        XCTAssertEqual(ChatGolden.canonicalRecord(row + "\n"), ChatGolden.canonicalRecord(row))
        XCTAssertEqual(ChatGolden.canonicalRecord(""), "")
    }

    func testExtraBlankRecordsRemainSignificant() {
        XCTAssertNotEqual(ChatGolden.canonicalRecord(row + "\n\n"), ChatGolden.canonicalRecord(row))
        XCTAssertNotEqual(ChatGolden.canonicalRecord("## first\n\n" + row),
                          ChatGolden.canonicalRecord("## first\n" + row))
    }

    func testLabelWhitespaceAndLineEndingDifferencesRemainSignificant() {
        XCTAssertNotEqual(ChatGolden.canonicalRecord(row + " \n"), ChatGolden.canonicalRecord(row))
        XCTAssertNotEqual(ChatGolden.canonicalRecord(row + "\r\n"), ChatGolden.canonicalRecord(row))
    }

    func testMissingStaticTextTraitStillFailsPortableComparison() {
        let withoutTrait = "- \"Hello\" id=userMessage\n"
        XCTAssertNotEqual(ChatGolden.canonicalRecord(ChatGolden.portable(withoutTrait, .identifiers)),
                          ChatGolden.canonicalRecord(ChatGolden.portable(row, .identifiers)))
    }

    func testIdentifierAndLabelChangesStillFailPortableComparison() {
        for changed in ["- \"Different\" id=userMessage traits=text", "- \"Hello\" id=other traits=text"] {
            XCTAssertNotEqual(ChatGolden.canonicalRecord(ChatGolden.portable(changed, .identifiers)),
                              ChatGolden.canonicalRecord(ChatGolden.portable(row, .identifiers)))
        }
    }
}
