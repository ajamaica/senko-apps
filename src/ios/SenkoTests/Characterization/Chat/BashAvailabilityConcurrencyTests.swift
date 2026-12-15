import XCTest
@testable import Senko

final class BashAvailabilityConcurrencyTests: XCTestCase {
    private actor Presence {
        var count = 0
        var holdFirst = false
        var entered: CheckedContinuation<Void, Never>?
        var resumeProbe: CheckedContinuation<Void, Never>?
        init(holdFirst: Bool = false) { self.holdFirst = holdFirst }
        func run() async -> Int {
            count += 1
            entered?.resume(); entered = nil
            if holdFirst && count == 1 {
                await withCheckedContinuation { resumeProbe = $0 }
            } else { try? await Task.sleep(nanoseconds: 50_000_000) }
            return 0
        }
        func waitForStart() async {
            if count == 0 { await withCheckedContinuation { entered = $0 } }
        }
        func release() { resumeProbe?.resume(); resumeProbe = nil }
    }
    func testConcurrentCallersShareOneProbe() async {
        let installer = OnDemandBash(), presence = Presence()
        let count = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    let result = await installer.ensureBash(executor: .init { _, _ in await presence.run() })
                    if case .available = result { return true }; return false
                }
            }
            var available = 0
            for await result in group { if result { available += 1 } }
            return available
        }
        let probes = await presence.count
        XCTAssertEqual(count, 20)
        XCTAssertEqual(probes, 1)
    }
    func testDisappearanceInvalidatesCachedPresence() async {
        let installer = OnDemandBash(), presence = Presence()
        for _ in 0..<3 { _ = await installer.ensureBash(executor: .init { _, _ in await presence.run() }) }
        let cachedCount = await presence.count
        XCTAssertEqual(cachedCount, 1)
        await installer.markDisappeared()
        _ = await installer.ensureBash(executor: .init { _, _ in await presence.run() })
        let refreshedCount = await presence.count
        XCTAssertEqual(refreshedCount, 2)
    }
    func testDisappearanceDuringProbePreventsCachingStaleResult() async {
        let installer = OnDemandBash(), presence = Presence(holdFirst: true)
        let first = Task { await installer.ensureBash(executor: .init { _, _ in await presence.run() }) }
        await presence.waitForStart()
        await installer.markDisappeared()
        await presence.release()
        _ = await first.value
        _ = await installer.ensureBash(executor: .init { _, _ in await presence.run() })
        let probes = await presence.count
        XCTAssertEqual(probes, 2)
    }
}
