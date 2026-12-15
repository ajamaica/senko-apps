import XCTest
@testable import Senko

final class MapRouteStoreTests: XCTestCase {
    func testWriteThenReadBySessionRef() throws {
        let sid = "test-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(at: MapRouteStore.directory(for: sid).deletingLastPathComponent()) }
        let id = MapRouteStore.newRouteID()
        XCTAssertTrue(MapRouteStore.isValidRef("senko://maps/\(id).json"))
        let route = RouteFile(v: 1, id: id, mode: "walking", distanceM: 10, durationS: 5, polyline: "ohaad@~ora|DoaD~rN",
                              from: MapPin(lat: 1, lon: 2, title: "A", subtitle: nil, symbol: nil),
                              to: MapPin(lat: 3, lon: 4, title: "B", subtitle: nil, symbol: nil), steps: [])
        let ref = try MapRouteStore.write(route, sessionId: sid)
        XCTAssertEqual(ref, "senko://maps/\(id).json")
        let previous = AIChatViewModel.activeSessionId
        AIChatViewModel.activeSessionId = sid
        defer { AIChatViewModel.activeSessionId = previous }
        XCTAssertEqual(MapRouteStore.read(ref: ref), route)
        XCTAssertNil(MapRouteStore.read(ref: "senko://maps/r_ffffffffffff.json"))
        XCTAssertNil(MapRouteStore.read(ref: "senko://attachments/\(id).json"))
    }
}
