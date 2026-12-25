import XCTest
@testable import Senko

@MainActor
final class IntentAgentRunTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testCompletedWriteIsReplayedWithoutExecutingAgain() throws {
        let run = try IntentAgentRun(directory: directory())
        let args: [String: Any] = ["command": "apple-reminders create --title Test"]
        var writes = 0
        let (key, first) = try run.beginTool(id: "tool-1", name: "shell_execute", args: args)
        XCTAssertNil(first)
        writes += 1
        try run.completeTool(key: key, output: "reminder-id-1", succeeded: true, cancelled: false)
        let (_, replay) = try run.beginTool(id: "tool-2", name: "shell_execute", args: args)
        if replay == nil { writes += 1 }
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(replay?.output, "reminder-id-1")
    }

    func testCrashAfterDeviceWriteButBeforeReceiptCannotRepeatWrite() throws {
        let dir = try directory()
        let run = try IntentAgentRun(directory: dir)
        // Simulate a native write succeeding followed by process death before its
        // response was recorded. The write-ahead receipt is the only evidence left.
        _ = try run.beginTool(id: "original", name: "shell_execute", args: ["command": "apple-calendar create --title Test"])
        try run.bindSession("test-session")
        let recovered = try XCTUnwrap(IntentAgentRun.recover(sessionID: "test-session", directory: dir))
        XCTAssertEqual(recovered.record.state, .interrupted)
        XCTAssertThrowsError(try recovered.beginTool(id: "retry", name: "shell_execute", args: ["command": "apple-calendar create --title Test"]))
    }

    func testCompletedReceiptSurvivesRelaunch() throws {
        let dir = try directory()
        let run = try IntentAgentRun(directory: dir)
        try run.bindSession("saved-session")
        let args = ["command": "apple-calendar create --title Test"]
        let (key, _) = try run.beginTool(id: "original", name: "shell_execute", args: args)
        try run.completeTool(key: key, output: "event-123", succeeded: true, cancelled: false)
        let recovered = try XCTUnwrap(IntentAgentRun.recover(sessionID: "saved-session", directory: dir))
        let (_, receipt) = try recovered.beginTool(id: "new-id", name: "shell_execute", args: args)
        XCTAssertEqual(receipt?.output, "event-123")
        XCTAssertEqual(recovered.record.id, run.record.id)
    }

    func testUncertainPartialScriptIsNotRetried() throws {
        let run = try IntentAgentRun(directory: directory())
        let args = ["command": "apple-reminders create --title Test; sleep 60"]
        let (key, _) = try run.beginTool(id: "first", name: "shell_execute", args: args)
        try run.completeTool(key: key, output: "partial", succeeded: false, cancelled: true)
        XCTAssertThrowsError(try run.beginTool(id: "retry", name: "shell_execute", args: args))
    }

    func testStopPreventsNewWorkAndPersistsPartialResponse() throws {
        let run = try IntentAgentRun(directory: directory())
        run.cancel()
        XCTAssertThrowsError(try run.beginTool(id: "later", name: "shell_execute", args: ["command": "echo no"]))
        try run.finish(.cancelled, response: "First step finished")
        let saved = try JSONDecoder().decode(IntentAgentRun.Record.self, from: Data(contentsOf: run.url))
        XCTAssertEqual(saved.state, .cancelled)
        XCTAssertEqual(saved.partialResponse, "First step finished")
    }

    func testProgressOnlyCountsFinishedTools() throws {
        let run = try IntentAgentRun(directory: directory())
        let progress = Progress(totalUnitCount: 1)
        run.progress = progress
        let (key, _) = try run.beginTool(id: "one", name: "shell_execute", args: ["command": "echo one"])
        XCTAssertEqual(progress.completedUnitCount, 0)
        try run.completeTool(key: key, output: "one", succeeded: true, cancelled: false)
        XCTAssertEqual(progress.completedUnitCount, 1)
        XCTAssertEqual(progress.totalUnitCount, 2)
        try run.finish(.completed, response: "Done")
        XCTAssertEqual(progress.completedUnitCount, progress.totalUnitCount)
    }

    func testSystemStopCancelsOwnedTaskAndWaitsForCleanup() async throws {
        let run = try IntentAgentRun(directory: directory())
        let vm = AIChatViewModel()
        vm.sessionId = "intent-cancel-test"
        run.progress = Progress(totalUnitCount: 1)
        try run.attach(vm)
        defer { run.releaseProgress() }
        var cleanedUp = false
        let task = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(60)) } catch { }
            cleanedUp = true
        }
        vm.currentTask = task
        run.agentTask = task
        run.requestCancellation()
        // requestCancellation latches synchronously before its MainActor hop.
        XCTAssertTrue(run.cancellationRequested)
        do { try await run.waitForCompletion(); XCTFail("Cancellation should throw") } catch { }
        XCTAssertTrue(task.isCancelled)
        XCTAssertTrue(cleanedUp)
    }

    func testSystemProgressDoesNotStartFiniteBackgroundTask() throws {
        let run = try IntentAgentRun(directory: directory())
        let vm = AIChatViewModel()
        vm.sessionId = "intent-background-test"
        run.progress = Progress(totalUnitCount: 1)
        try run.attach(vm)
        defer { run.releaseProgress() }
        vm.beginBackgroundProcessing()
        XCTAssertEqual(vm.backgroundTaskID, .invalid)
        XCTAssertFalse(vm.backgroundSuspended)
    }

    func testRunRemainsDurablePastThirtySeconds() async throws {
        let run = try IntentAgentRun(directory: directory(), startedAt: Date().addingTimeInterval(-31))
        XCTAssertGreaterThan(Date().timeIntervalSince(run.record.startedAt), 30)
        let (key, _) = try run.beginTool(id: "long", name: "shell_execute", args: ["command": "test-fixture"])
        try run.checkpoint("First step saved")
        try await Task.sleep(for: .milliseconds(100))
        try run.completeTool(key: key, output: "Finished", succeeded: true, cancelled: false)
        let saved = try JSONDecoder().decode(IntentAgentRun.Record.self, from: Data(contentsOf: run.url))
        XCTAssertEqual(saved.id, run.record.id)
        XCTAssertEqual(saved.partialResponse, "First step saved")
        XCTAssertEqual(saved.receipts[key]?.output, "Finished")
    }
}
