import XCTest
@testable import Senko

@MainActor
final class PublishedAppsHomeStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var answers: [Result<[PublishedApp], Error>] = []
    private var asked = 0

    private let trip = PublishedApp(id: "1", name: "Trip", url: "https://trip-abc234.apps.example", status: "active")
    private let book = PublishedApp(id: "2", name: "Book", url: "https://book-x7k2m9.apps.example", status: "paused", pausedReason: "owner")

    override func setUp() {
        defaults = UserDefaults(suiteName: "PublishedAppsHomeStoreTests")
        defaults.removePersistentDomain(forName: "PublishedAppsHomeStoreTests")
    }

    private func store() -> PublishedAppsHomeStore {
        PublishedAppsHomeStore(dependencies: .init(
            list: { [unowned self] in
                asked += 1
                return try answers.isEmpty ? [] : answers.removeFirst().get()
            },
            defaults: defaults, now: { [unowned self] in now }))
    }

    func testAListIsShownAndKeptForTheNextLaunch() async {
        answers = [.success([trip, book])]
        let first = store()
        XCTAssertEqual(first.apps, [])
        await first.refresh()
        XCTAssertEqual(first.apps, [trip, book])
        // A new launch: what was known is there before anything is asked.
        let second = store()
        XCTAssertEqual(second.apps, [trip, book])
        XCTAssertEqual(asked, 1)
    }

    func testAnAppWithNoAddressYetIsNotShown() async {
        answers = [.success([PublishedApp(id: "3", name: "Half", url: nil), trip])]
        let home = store()
        await home.refresh()
        XCTAssertEqual(home.apps, [trip])
    }

    func testTheBackendIsAskedAtMostOnceAMinuteUnlessSomethingChanged() async {
        answers = [.success([trip]), .success([trip, book]), .success([book])]
        let home = store()
        await home.refresh()
        now += 59
        await home.refresh()
        XCTAssertEqual(asked, 1)
        now += 1
        await home.refresh()
        XCTAssertEqual(home.apps, [trip, book])
        // This device changed something: asked at once.
        await home.refresh(force: true)
        XCTAssertEqual(asked, 3)
        XCTAssertEqual(home.apps, [book])
    }

    func testAFailedRefreshKeepsWhatWasKnown() async {
        answers = [.success([trip]), .failure(URLError(.notConnectedToInternet))]
        let home = store()
        await home.refresh()
        await home.refresh(force: true)
        XCTAssertEqual(home.apps, [trip])
        XCTAssertEqual(store().apps, [trip])
    }

    func testAnEmptyListClearsTheSection() async {
        answers = [.success([trip]), .success([])]
        let home = store()
        await home.refresh()
        await home.refresh(force: true)
        XCTAssertEqual(home.apps, [])
        XCTAssertEqual(store().apps, [])
        XCTAssertNil(defaults.data(forKey: PublishedAppsHomeStore.cacheKey))
    }

    func testAChangeOnThisDeviceRefreshesTheStore() async {
        answers = [.success([trip])]
        let home = store()
        PublishFlow.noteChange()
        for _ in 0..<50 where home.apps.isEmpty { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(home.apps, [trip])
    }

    func testWhenTheAccountChangesItsAppsLeaveHomeAndTheDevice() async {
        answers = [.success([trip]), .success([book])]
        let home = store()
        await home.refresh()
        home.accountChanged()
        XCTAssertEqual(home.apps, [])
        XCTAssertNil(defaults.data(forKey: PublishedAppsHomeStore.cacheKey))
        // The next account's list is asked for at once, not after a minute.
        await home.refresh()
        XCTAssertEqual(home.apps, [book])
    }

    func testAnAnswerForThePreviousAccountIsDropped() async {
        let gate = AsyncStream<Void>.makeStream()
        let old = trip
        let home = PublishedAppsHomeStore(dependencies: .init(
            list: {
                for await _ in gate.stream { break }
                return [old]
            },
            defaults: defaults, now: { [unowned self] in now }))
        let asking = Task { await home.refresh() }
        for _ in 0..<20 { await Task.yield() }
        home.accountChanged()
        gate.continuation.yield()
        await asking.value
        XCTAssertEqual(home.apps, [])
        XCTAssertNil(defaults.data(forKey: PublishedAppsHomeStore.cacheKey))
    }

    func testTheHostIsTheAddressWithoutItsScheme() {
        XCTAssertEqual(trip.host, "trip-abc234.apps.example")
        XCTAssertNil(PublishedApp(id: "3").host)
    }
}
