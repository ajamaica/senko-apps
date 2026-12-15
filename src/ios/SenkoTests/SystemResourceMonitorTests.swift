import Combine
import XCTest
@testable import Senko

/// The CPU / memory meter of the running-shell cards (moved, unchanged, in
/// chat-core PR 8). Runs on the code before and after the move.
@MainActor
final class SystemResourceMonitorTests: XCTestCase {
    private func publishes(within seconds: TimeInterval, _ monitor: SystemResourceMonitor) -> Int {
        var count = 0
        let watch = monitor.objectWillChange.sink { _ in count += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        watch.cancel()
        return count
    }

    func testSamplesOnStartAndStopsCleanly() {
        let monitor = SystemResourceMonitor()
        monitor.start()
        XCTAssertGreaterThan(monitor.memTotal, 0)
        XCTAssertTrue(monitor.formattedCPU.hasPrefix("CPU "))
        XCTAssertTrue(monitor.formattedMem().hasSuffix(" GB"))
        XCTAssertTrue(monitor.formattedMem(compact: true).hasSuffix("G"))
        monitor.stop()
        XCTAssertEqual(publishes(within: 2.6, monitor), 0)
    }

    /// [pinned, not fixed] start() replaces its timer without invalidating
    /// the previous one, so a second start (the sheet's onAppear and its
    /// isLive onChange can both call it) leaves a timer stop() cannot reach:
    /// the meter keeps sampling every 2 s after the sheet has stopped it.
    func testSecondStartLeaksATimer() {
        let monitor = SystemResourceMonitor()
        monitor.start()
        monitor.start()
        monitor.stop()
        XCTAssertGreaterThan(publishes(within: 2.6, monitor), 0)
    }

    func testFormatting() {
        let monitor = SystemResourceMonitor()
        monitor.cpuUsage = 7.4
        monitor.memUsed = 1_610_612_736
        monitor.memTotal = 8_589_934_592
        XCTAssertEqual(monitor.formattedCPU, "CPU  7%")
        XCTAssertEqual(monitor.formattedMem(), "MEM 1.5/8.0 GB")
        XCTAssertEqual(monitor.formattedMem(compact: true), "MEM 1.5G")
    }
}
