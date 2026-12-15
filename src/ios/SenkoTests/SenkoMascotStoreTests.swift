import UIKit
import XCTest
@testable import Senko

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

@MainActor
private final class Holder: Sendable {
    var store: SenkoMascotStore?
}

@MainActor
final class SenkoMascotStoreTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private var date = SenkoMascotStoreTests.at("2026-12-10")

    private static func at(_ day: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH"
        return formatter.date(from: day + " 12")!
    }
    private nonisolated static let christmas = SenkoMascotEvent(id: "christmas", starts: "2026-12-20", ends: "2026-12-26", image: "christmas.png")
    private nonisolated static let png = UIGraphicsImageRenderer(size: CGSize(width: 6, height: 4)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 6, height: 4)) }

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        suite = "SenkoMascotStoreTests.\(UUID())"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }
    private func make(events: @escaping @Sendable () async throws -> [SenkoMascotEvent] = { [SenkoMascotStoreTests.christmas] },
                      image: @escaping @Sendable (String) async throws -> Data = { _ in SenkoMascotStoreTests.png }) -> SenkoMascotStore {
        SenkoMascotStore(directory: directory, defaults: defaults, now: { [unowned self] in date },
                         loadEvents: events, loadImage: image)
    }

    func testStartsOnTheBundledCatWithoutTouchingTheNetwork() {
        let store = make(events: { XCTFail("must not fetch at launch"); return [] })
        XCTAssertNil(store.eventImage)
    }
    func testArtSavedAheadAppearsOnlyInsideItsDates() async {
        let store = make()
        await store.refresh()
        store.showCurrent()
        XCTAssertNil(store.eventImage)
        date = Self.at("2026-12-20")
        store.showCurrent()
        XCTAssertNotNil(store.eventImage)
        date = Self.at("2026-12-26")
        store.showCurrent()
        XCTAssertNotNil(store.eventImage)
        date = Self.at("2026-12-27")
        store.showCurrent()
        XCTAssertNil(store.eventImage)
    }
    func testDownloadedArtWaitsForTheNextHomeAppearance() async {
        date = Self.at("2026-12-21")
        let store = make()
        await store.refresh()
        XCTAssertNil(store.eventImage)
        store.showCurrent()
        XCTAssertNotNil(store.eventImage)
    }
    func testSavedArtWorksOfflineAfterRelaunch() async {
        await make().refresh()
        date = Self.at("2026-12-21")
        let relaunched = make(events: { throw URLError(.notConnectedToInternet) },
                              image: { _ in throw URLError(.notConnectedToInternet) })
        XCTAssertNotNil(relaunched.eventImage)
    }
    func testFarFutureEventsAreNotDownloadedYet() async {
        date = Self.at("2026-11-01")
        let store = make(image: { _ in XCTFail("too early"); return Data() })
        await store.refresh()
    }
    func testWithdrawnEventIsForgotten() async {
        date = Self.at("2026-12-21")
        let store = make()
        await store.refresh()
        store.showCurrent()
        await make(events: { [] }).refresh()
        XCTAssertNil(make().eventImage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("christmas.png").path))
    }
    func testFailedOrInvalidDownloadsKeepTheBundledCatAndRetry() async {
        date = Self.at("2026-12-21")
        for bad in [Data("<html>".utf8), Data(repeating: 0, count: SenkoMascotStore.maxImageBytes + 1)] {
            let store = make(image: { _ in bad })
            await store.refresh()
            store.showCurrent()
            XCTAssertNil(store.eventImage)
            XCTAssertEqual(defaults.double(forKey: SenkoMascotStore.nextCheckKey),
                           date.timeIntervalSince1970 + SenkoMascotStore.retryInterval)
        }
    }
    func testChecksWaitLongerAfterSuccessThanFailure() async {
        await make(events: { throw URLError(.timedOut) }).refresh()
        XCTAssertEqual(defaults.double(forKey: SenkoMascotStore.nextCheckKey),
                       date.timeIntervalSince1970 + SenkoMascotStore.retryInterval)
        await make().refresh()
        XCTAssertEqual(defaults.double(forKey: SenkoMascotStore.nextCheckKey),
                       date.timeIntervalSince1970 + SenkoMascotStore.checkInterval)
    }
    func testFailedCheckIsNotRepeatedUntilTheRetryDelayPasses() async {
        let calls = Counter()
        let store = make(events: { calls.add(); throw URLError(.timedOut) })
        store.refreshIfDue()
        await store.refreshTask?.value
        store.refreshIfDue()
        await store.refreshTask?.value
        XCTAssertEqual(calls.value, 1)
        date += SenkoMascotStore.retryInterval
        store.refreshIfDue()
        await store.refreshTask?.value
        XCTAssertEqual(calls.value, 2)
    }
    func testTurningTheCatOffStopsBeforeTheNextDownload() async {
        date = Self.at("2026-12-21")
        let holder = Holder()
        let images = Counter()
        let store = make(events: {
            await MainActor.run { holder.store?.cancelRefresh() }
            return [SenkoMascotStoreTests.christmas]
        }, image: { _ in images.add(); return SenkoMascotStoreTests.png })
        holder.store = store
        store.refreshIfDue()
        let task = store.refreshTask
        await task?.value
        XCTAssertEqual(images.value, 0)
        XCTAssertEqual(defaults.double(forKey: SenkoMascotStore.nextCheckKey), 0)
    }
    func testReadingStopsPastTheImageLimit() async throws {
        func stream(_ count: Int) -> AsyncStream<UInt8> {
            AsyncStream { continuation in
                for _ in 0..<count { continuation.yield(1) }
                continuation.finish()
            }
        }
        let fits = try await SenkoMascotStore.collect(stream(4), limit: 4)
        XCTAssertEqual(fits.count, 4)
        do {
            _ = try await SenkoMascotStore.collect(stream(5), limit: 4)
            XCTFail("must stop at the limit")
        } catch {}
    }
    func testAFailedListKeepsWhatIsSaved() async {
        await make().refresh()
        date = Self.at("2026-12-21")
        let store = make(events: { throw URLError(.timedOut) })
        await store.refresh()
        store.showCurrent()
        XCTAssertNotNil(store.eventImage)
    }
    func testImageNamesCannotLeaveTheCacheFolder() {
        XCTAssertFalse(SenkoMascotEvent(id: "x", starts: "2026-12-20", ends: "2026-12-26", image: "../x.png").isWellFormed)
        XCTAssertFalse(SenkoMascotEvent(id: "x", starts: "soon", ends: "2026-12-26", image: "x.png").isWellFormed)
        XCTAssertTrue(Self.christmas.isWellFormed)
    }
    func testOtherCalendarsStillCompareGregorianDays() {
        XCTAssertEqual(SenkoMascotStore.day(Self.at("2026-12-20")), "2026-12-20")
    }
}
