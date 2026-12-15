import XCTest
@testable import Senko

@MainActor
final class SuitePreviewWorkTests: XCTestCase {
    func testOnlyOnePreviewRunsAcrossSuspensions() async throws {
        let gate = SuitePreviewGate()
        var active = 0
        var maximum = 0
        var completed = 0
        let tasks = (0..<20).map { _ in
            Task { @MainActor in
                try await gate.run {
                    active += 1; maximum = max(maximum, active)
                    await Task.yield()
                    await Task.yield()
                    active -= 1; completed += 1
                }
            }
        }
        for task in tasks { try await task.value }
        XCTAssertEqual(maximum, 1)
        XCTAssertEqual(completed, 20)
    }

    func testCancelledWaiterFinishesWithoutStartingOrReleasingActiveWork() async throws {
        let gate = SuitePreviewGate()
        let activeStarted = expectation(description: "active preview started")
        var releaseActive: CheckedContinuation<Void, Never>?
        var cancelledRan = false
        let active = Task { @MainActor in
            try await gate.run {
                await withCheckedContinuation { releaseActive = $0; activeStarted.fulfill() }
            }
        }
        await fulfillment(of: [activeStarted], timeout: 5)
        let waiterStarted = expectation(description: "waiter queued")
        let waiter = Task { @MainActor in
            waiterStarted.fulfill()
            try await gate.run { cancelledRan = true }
        }
        await fulfillment(of: [waiterStarted], timeout: 5)
        waiter.cancel()
        do { try await waiter.value; XCTFail("Cancelled waiter succeeded") }
        catch is CancellationError {} catch { XCTFail("Unexpected \(error)") }
        XCTAssertFalse(cancelledRan)
        var successorRan = false
        let successor = Task { @MainActor in try await gate.run { successorRan = true } }
        await Task.yield()
        XCTAssertFalse(successorRan, "Cancellation must not release the active preview's permit")
        releaseActive?.resume()
        try await active.value
        try await successor.value
        XCTAssertTrue(successorRan)
    }

    func testCancellationDuringOpenClosesSessionWithoutRendering() async throws {
        let opened = expectation(description: "open in flight")
        var finishOpen: CheckedContinuation<Int, Never>?
        var closed: [Int] = []
        var rendered = false
        let task = Task { @MainActor in
            try await SuitePreviewWork.withSession(open: {
                await withCheckedContinuation { finishOpen = $0; opened.fulfill() }
            }, close: { closed.append($0) }, render: { _ in rendered = true })
        }
        await fulfillment(of: [opened], timeout: 5)
        task.cancel()
        finishOpen?.resume(returning: 42)
        do { try await task.value; XCTFail("Cancelled open succeeded") }
        catch is CancellationError {} catch { XCTFail("Unexpected \(error)") }
        XCTAssertEqual(closed, [42])
        XCTAssertFalse(rendered)
    }

    func testCancellationDuringRenderingClosesBeforeNextPreview() async throws {
        let gate = SuitePreviewGate()
        let rendering = expectation(description: "render in flight")
        var finishRender: CheckedContinuation<Void, Never>?
        var events: [String] = []
        let task = Task { @MainActor in
            try await gate.run {
                try await SuitePreviewWork.withSession(open: { 42 }, close: { _ in events.append("closed") }) { _ in
                    await withCheckedContinuation { finishRender = $0; rendering.fulfill() }
                }
            }
        }
        await fulfillment(of: [rendering], timeout: 5)
        let next = Task { @MainActor in try await gate.run { events.append("next") } }
        task.cancel()
        finishRender?.resume()
        do { try await task.value; XCTFail("Cancelled render succeeded") }
        catch is CancellationError {} catch { XCTFail("Unexpected \(error)") }
        try await next.value
        XCTAssertEqual(events, ["closed", "next"])
    }

    func testRenderingFailureStillClosesSession() async throws {
        enum Failure: Error { case render }
        var closed = false
        do {
            try await SuitePreviewWork.withSession(open: { 42 }, close: { _ in closed = true }) { _ in throw Failure.render }
            XCTFail("Render should fail")
        } catch Failure.render {} catch { XCTFail("Unexpected \(error)") }
        XCTAssertTrue(closed)
    }
}
