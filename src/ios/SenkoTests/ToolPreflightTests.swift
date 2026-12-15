import XCTest

@testable import Senko

final class ToolPreflightTests: XCTestCase {
    func testFileEdit_emptyNewString_isAllowed() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests",
            method: "testFileEdit_emptyNewString_isAllowed")
    }

    func testFileEdit_missingNewString_isBlocked() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests",
            method: "testFileEdit_missingNewString_isBlocked")
    }

    func testFileEdit_nullNewString_isBlocked() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests",
            method: "testFileEdit_nullNewString_isBlocked")
    }

    func testFileEdit_emptyOldString_isStillBlocked() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests",
            method: "testFileEdit_emptyOldString_isStillBlocked")
    }

    func testShellExecute_emptyCommand_isBlocked() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests",
            method: "testShellExecute_emptyCommand_isBlocked")
    }

    func testShellExecute_validCommand_passes() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests",
            method: "testShellExecute_validCommand_passes")
    }

    func testUnknownTool_staysSilent() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests", method: "testUnknownTool_staysSilent")
    }

    func testEmptyArgs_isBlocked() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests", method: "testEmptyArgs_isBlocked")
    }

    func testWhitespaceOnlyString_passes() {
        FrozenAdmissionAuthContracts.verify(
            suite: "preflight", testClass: "ToolPreflightTests", method: "testWhitespaceOnlyString_passes")
    }

    func testFrozenAdmissionAuthContracts() {
        FrozenAdmissionAuthContracts.verify(suite: "preflight", testClass: "ToolPreflightTests", method: nil)
    }
}

final class ToolArgumentsJSONTests: XCTestCase {
    func testStrictJSONParsesUnchanged() {
        FrozenAdmissionAuthContracts.verify(
            suite: "json", testClass: "ToolArgumentsJSONTests", method: "testStrictJSONParsesUnchanged")
    }

    func testRawNewlinesAndTabsInsideStringsAreAccepted() {
        FrozenAdmissionAuthContracts.verify(
            suite: "json", testClass: "ToolArgumentsJSONTests",
            method: "testRawNewlinesAndTabsInsideStringsAreAccepted")
    }

    func testSingleQuoteEscapeBecomesAQuote() {
        FrozenAdmissionAuthContracts.verify(
            suite: "json", testClass: "ToolArgumentsJSONTests", method: "testSingleQuoteEscapeBecomesAQuote")
    }

    func testUnknownEscapeKeepsItsBackslash() {
        FrozenAdmissionAuthContracts.verify(
            suite: "json", testClass: "ToolArgumentsJSONTests", method: "testUnknownEscapeKeepsItsBackslash")
    }

    func testValidEscapesAreNotDoubled() {
        FrozenAdmissionAuthContracts.verify(
            suite: "json", testClass: "ToolArgumentsJSONTests", method: "testValidEscapesAreNotDoubled")
    }

    func testTruncatedInputStillFails() {
        FrozenAdmissionAuthContracts.verify(
            suite: "json", testClass: "ToolArgumentsJSONTests", method: "testTruncatedInputStillFails")
    }

    @MainActor
    func testRepairRecognisesTruncationWhenContentHasRawNewlines() {
        FrozenAdmissionAuthContracts.verify(
            suite: "json", testClass: "ToolArgumentsJSONTests",
            method: "testRepairRecognisesTruncationWhenContentHasRawNewlines")
    }

    func testFrozenAdmissionAuthContracts() {
        FrozenAdmissionAuthContracts.verify(suite: "json", testClass: "ToolArgumentsJSONTests", method: nil)
    }
}
