import XCTest
import Combine
import CryptoKit
@testable import Senko

@MainActor final class ConversationURLBoundaryTests: XCTestCase {
    func testMarkerPathAndBrokerContracts() throws {
        let esc = "\u{1B}", bell = "\u{07}"
        let prefix = esc + "]1337;SenkoOpenURL="
        let cases = ["", "plain text", "SenkoOpenURL=loose", prefix + "https://example.test/a" + bell,
            "before" + prefix + "senko://workspace/a%20b.txt" + esc + "\\after",
            prefix + "https://a.test" + bell + "middle" + prefix + "about:blank" + esc + "\\",
            prefix + bell, prefix + "bad url" + bell, prefix + "https://unterminated.test",
            prefix + "https://a.test" + esc + "broken" + bell,
            "😀" + prefix + "https://example.test/日本" + bell + "é",
            prefix + "https://a.test" + bell + prefix + "https://a.test" + bell]
        let markers: [[String: Any]] = cases.map {
            let result = SenkoURLMarker.extract(from: $0)
            return ["input": $0, "text": result.0, "urls": result.1.map { String(describing: $0) }]
        }
        let paths = ["senko://workspace", "senko://workspace/", "senko://workspace/a%20b.txt",
            "senko://workspace/a%2520b.txt", "senko://workspace/a%252520b.txt", "senko://workspace/%25literal",
            "senko://workspace//double", "senko://workspace/../a", "senko://workspace/%2Froot%2Fa",
            "senko://workspace/%E6%97%A5%E6%9C%AC?q=x#fragment", "https://example.test/a%252Fb"]
        let decoded = paths.map { SenkoURLPathDecoding.subPathCandidates(for: URL(string: $0)!) }
        let schemes: [String?] = [nil, "", "http", "HTTP", "https", "about", "senko", "SENKO", "file", "javascript", " https"]
        let supported = schemes.map { SenkoOpenURLBroker.isSupportedScheme($0) }
        let web = schemes.map { SenkoOpenURLBroker.isWebScheme($0) }
        // Hosted UI observers also consume the singleton; use the same production
        // type with independent subscriptions to pin this broker's emissions.
        let broker = SenkoOpenURLBroker()
        broker.consume()
        var events: [String] = []
        let subscription = broker.$pendingOffer.sink { events.append($0?.url.absoluteString ?? "<nil>") }
        broker.toolSheetVisible = true
        broker.terminalVisible = true
        broker.offer(URL(string: "https://example.test/first")!)
        broker.offer(URL(string: "senko://workspace/next")!)
        broker.consume()
        broker.consume()
        subscription.cancel()
        let object: [String: Any] = ["markers": markers, "paths": paths, "decoded": decoded,
            "schemes": schemes.map { $0 ?? "<nil>" }, "supported": supported, "web": web, "events": events,
            "sheet": broker.toolSheetVisible, "terminal": broker.terminalVisible]
        let bytes = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "3532de728c2a11cc03ebd48a5d72f42e31c6e25b37bca0df03d8ec2af194ba4c")
        let encoded = bytes.base64EncodedString()
        for (n, start) in stride(from: 0, to: encoded.count, by: 2048).enumerated() {
            let a = encoded.index(encoded.startIndex, offsetBy: start)
            let b = encoded.index(a, offsetBy: min(2048, encoded.count - start))
            print("URL_BOUNDARY_CHUNK \(n) \(encoded[a..<b]) END_CHUNK")
        }
        print("URL_BOUNDARY_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(markers.count, cases.count)
    }
}
