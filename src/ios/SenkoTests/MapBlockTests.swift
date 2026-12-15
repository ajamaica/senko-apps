import XCTest
import CoreLocation
@testable import Senko

final class MapBlockTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/maps/fixtures/\(name)")
        return try String(contentsOf: root, encoding: .utf8)
    }

    func testPolylineVectors() throws {
        let data = try XCTUnwrap(fixture("polyline6_vectors.json").data(using: .utf8))
        let vectors = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        for v in vectors {
            let encoded = v["encoded"] as! String
            let points = (v["points"] as! [[Double]]).map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
            XCTAssertEqual(Polyline6.encode(points), encoded)
            let decoded = Polyline6.decode(encoded)
            XCTAssertEqual(decoded.count, points.count)
            for (a, b) in zip(decoded, points) {
                XCTAssertEqual(a.latitude, b.latitude, accuracy: 1e-6)
                XCTAssertEqual(a.longitude, b.longitude, accuracy: 1e-6)
            }
        }
    }

    func testDecodesLargePolylineOffMainThread() async {
        let pts = (0..<20_000).map { CLLocationCoordinate2D(latitude: 19 + Double($0) * 1e-5, longitude: -99 - Double($0) * 1e-5) }
        let enc = Polyline6.encode(pts)
        let n = await Task.detached { Polyline6.decode(enc).count }.value
        XCTAssertEqual(n, 20_000)
    }

    func testParsesValidBlockAndDropsInvalidPins() throws {
        let block = try XCTUnwrap(MapBlock.parse(fixture("block_valid.json")))
        XCTAssertEqual(block.routes, ["senko://maps/r_0123456789ab.json"])
        XCTAssertEqual(block.pins.map(\.title), ["Zócalo", "Bellas Artes"])
        XCTAssertEqual(block.style, "standard")
    }

    func testPartialJSONIsNotValid() throws {
        XCTAssertNil(MapBlock.parse(try fixture("block_partial.txt")))
    }

    func testRejectsForeignRouteRefs() throws {
        let block = try XCTUnwrap(MapBlock.parse(fixture("block_foreign_ref.json")))
        XCTAssertEqual(block.routes, [])
        XCTAssertEqual(block.pins.count, 1)
    }

    func testEmptyBlockIsNil() {
        XCTAssertNil(MapBlock.parse(#"{"routes":[],"pins":[]}"#))
    }

    func testLimitsAndTruncation() {
        let pins = (0..<60).map { #"{"lat":1,"lon":1,"title":"\#(String(repeating: "x", count: 100))\#($0)"}"# }
        let text = #"{"pins":[\#(pins.joined(separator: ","))]}"#
        let block = MapBlock.parse(text)
        XCTAssertEqual(block?.pins.count, 50)
        XCTAssertEqual(block?.pins.first?.title.count, 80)
        XCTAssertNil(MapBlock.parse(String(repeating: " ", count: 16_385) + "{}"))
    }

    func testRouteFileDecodesFixture() throws {
        let data = try XCTUnwrap(fixture("route_walk.json").data(using: .utf8))
        let route = try JSONDecoder().decode(RouteFile.self, from: data)
        XCTAssertEqual(route.id, "r_0123456789ab")
        XCTAssertEqual(route.steps.first?.distanceM, 73)
        XCTAssertEqual(Polyline6.decode(route.polyline).count, 2)
    }

    func testFencedMarkdownRoundTrips() throws {
        let block = MapBlock(routes: ["senko://maps/r_0123456789ab.json"], pins: [], camera: nil, style: "standard")
        let md = block.fencedMarkdown()
        XCTAssertTrue(md.hasPrefix("```map\n") && md.hasSuffix("\n```"))
        let body = md.dropFirst("```map\n".count).dropLast("\n```".count)
        XCTAssertEqual(MapBlock.parse(String(body)), block)
    }

    func testRejectsRefsWithTrailingNewlineOrLeadingSpace() {
        XCTAssertTrue(MapRouteStore.isValidRef("senko://maps/r_0123456789ab.json"))
        XCTAssertFalse(MapRouteStore.isValidRef("senko://maps/r_0123456789ab.json\n"))
        XCTAssertFalse(MapRouteStore.isValidRef(" senko://maps/r_0123456789ab.json"))
        let text = #"{"routes":["senko://maps/r_0123456789ab.json\n"],"pins":[{"lat":1,"lon":1,"title":"A"}]}"#
        XCTAssertEqual(MapBlock.parse(text)?.routes, [])
    }

    func testMalformedFieldsDropOnlyTheInvalidParts() {
        let text = #"{"routes":[5,"senko://maps/r_0123456789ab.json"],"pins":[{"lat":"1","lon":1,"title":"bad"},{"lat":1,"lon":2,"title":"good"},{"lat":1,"lon":2,"title":7}],"camera":{"lat":"x"}}"#
        let block = MapBlock.parse(text)
        XCTAssertEqual(block?.pins.map(\.title), ["good"])
        XCTAssertEqual(block?.routes, ["senko://maps/r_0123456789ab.json"])
        XCTAssertNil(block?.camera)
    }

    func testInvalidCameraIsDropped() {
        let pin = #""pins":[{"lat":1,"lon":1,"title":"A"}]"#
        for cam in [#"{"lat":95,"lon":0,"span_m":1000}"#, #"{"lat":0,"lon":0,"span_m":0}"#,
                    #"{"lat":0,"lon":181,"span_m":1000}"#, #"{"lat":0,"lon":0,"span_m":30000000}"#] {
            let block = MapBlock.parse(#"{\#(pin),"camera":\#(cam)}"#)
            XCTAssertEqual(block?.pins.count, 1)
            XCTAssertNil(block?.camera, cam)
        }
        let ok = MapBlock.parse(#"{\#(pin),"camera":{"lat":19.4,"lon":-99.1,"span_m":1500}}"#)
        XCTAssertEqual(ok?.camera, MapCamera(lat: 19.4, lon: -99.1, spanM: 1500))
    }

    func testFittingKeepsOversizedCJKPinsUnderBudget() throws {
        let cjk = String(repeating: "漢", count: 80)
        let pins = (0..<50).map { MapPin(lat: 19.4 + Double($0) * 0.001, lon: -99.1, title: cjk, subtitle: cjk, symbol: nil) }
        let block = try XCTUnwrap(MapBlock.fitting(pins))
        let md = block.fencedMarkdown()
        let body = String(md.dropFirst("```map\n".count).dropLast("\n```".count))
        XCTAssertLessThanOrEqual(body.utf8.count, MapBlock.maxBytes)
        let parsed = try XCTUnwrap(MapBlock.parse(body))
        XCTAssertFalse(parsed.pins.isEmpty)
    }

    func testFittingMapsEmptySubtitleToNil() throws {
        let pin = MapPin(lat: 1, lon: 2, title: "A", subtitle: "", symbol: nil)
        let block = try XCTUnwrap(MapBlock.fitting([pin]))
        XCTAssertNil(block.pins[0].subtitle)
    }

    func testHostilePolylineDoesNotTrapAndDropsInvalidPoints() {
        // A valid point, then lat 95 (dropped), then lon 200 (dropped), then a valid point.
        let pts = [(19.0, -99.0), (95.0, -99.0), (19.0, 200.0), (19.5, -99.5)]
            .map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
        let decoded = Polyline6.decode(Polyline6.encode(pts))
        XCTAssertEqual(decoded.map(\.latitude), [19.0, 19.5])
        XCTAssertEqual(decoded.map(\.longitude), [-99.0, -99.5])
        // A varint far longer than 64 bits stops decoding instead of shifting past the word.
        let huge = Polyline6.encode([pts[0]]) + String(repeating: "~", count: 40) + "?"
        XCTAssertEqual(Polyline6.decode(huge).count, 1)
        // 2000 max-size (55-bit) deltas overflow a plain `+=` accumulator; they must wrap, not trap.
        let maxDelta = String(repeating: "~", count: 10) + "^"
        let wrapped = Polyline6.decode(String(repeating: maxDelta, count: 2000))
        XCTAssertTrue(wrapped.allSatisfy { (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude) })
    }

    func testCameraSpanDefaultsLikeAndroid() {
        let pin = #""pins":[{"lat":1,"lon":2}]"#
        XCTAssertEqual(MapBlock.parse(#"{\#(pin),"camera":{"lat":19.4,"lon":-99.1}}"#)?.camera,
                       MapCamera(lat: 19.4, lon: -99.1, spanM: 2000))
        XCTAssertEqual(MapBlock.parse(#"{\#(pin),"camera":{"lat":19.4,"lon":-99.1,"span_m":null}}"#)?.camera?.spanM, 2000)
        XCTAssertNil(MapBlock.parse(#"{\#(pin),"camera":{"lat":19.4,"lon":-99.1,"span_m":"x"}}"#)?.camera)
    }
}
