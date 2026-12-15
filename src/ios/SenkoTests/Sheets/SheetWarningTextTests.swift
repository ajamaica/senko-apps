import XCTest
@testable import Senko

/// `SheetWarningText` against src/shared/sheets/warnings.md (Android: SheetWarningTextTest): every
/// code of the table has a summary, and in English each one is the table's own summary.
@MainActor
final class SheetWarningTextTests: XCTestCase {
    private static let warnings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/sheets/warnings.md")

    /// `| `code` | effect | summary | message |` rows of warnings.md.
    private func table() throws -> [(code: String, summary: String)] {
        let text = try String(contentsOf: Self.warnings, encoding: .utf8)
        let row = try NSRegularExpression(pattern: #"^\| `([a-z_]+)` \| \w+ \| ([^|]*?) \|"#)
        return text.split(separator: "\n").compactMap { line in
            let line = String(line)
            guard let match = row.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let code = Range(match.range(at: 1), in: line), let summary = Range(match.range(at: 2), in: line) else { return nil }
            return (String(line[code]), line[summary].trimmingCharacters(in: .whitespaces))
        }
    }

    func testEveryCodeOfTheTableHasItsSummary() throws {
        try requireEnglishStrings()
        let rows = try table()
        XCTAssertGreaterThan(rows.count, 100, "warnings.md's table was read")
        for (code, summary) in rows {
            XCTAssertEqual(SheetWarningText.summary(code: code), summary, code)
        }
    }

    func testAnUnknownCodeKeepsTheEnginesSummary() {
        XCTAssertNil(SheetWarningText.summary(code: "a_code_from_a_newer_engine"))
        let warning = SheetWarning(code: "a_code_from_a_newer_engine", message: "message", effect: .dropped, summary: "Something new")
        XCTAssertEqual(SheetsDroppedList.summary(of: warning), "Something new")
    }
}
