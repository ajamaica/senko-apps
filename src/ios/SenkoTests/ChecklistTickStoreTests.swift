import XCTest
@testable import Senko

final class ChecklistTickStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var clock: TimeInterval = 0

    override func setUp() {
        suite = "ChecklistTickStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        clock = 0
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeStore() -> ChecklistTickStore {
        ChecklistTickStore(defaults: defaults, key: "ticks", now: { [unowned self] in
            clock += 1
            return Date(timeIntervalSince1970: clock)
        })
    }

    func testBlockKeyIsSHA256Hex() {
        XCTAssertEqual(ChecklistTickStore.blockKey("abc"),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testBlockKeyMatchesSharedFixture() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/checklist/fixtures/tick_keys.json")
        struct Cases: Decodable { var cases: [[String]] }
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).cases
        XCTAssertFalse(cases.isEmpty)
        for c in cases { XCTAssertEqual(ChecklistTickStore.blockKey(c[0]), c[1], c[0]) }
    }

    func testTicksPersistPerBodyAndIndex() {
        let store = makeStore()
        XCTAssertEqual(store.overrides(forBody: "A"), [:])
        store.set(true, index: 2, body: "A")
        store.set(false, index: 0, body: "A")
        store.set(true, index: 0, body: "B")
        XCTAssertEqual(makeStore().overrides(forBody: "A"), [2: true, 0: false])
        XCTAssertEqual(makeStore().overrides(forBody: "B"), [0: true])
    }

    func testEvictsLeastRecentlyUsedBeyondLimit() {
        let store = makeStore()
        for i in 0..<ChecklistTickStore.maxBlocks { store.set(true, index: 0, body: "body\(i)") }
        XCTAssertEqual(store.overrides(forBody: "body0"), [0: true])  // read refreshes body0
        store.set(true, index: 0, body: "body\(ChecklistTickStore.maxBlocks)")
        XCTAssertEqual((defaults.dictionary(forKey: "ticks") ?? [:]).count, ChecklistTickStore.maxBlocks)
        XCTAssertEqual(store.overrides(forBody: "body0"), [0: true])
        XCTAssertEqual(store.overrides(forBody: "body1"), [:])
        XCTAssertEqual(store.overrides(forBody: "body\(ChecklistTickStore.maxBlocks)"), [0: true])
    }
}
