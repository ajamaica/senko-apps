import XCTest
import UIKit
import ObjectiveC
import CryptoKit
@testable import Senko

// Intercepts only the public UIKit grant API for the documented AgentLoop task.
// Other background-task callers keep UIKit's implementation.
private final class BackgroundGrantProbe: @unchecked Sendable {
    typealias Expiration = @convention(block) () -> Void
    typealias Begin = @convention(c) (AnyObject, Selector, NSString?, Expiration?) -> Int
    typealias End = @convention(c) (AnyObject, Selector, Int) -> Void
    private let lock = NSLock()
    private var next: Int = 8_000_000
    private var starts: [Int] = []
    private var stops: [Int] = []
    private var callbacks: [Int: Expiration] = [:]
    var invalid = false
    private var beginMethod: Method?
    private var endMethod: Method?
    private var oldBegin: IMP?
    private var oldEnd: IMP?
    private var newBegin: IMP?
    private var newEnd: IMP?

    var began: [Int] { lock.lock(); defer { lock.unlock() }; return starts }
    var ended: [Int] { lock.lock(); defer { lock.unlock() }; return stops }

    func install() throws {
        let beginSelector = #selector(UIApplication.beginBackgroundTask(withName:expirationHandler:))
        let endSelector = #selector(UIApplication.endBackgroundTask(_:))
        let begin = try XCTUnwrap(class_getInstanceMethod(UIApplication.self, beginSelector))
        let end = try XCTUnwrap(class_getInstanceMethod(UIApplication.self, endSelector))
        let originalBegin = method_getImplementation(begin)
        let originalEnd = method_getImplementation(end)
        let beginBlock: @convention(block) (AnyObject, NSString?, Expiration?) -> Int = { [unowned self] app, name, expiry in
            guard name as String? == "AgentLoop" else {
                return unsafeBitCast(originalBegin, to: Begin.self)(app, beginSelector, name, expiry)
            }
            self.lock.lock()
            defer { self.lock.unlock() }
            let id = self.invalid ? UIBackgroundTaskIdentifier.invalid.rawValue : self.next
            self.next += 1
            self.starts.append(id)
            if let expiry { self.callbacks[id] = expiry }
            return id
        }
        let endBlock: @convention(block) (AnyObject, Int) -> Void = { [unowned self] app, id in
            self.lock.lock()
            let ours = self.starts.contains(id)
            if ours { self.stops.append(id); self.callbacks[id] = nil }
            self.lock.unlock()
            if !ours { unsafeBitCast(originalEnd, to: End.self)(app, endSelector, id) }
        }
        beginMethod = begin; endMethod = end
        oldBegin = originalBegin; oldEnd = originalEnd
        newBegin = imp_implementationWithBlock(beginBlock)
        newEnd = imp_implementationWithBlock(endBlock)
        method_setImplementation(begin, newBegin!)
        method_setImplementation(end, newEnd!)
    }

    func expire(_ id: Int) {
        lock.lock(); let callback = callbacks[id]; lock.unlock()
        callback?()
    }

    func restore() {
        if let method = beginMethod, let oldBegin { method_setImplementation(method, oldBegin) }
        if let method = endMethod, let oldEnd { method_setImplementation(method, oldEnd) }
        if let newBegin { imp_removeBlock(newBegin) }
        if let newEnd { imp_removeBlock(newEnd) }
        beginMethod = nil; endMethod = nil; newBegin = nil; newEnd = nil
    }
    deinit { restore() }
}

@MainActor final class ConversationBackgroundBoundaryTests: XCTestCase {
    func testGrantExpiryAndRenewalMatrix() async throws {
        let keepAlive = BackgroundKeepAliveManager.shared
        let enhanced = keepAlive.enhancedBackgroundEnabled
        let speech = keepAlive.backgroundSpeakEnabled
        let notifier = AIChatViewModel.completionNotifier
        AIChatViewModel.completionNotifier = { _, _, _, _, _ in }
        defer {
            keepAlive.enhancedBackgroundEnabled = enhanced
            keepAlive.backgroundSpeakEnabled = speech
            AIChatViewModel.completionNotifier = notifier
        }
        var records: [[String: Any]] = []
        for mode in ["expires", "renews", "invalid"] {
            let harness = AgentLoopHarness()
            await harness.start()
            let vm = harness.vm!
            keepAlive.enhancedBackgroundEnabled = mode == "renews"
            keepAlive.backgroundSpeakEnabled = mode == "renews"
            let probe = BackgroundGrantProbe()
            probe.invalid = mode == "invalid"
            try probe.install()
            let baseline = AIChatViewModel.liveBackgroundTaskCount
            let streaming = AssistantBlock(kind: .shellTool(command: "fixture"), content: "")
            streaming.toolStatus = .streaming(bytes: 0)
            let running = AssistantBlock(kind: .fileReadTool(path: "fixture"), content: "")
            running.toolStatus = .running
            let finished = AssistantBlock(kind: .text, content: "done")
            finished.toolStatus = .success
            vm.messages = [ChatMessage(role: .assistant, content: "", blocks: [streaming, running, finished])]
            vm.toolDelayWaitCount = 1
            vm.beginBackgroundProcessing()
            let first = vm.backgroundTaskID.rawValue
            let beganDelta = AIChatViewModel.liveBackgroundTaskCount - baseline
            vm.beginBackgroundProcessing()
            let duplicateStarts = probe.began.count
            if mode != "invalid" { probe.expire(first) }
            let settled = await harness.waitUntil(timeout: 3) {
                mode == "invalid" || (mode == "renews" ? probe.began.count > duplicateStarts : vm.backgroundSuspended)
            }
            XCTAssertTrue(settled, mode)
            let afterExpiry = AIChatViewModel.liveBackgroundTaskCount - baseline
            let suspended = vm.backgroundSuspended
            let cancelled = vm.commandCancelledByUser
            let flags = vm.messages.flatMap(\.blocks).map(\.wasBackgroundSuspended)
            let beforeEndTimer = vm.backgroundStatusTimer != nil
            vm.endBackgroundProcessing()
            let endedSynchronously = AIChatViewModel.liveBackgroundTaskCount - baseline
            let drained = await harness.waitUntil(timeout: 3) {
                mode == "invalid" || probe.ended.count == probe.began.count
            }
            XCTAssertTrue(drained, mode)
            records.append(["mode": mode, "beganDelta": beganDelta, "duplicateStarts": duplicateStarts,
                "afterExpiry": afterExpiry, "suspended": suspended, "cancelled": cancelled, "flags": flags,
                "timerBeforeEnd": beforeEndTimer, "endedSynchronously": endedSynchronously,
                "starts": probe.began.count, "ends": probe.ended.count, "timerAfterEnd": vm.backgroundStatusTimer != nil])
            vm.backgroundStatusTimer?.invalidate()
            vm.backgroundStatusTimer = nil
            vm.toolDelayWaitCount = 0
            probe.restore()
            SessionBadgeStore.shared.remove(.unread, for: harness.sid)
            await harness.stop()
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        print("BACKGROUND_GRANTS_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("BACKGROUND_GRANTS_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "8d016da1eed503c67265bb2994d49b5f939ee80562087856cb97a8b4cea390d5", "Frozen original background-grants matrix")
    }
}
