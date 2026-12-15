import Foundation
import XCTest
@testable import Senko

final class MountedFolderDeadlineTests: XCTestCase {
    func testSynchronousProviderCompletionBeforeContinuationInstallationReturnsValue() async throws {
        let result: Int = try await MountDeadline.run(seconds: 5, schedule: { _, _ in }) {
            $0(.success(42))
        }
        XCTAssertEqual(result, 42)
    }

    func testDeadlineReleasesAwaiterWhileProviderHasNotCompletedAndIgnoresLateCompletion() async {
        let provider = CompletionSlot<Int>()
        do {
            let _: Int = try await MountDeadline.run(seconds: 5, schedule: { seconds, deadline in
                XCTAssertEqual(seconds, 5)
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01, execute: deadline)
            }) { provider.set($0) }
            XCTFail("An unresponsive provider must time out")
        } catch {
            XCTAssertEqual(error as? MountDeadlineError, .timedOut)
        }
        provider.finish(.success(99))
        provider.finish(.failure(TestFailure.provider))
    }

    func testProviderFailureIsPreserved() async {
        do {
            let _: Int = try await MountDeadline.run(seconds: 5, schedule: { _, _ in }) {
                $0(.failure(TestFailure.provider))
            }
            XCTFail("Expected provider error")
        } catch {
            XCTAssertTrue(error is TestFailure)
        }
    }

    func testCancellationBeforeContinuationInstallationIsRemembered() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MountDeadline.run(seconds: 5, schedule: { _, _ in }) {
                (finish: @escaping @Sendable (Result<Int, Error>) -> Void) in
                finish(.success(1))
            }
        }
        do {
            _ = try await task.value
            XCTFail("Cancellation must win before install")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testConcurrentFinishesHaveOneWinner() async throws {
        let value: Int = try await MountDeadline.run(seconds: 5, schedule: { _, _ in }) { finish in
            DispatchQueue.concurrentPerform(iterations: 100) { finish(.success($0)) }
        }
        XCTAssertTrue((0..<100).contains(value))
    }
}

private enum TestFailure: Error { case provider }

/// Synchronizes the test's provider callback exactly as a native callback API does.
private final class CompletionSlot<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: (@Sendable (Result<Value, Error>) -> Void)?
    func set(_ completion: @escaping @Sendable (Result<Value, Error>) -> Void) {
        lock.withLock { self.completion = completion }
    }
    func finish(_ result: Result<Value, Error>) {
        let completion = lock.withLock { self.completion }
        completion?(result)
    }
}
