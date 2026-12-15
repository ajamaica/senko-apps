import XCTest
@testable import Senko

final class EraseGateTests: XCTestCase {
    func testWhenErasingMustWait() {
        let busy = "Turn off iCloud sync and stop active tasks and terminal commands before trying again."
        XCTAssertNil(EraseGate.blocked(syncOn: false, activeSessions: 0, runningSessions: 0, runningCommands: false, windows: 1))
        XCTAssertNil(EraseGate.blocked(syncOn: false, activeSessions: 0, runningSessions: 0, runningCommands: false, windows: 0))
        XCTAssertEqual(EraseGate.blocked(syncOn: true, activeSessions: 0, runningSessions: 0, runningCommands: false, windows: 1), busy)
        XCTAssertEqual(EraseGate.blocked(syncOn: false, activeSessions: 1, runningSessions: 0, runningCommands: false, windows: 1), busy)
        XCTAssertEqual(EraseGate.blocked(syncOn: false, activeSessions: 0, runningSessions: 2, runningCommands: false, windows: 1), busy)
        XCTAssertEqual(EraseGate.blocked(syncOn: false, activeSessions: 0, runningSessions: 0, runningCommands: true, windows: 3), busy)
        XCTAssertEqual(EraseGate.blocked(syncOn: false, activeSessions: 0, runningSessions: 0, runningCommands: false, windows: 2),
                       "Close the other Senko windows before erasing conversations.")
    }

    func testPreviewTextReading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc€".utf8.dropLast()).write(to: url)
        XCTAssertEqual(ExportPreviewText.read(url), "abc")
        try Data(String(repeating: "x", count: 30).utf8).write(to: url)
        XCTAssertEqual(ExportPreviewText.read(url, limit: 10), String(repeating: "x", count: 10) + "\n\n…")
        XCTAssertEqual(ExportPreviewText.read(URL(fileURLWithPath: "/no/such/file")), "")
        // Too short to trim, or broken further back than a cut character: decoded leniently.
        try Data([0x61, 0xFF]).write(to: url)
        XCTAssertEqual(ExportPreviewText.read(url), "a\u{FFFD}")
        try Data([0x61, 0x62, 0x63, 0xFF, 0xFF, 0xFF, 0xFF]).write(to: url)
        XCTAssertEqual(ExportPreviewText.read(url), "abc\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}")
    }
}
