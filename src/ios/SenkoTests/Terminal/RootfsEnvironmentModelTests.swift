import Foundation
import XCTest
@testable import Senko

/// Black-box tests for the Device environment model through its operations seam.
@MainActor
final class RootfsEnvironmentModelTests: XCTestCase {

    /// A scriptable stand-in for the runtime. Every closure runs off the main
    /// actor, so the shared state sits behind a lock.
    private final class FakeRuntime: @unchecked Sendable {
        private let lock = NSLock()
        private var _booted = false
        private var _fileExists = false
        private var _sizes: [Result<Int64, Error>] = []
        private var _sizeGates: [DispatchSemaphore?] = []
        private var _resetBackup: URL?
        private var _workGate: DispatchSemaphore?
        private(set) var calls: [String] = []
        private var _sizeReads = 0
        var sizeReads: Int { lock.withLock { _sizeReads } }

        var booted: Bool { get { lock.withLock { _booted } } set { lock.withLock { _booted = newValue } } }
        var fileExists: Bool { get { lock.withLock { _fileExists } } set { lock.withLock { _fileExists = newValue } } }
        var resetBackup: URL? { get { lock.withLock { _resetBackup } } set { lock.withLock { _resetBackup = newValue } } }
        var workGate: DispatchSemaphore? { get { lock.withLock { _workGate } } set { lock.withLock { _workGate = newValue } } }
        var recorded: [String] { lock.withLock { calls } }

        /// Size answers in call order; a gate holds that call until signalled.
        func queueSize(_ result: Result<Int64, Error>, gate: DispatchSemaphore? = nil) {
            lock.withLock { _sizes.append(result); _sizeGates.append(gate) }
        }

        private func record(_ call: String) { lock.withLock { calls.append(call) } }

        var operations: RootfsEnvironmentOperations {
            RootfsEnvironmentOperations(
                isBooted: { self.booted },
                rootfsExists: { self.fileExists },
                size: {
                    let (result, gate) = self.lock.withLock { () -> (Result<Int64, Error>, DispatchSemaphore?) in
                        self._sizeReads += 1
                        guard !self._sizes.isEmpty else { return (.success(1), nil) }
                        return (self._sizes.removeFirst(), self._sizeGates.removeFirst())
                    }
                    gate?.wait()
                    return try result.get()
                },
                boot: {
                    self.record("boot")
                    self.workGate?.wait()
                    self.booted = true
                },
                reset: { keep in
                    self.record("reset(\(keep))")
                    self.workGate?.wait()
                    return keep ? self.resetBackup : nil
                },
                restore: { url in
                    self.record("restore(\(url.lastPathComponent))")
                    self.workGate?.wait()
                }
            )
        }
    }

    private struct Boom: LocalizedError {
        var errorDescription: String? { "disk on fire" }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: Installed state

    func testInstalledWhenBootedEvenWithoutTheFile() async {
        let runtime = FakeRuntime()
        runtime.booted = true
        runtime.queueSize(.success(2_048))
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        XCTAssertNil(model.isInstalled, "unknown until the first check")
        XCTAssertFalse(model.canOperate)
        model.refresh()
        await waitUntil { model.storage == .bytes(2_048) }
        XCTAssertEqual(model.isInstalled, true)
        XCTAssertTrue(model.canOperate)
    }

    func testInstalledWhenTheRootfsFileExists() async {
        let runtime = FakeRuntime()
        runtime.fileExists = true
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.refresh()
        await waitUntil { model.isInstalled == true }
    }

    func testNotInstalledSkipsTheSizeRead() async {
        let runtime = FakeRuntime()
        runtime.queueSize(.failure(Boom()))
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.refresh()
        await waitUntil { model.isInstalled == false }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.storage, .measuring)
        XCTAssertEqual(runtime.sizeReads, 0)
    }

    // MARK: Size

    func testSizeFailureShowsUnavailableInsteadOfSpinning() async {
        let runtime = FakeRuntime()
        runtime.booted = true
        runtime.queueSize(.failure(Boom()))
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.refresh()
        await waitUntil { model.storage == .unavailable }
    }

    func testAnOlderRefreshFinishingLastIsDropped() async {
        let runtime = FakeRuntime()
        runtime.booted = true
        let slow = DispatchSemaphore(value: 0)
        runtime.queueSize(.success(111), gate: slow)
        runtime.queueSize(.success(222))
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.refresh()
        // Let the first refresh reach its (held) size read before the second starts.
        await waitUntil { runtime.sizeReads == 1 }
        model.refresh()
        await waitUntil { model.storage == .bytes(222) }
        slow.signal()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.storage, .bytes(222))
    }

    func testCancelledRefreshDoesNotPublish() async {
        let runtime = FakeRuntime()
        runtime.booted = true
        let gate = DispatchSemaphore(value: 0)
        runtime.queueSize(.success(333), gate: gate)
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.refresh()
        await waitUntil { runtime.sizeReads == 1 }
        model.cancelRefresh()
        gate.signal()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.storage, .measuring)
    }

    // MARK: Operations

    func testASecondOperationWhileOneRunsIsIgnored() async {
        let runtime = FakeRuntime()
        let gate = DispatchSemaphore(value: 0)
        runtime.workGate = gate
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.install()
        XCTAssertEqual(model.running, .install)
        XCTAssertFalse(model.canOperate)
        model.reset(keepUserData: false)
        model.install()
        XCTAssertEqual(model.running, .install)
        gate.signal()
        await waitUntil { model.running == nil && model.isInstalled == true }
        XCTAssertEqual(runtime.recorded, ["boot"])
        XCTAssertEqual(model.outcome, .succeeded(.install))
    }

    /// Not reachable from the screen, which hides "Restore saved files"
    /// without a backup; this pins the model's answer to a direct call.
    func testRestoreWithoutABackupIsAFailureWhenCalledDirectly() async {
        let runtime = FakeRuntime()
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.restoreBackup()
        XCTAssertEqual(model.outcome, .noBackup)
        XCTAssertEqual(model.outcome?.isSuccess, false)
        XCTAssertTrue(runtime.recorded.isEmpty)
    }

    /// Not reachable from the screen either (see above).
    func testRestoreWithoutABackupReplacesAnEarlierSuccessWhenCalledDirectly() async {
        let runtime = FakeRuntime()
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.install()
        await waitUntil { model.outcome == .succeeded(.install) }
        model.restoreBackup()
        XCTAssertEqual(model.outcome, .noBackup)
    }

    func testKeptResetRetainsTheReturnedBackupForRestore() async {
        let runtime = FakeRuntime()
        runtime.booted = true
        let backup = URL(fileURLWithPath: "/backups/first")
        runtime.resetBackup = backup
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.reset(keepUserData: true)
        await waitUntil { model.running == nil }
        XCTAssertEqual(model.retainedBackup, backup)
        XCTAssertTrue(model.hasBackup)
        XCTAssertEqual(model.outcome, .succeeded(.reset(keepUserData: true)))
        await waitUntil { !model.isRefreshing }
        model.restoreBackup()
        await waitUntil { model.running == nil && model.outcome == .succeeded(.restore) }
        XCTAssertEqual(runtime.recorded, ["reset(true)", "restore(first)"])
    }

    func testEraseKeepsAnEarlierBackup() async {
        let runtime = FakeRuntime()
        runtime.booted = true
        runtime.resetBackup = URL(fileURLWithPath: "/backups/kept")
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.reset(keepUserData: true)
        await waitUntil { model.running == nil && !model.isRefreshing }
        model.reset(keepUserData: false)
        await waitUntil { model.running == nil }
        XCTAssertEqual(model.outcome, .succeeded(.reset(keepUserData: false)))
        XCTAssertEqual(model.retainedBackup?.lastPathComponent, "kept")
    }

    func testFailureCarriesTheErrorDescription() async {
        let model = RootfsEnvironmentModel(operations: RootfsEnvironmentOperations(
            isBooted: { false }, rootfsExists: { false }, size: { 0 },
            boot: { throw Boom() }, reset: { _ in nil }, restore: { _ in }), store: RootfsMaintenanceStore())
        model.install()
        await waitUntil { model.running == nil }
        XCTAssertEqual(model.outcome, .failed(.install, reason: "disk on fire"))
        XCTAssertEqual(model.outcome?.isSuccess, false)
    }

    func testSuccessRefreshesTheInstalledState() async {
        let runtime = FakeRuntime()
        let model = RootfsEnvironmentModel(operations: runtime.operations, store: RootfsMaintenanceStore())
        model.refresh()
        await waitUntil { model.isInstalled == false }
        model.install()
        await waitUntil { model.isInstalled == true }
    }

    // MARK: Shared across screens

    func testAReopenedScreenSeesTheRunningOperationAndCannotStartAnother() async {
        let runtime = FakeRuntime()
        runtime.booted = true
        runtime.resetBackup = URL(fileURLWithPath: "/backups/shared")
        let gate = DispatchSemaphore(value: 0)
        let store = RootfsMaintenanceStore()
        runtime.workGate = gate
        let first = RootfsEnvironmentModel(operations: runtime.operations, store: store)
        first.reset(keepUserData: true)
        // The first screen closes; another opens from a different entry point.
        let second = RootfsEnvironmentModel(operations: runtime.operations, store: store)
        XCTAssertEqual(second.running, .reset(keepUserData: true))
        XCTAssertFalse(second.canOperate)
        second.install()
        second.reset(keepUserData: false)
        gate.signal()
        await waitUntil { second.running == nil }
        XCTAssertEqual(runtime.recorded, ["reset(true)"])
        XCTAssertEqual(second.outcome, .succeeded(.reset(keepUserData: true)))
        XCTAssertEqual(second.retainedBackup?.lastPathComponent, "shared")
        let third = RootfsEnvironmentModel(operations: runtime.operations, store: store)
        XCTAssertTrue(third.hasBackup, "a reopened screen keeps Restore saved files")
    }

    func testAFailedOperationRefreshesTheState() async {
        let runtime = FakeRuntime()
        runtime.fileExists = true
        let model = RootfsEnvironmentModel(operations: RootfsEnvironmentOperations(
            isBooted: { false }, rootfsExists: { runtime.fileExists }, size: { 7 },
            boot: { throw Boom() }, reset: { _ in nil }, restore: { _ in }), store: RootfsMaintenanceStore())
        XCTAssertNil(model.isInstalled)
        model.install()
        await waitUntil { model.outcome?.isSuccess == false && model.isInstalled == true }
        await waitUntil { model.storage == .bytes(7) }
    }

    func testRuntimeManagerErrorsGetSenkoWording() {
        let expected: [Int: String] = [
            1: AppLocalized("The built-in copy of the environment is missing. Reinstall Senko and try again."),
            3: AppLocalized("Saved environment files couldn't be checked. They were kept; use Erase and reset to start fresh."),
            4: AppLocalized("A fresh copy of the environment couldn't be prepared. Try again."),
            5: AppLocalized("The built-in copy of the environment is out of date. Update Senko and try again."),
        ]
        XCTAssertEqual(Set(expected.values).count, 4, "each code has its own message")
        for (code, message) in expected {
            let error = NSError(domain: "RootfsManager", code: code,
                                userInfo: [NSLocalizedDescriptionKey: "Existing Linux data could not be validated"])
            let reason = RootfsEnvironmentModel.reason(for: error)
            XCTAssertEqual(reason, message, "code \(code)")
            XCTAssertFalse(reason.contains("Linux"), "code \(code): \(reason)")
        }
        let unknown = NSError(domain: "RootfsManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "unmapped"])
        XCTAssertEqual(RootfsEnvironmentModel.reason(for: unknown), "unmapped")
        let other = NSError(domain: "Elsewhere", code: 3, userInfo: [NSLocalizedDescriptionKey: "disk full"])
        XCTAssertEqual(RootfsEnvironmentModel.reason(for: other), "disk full")
        XCTAssertEqual(RootfsEnvironmentModel.reason(for: Boom()), "disk on fire")
    }
}
