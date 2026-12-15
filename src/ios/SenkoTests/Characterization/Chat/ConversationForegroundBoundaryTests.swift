import XCTest
import UIKit
import ObjectiveC
import CryptoKit
@testable import Senko

private final class ApplicationStateProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var raw: Int = UIApplication.State.background.rawValue
    private var method: Method?
    private var original: IMP?
    private var replacement: IMP?

    func set(_ state: UIApplication.State) { lock.lock(); raw = state.rawValue; lock.unlock() }
    func install() throws {
        let method = try XCTUnwrap(class_getInstanceMethod(UIApplication.self, NSSelectorFromString("applicationState")))
        let block: @convention(block) (AnyObject) -> Int = { [unowned self] _ in
            self.lock.lock(); defer { self.lock.unlock() }; return self.raw
        }
        self.method = method
        original = method_getImplementation(method)
        replacement = imp_implementationWithBlock(block)
        method_setImplementation(method, replacement!)
    }
    func restore() {
        if let method, let original { method_setImplementation(method, original) }
        if let replacement { imp_removeBlock(replacement) }
        method = nil; replacement = nil
    }
    deinit { restore() }
}

@MainActor final class ConversationForegroundBoundaryTests: XCTestCase {
    func testForegroundResumeAndAlreadyInactiveRace() async throws {
        let keepAlive = BackgroundKeepAliveManager.shared
        let savedEnhanced = keepAlive.enhancedBackgroundEnabled
        keepAlive.enhancedBackgroundEnabled = false
        defer { keepAlive.enhancedBackgroundEnabled = savedEnhanced }
        var records: [[String: Any]] = []
        for state in [UIApplication.State.active, .inactive, .background] {
            let h = AgentLoopHarness()
            await h.start()
            let vm = h.vm!
            let probe = ApplicationStateProbe()
            probe.set(state)
            try probe.install()
            vm.backgroundSuspended = true
            var completed = 0
            let task = Task { await vm.waitIfBackgroundSuspended(); completed += 1 }
            let ready = await h.waitUntil(timeout: 3) { completed > 0 || vm.foregroundContinuation != nil }
            XCTAssertTrue(ready)
            let initiallyParked = vm.foregroundContinuation != nil
            if state == .background {
                probe.set(.inactive)
                NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
            }
            let resumed = await h.waitUntil(timeout: 3) { completed == 1 }
            XCTAssertTrue(resumed)
            NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
            await Task.yield()
            records.append(["state": state.rawValue, "initiallyParked": initiallyParked,
                "completed": completed, "suspended": vm.backgroundSuspended,
                "continuation": vm.foregroundContinuation != nil, "observer": vm.foregroundObserver != nil])
            if let remaining = vm.foregroundContinuation {
                vm.foregroundContinuation = nil
                remaining.resume()
            }
            await task.value
            probe.restore()
            vm.endBackgroundProcessing()
            await h.stop()
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        print("FOREGROUND_BOUNDARY_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("FOREGROUND_BOUNDARY_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "ec21a86962a80f4ab5b8524bf8f96a9952cf341dbfcf2feefa5df49938c23c2f", "Frozen original foreground matrix")
    }
}
