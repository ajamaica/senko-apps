import Foundation
import XCTest
@testable import Senko

/// After a restore the finished screen says what was held back or left out:
/// connected services waiting for review, services refused and environment
/// variables not restored, with the names (never values) of what was left out.
final class RestoreLeftOutSummaryTests: XCTestCase {
    private func report(services: BackupCategoryReport? = nil, variables: BackupCategoryReport? = nil) -> BackupImportReport {
        var report = BackupImportReport()
        report.categories[.mcpServers] = services
        report.categories[.environmentVariables] = variables
        return report
    }

    func testTheSummaryCountsEachCategoryAndNamesWhatWasLeftOut() {
        let services = BackupCategoryReport(imported: 2, updated: 1, skipped: 2, waitingForReview: 3,
                                            notRestoredNames: ["made-up-both", "made-up-hidden"])
        let variables = BackupCategoryReport(imported: 1, skipped: 5,
                                             notRestoredNames: ["HTTPS_PROXY", "LD_PRELOAD", "MADE_UP_BASE_URL", "PATH", "PS1"])
        let presentation = RestorePresentation(report: report(services: services, variables: variables), manifest: nil)
        XCTAssertEqual(presentation.leftOut.map(\.summary), [
            AppLocalized("\(3) connected services wait for your review in Settings"),
            AppLocalized("\(2) connected services were not restored"),
            AppLocalized("\(5) environment variables were not restored"),
        ])
        XCTAssertEqual(presentation.leftOut.map(\.names), [[], ["made-up-both", "made-up-hidden"],
                                                           ["HTTPS_PROXY", "LD_PRELOAD", "MADE_UP_BASE_URL", "PATH", "PS1"]])
    }

    func testTheEnglishWordingIsPlain() throws {
        try XCTSkipUnless(AppBundle.locale.language.languageCode?.identifier == "en", "English wording only")
        let one = RestorePresentation(report: report(services: BackupCategoryReport(waitingForReview: 1),
                                                     variables: BackupCategoryReport(notRestoredNames: ["PATH"])), manifest: nil)
        XCTAssertEqual(one.leftOut.map(\.summary), ["1 connected service waits for your review in Settings",
                                                    "1 environment variable was not restored"])
        let many = RestorePresentation(report: report(services: BackupCategoryReport(waitingForReview: 3,
                                                                                     notRestoredNames: ["a", "b"])), manifest: nil)
        XCTAssertEqual(many.leftOut.map(\.summary), ["3 connected services wait for your review in Settings",
                                                     "2 connected services were not restored"])
    }

    func testNothingLeftOutShowsNothingAndARolledBackCategoryIsNotSummarised() {
        XCTAssertEqual(RestorePresentation(report: report(services: BackupCategoryReport(imported: 0)), manifest: nil).leftOut, [])
        var rolledBack = report(services: BackupCategoryReport(waitingForReview: 2, notRestoredNames: ["x"]))
        rolledBack.rolledBack = [.mcpServers]
        XCTAssertEqual(RestorePresentation(report: rolledBack, manifest: nil).leftOut, [], "nothing of it stayed")
    }

    /// A crafted backup with thousands of names shows the first 50 and a count of the rest.
    func testLongListsShowTheFirstFiftyAndACountOfTheRest() {
        let names = (0..<5_000).map { String(format: "MADE_UP_%04d", $0) }
        let presentation = RestorePresentation(report: report(variables: BackupCategoryReport(notRestoredNames: names)), manifest: nil)
        let shown = presentation.leftOut.first?.names ?? []
        XCTAssertEqual(shown.count, 51)
        XCTAssertEqual(Array(shown.prefix(50)), Array(names.prefix(50)))
        XCTAssertEqual(shown.last, AppLocalized("and \(4_950) more"))
        XCTAssertEqual(presentation.leftOut.first?.summary, AppLocalized("\(5_000) environment variables were not restored"))
    }

    /// A name from a backup cannot hide, pad or reorder the list.
    func testNamesShowInvisibleCharactersAsCodes() {
        XCTAssertEqual(RestorePresentation.shownName("made\u{202E}up"), "made⟨U+202E⟩up")
        XCTAssertEqual(RestorePresentation.shownName("a\u{3164}b\u{0007}"), "a⟨U+3164⟩b⟨U+0007⟩")
        XCTAssertEqual(RestorePresentation.shownName("Café"), "Café", "letters stay as they are")
        XCTAssertEqual(RestorePresentation.shownName(String(repeating: "x", count: 300)), String(repeating: "x", count: 120) + "…")
    }

    /// The variables a restore leaves out are named as the store would key them.
    func testVariablesNotRestoredAreNamed() {
        let incoming = ["made_up_api_key", "PATH", "https_proxy", "PATH", " ", "MADE_UP_BASE_URL"].enumerated().map {
            BackupEnvVarRecord(id: "\($0.offset)", key: $0.element, createdAt: Date(), note: "")
        }
        XCTAssertEqual(BackupImporter.envVarsNotRestored(incoming), ["HTTPS_PROXY", "MADE_UP_BASE_URL", "PATH"])
    }

    /// Refused connected services are named; nothing is written for them.
    @MainActor
    func testRefusedServicesAreNamed() throws {
        let both = Data(#"{"mcpServers":{"made-up-both":{"url":"https://mcp.made-up.test/","command":"sh","updatedAt":5},"made-up-hidden":{"url":"https://mcp.made-up.test/","oauth":{"clientId":"x"},"updatedAt":5}}}"#.utf8)
        let waitingBefore = MCPStore.shared.restoredForReview
        let result = try MCPStore.shared.mergeBackupServers(both)
        XCTAssertEqual(result.refused, 2)
        XCTAssertEqual(result.refusedNames, ["made-up-both", "made-up-hidden"])
        XCTAssertEqual(MCPStore.shared.restoredForReview, waitingBefore, "nothing waits for a refused entry")
    }
}
