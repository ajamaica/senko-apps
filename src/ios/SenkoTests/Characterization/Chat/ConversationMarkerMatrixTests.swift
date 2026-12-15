import XCTest
import CryptoKit
@testable import Senko

final class ConversationMarkerMatrixTests: XCTestCase {
    func testMarkerControlCharactersAndMalformedSequences() throws {
        let esc = "\u{1B}", bell = "\u{07}"
        let marker = esc + "]1337;SenkoOpenURL="
        let prefixes = [marker, esc + "]1337;Wrong=", "SenkoOpenURL=", marker + marker]
        let contents = ["", "https://a.test", "a\nb", "a\rb", "a\tb", "a\u{0B}b", "a\u{00}b",
                        "a" + esc + "x", "a" + bell + "b", "😀日本", "a" + marker + "nested"]
        let endings = ["", bell, esc + "\\", esc + "x", bell + marker + "second" + bell]
        var records: [[String: Any]] = []
        for prefix in prefixes {
            for content in contents {
                for ending in endings {
                    for wrapped in [false, true] {
                        let input = (wrapped ? "beforeé" : "") + prefix + content + ending + (wrapped ? "after😀" : "")
                        let output = SenkoURLMarker.extract(from: input)
                        records.append(["input": input, "text": output.0, "urls": output.1.map { String(describing: $0) }])
                    }
                }
            }
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "47de9bc8bbd4d41f16cdb2e62145a07e0fa3d6328798cabc865be589ff526cd4")
        let encoded = bytes.base64EncodedString()
        for (n, start) in stride(from: 0, to: encoded.count, by: 2048).enumerated() {
            let a = encoded.index(encoded.startIndex, offsetBy: start)
            let b = encoded.index(a, offsetBy: min(2048, encoded.count - start))
            print("MARKER_MATRIX_CHUNK \(n) \(encoded[a..<b]) END_CHUNK")
        }
        print("MARKER_MATRIX_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 440)
    }
}
