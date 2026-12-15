import XCTest
@testable import Senko

final class SenkoWatchProtocolTests: XCTestCase {
    private func ledgerURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("runs.json")
    }

    func testLostAcknowledgementCannotExecuteAgainAfterRelaunch() throws {
        let url = try ledgerURL()
        let command = SenkoWatchProtocol.Command(action: .submit, prompt: "Add a reminder")
        var original = try SenkoWatchLedger(url: url)
        XCTAssertTrue(try original.accept(command))
        XCTAssertFalse(try original.accept(command))
        var relaunched = try SenkoWatchLedger(url: url)
        XCTAssertFalse(try relaunched.accept(command))
        XCTAssertEqual(relaunched.runs.count, 1)
        XCTAssertEqual(relaunched.runs.first?.state, .interrupted)
    }

    func testCompletedTaskKeepsItsReceipt() throws {
        let url = try ledgerURL()
        let command = SenkoWatchProtocol.Command(action: .submit, prompt: "Check my schedule")
        var ledger = try SenkoWatchLedger(url: url)
        XCTAssertTrue(try ledger.accept(command))
        var run = try XCTUnwrap(ledger.runs.first)
        run.state = .completed
        run.reply = "Two events today"
        try ledger.update(run)
        var restored = try SenkoWatchLedger(url: url)
        XCTAssertFalse(try restored.accept(command))
        XCTAssertEqual(restored.runs.first?.reply, "Two events today")
        XCTAssertEqual(restored.runs.first?.state, .completed)
    }

    func testExpiredOrFutureCommandCannotRun() throws {
        let now = Date()
        var command = SenkoWatchProtocol.Command(action: .submit, prompt: "Turn on my lights")
        command.createdAt = now.addingTimeInterval(-121)
        var ledger = try SenkoWatchLedger(url: ledgerURL())
        XCTAssertThrowsError(try ledger.accept(command, now: now))
        command.createdAt = now.addingTimeInterval(31)
        XCTAssertThrowsError(try ledger.accept(command, now: now))
        XCTAssertTrue(ledger.runs.isEmpty)
    }

    func testInvalidPromptsAndProtocolAreRejected() throws {
        var command = SenkoWatchProtocol.Command(action: .submit, prompt: " \n ")
        XCTAssertThrowsError(try command.validate())
        command.prompt = String(repeating: "a", count: 2_001)
        XCTAssertThrowsError(try command.validate())
        command.prompt = "Hello"
        command.version = 999
        XCTAssertThrowsError(try command.validate())
    }

    func testCorruptReceiptFileFailsClosed() throws {
        let url = try ledgerURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: url)
        XCTAssertThrowsError(try SenkoWatchLedger(url: url))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "broken")
    }

    func testSnapshotFitsConnectivityBudgetWithMaximumUnicodeReplies() throws {
        let run = SenkoWatchProtocol.Run(id: UUID().uuidString, prompt: String(repeating: "😀", count: 2_000), reply: String(repeating: "😀", count: 2_000))
        let snapshot = SenkoWatchProtocol.Snapshot(runs: Array(repeating: run, count: 6))
        // The transport must bound both fields, including multi-byte characters.
        XCTAssertLessThan(try JSONEncoder().encode(snapshot.bounded()).count, SenkoWatchProtocol.maximumMessageBytes)
    }

    /// Home, the widget and the Watch must agree on what shows before anything is pinned.
    func testDefaultPinsAreTheTasksHomeShows() {
        XCTAssertEqual(SenkoHomeTask.pinned(SenkoHomeTask.defaultPins).map(\.id), ["event", "contacts"])
    }

    func testWatchFailureTextKeepsOnlyTheReason() {
        XCTAssertEqual(SenkoWatchBridge.watchFailureText("Provider error: ⚠️ Senko (Senko): Provider error: A Senko subscription is required to use this service."),
                       "A Senko subscription is required to use this service.")
        XCTAssertEqual(SenkoWatchBridge.watchFailureText("⚠️ Mock (Watch test) (Mock OK): Incorrect API key provided."), "Incorrect API key provided.")
        // As a rejected key reaches the bridge: nested brackets, the reason twice, then the raw body.
        XCTAssertEqual(SenkoWatchBridge.watchFailureText("Mock Fail (Mock (Watch test)): Invalid API key\nInvalid API key: HTTP 401: {\"error\": {\"message\": \"Incorrect API key provided.\", \"code\": \"invalid_api_key\"}}"),
                       "Invalid API key")
        XCTAssertEqual(SenkoWatchBridge.watchFailureText("On-device models only run while Senko is open. Open Senko and try again."),
                       "On-device models only run while Senko is open. Open Senko and try again.")
        // A sentence with a colon and brackets of its own is not a wrapper.
        XCTAssertEqual(SenkoWatchBridge.watchFailureText("The request timed out."), "The request timed out.")
        XCTAssertEqual(SenkoWatchBridge.watchFailureText("Provider error: "), "Provider error: ")
    }
}
