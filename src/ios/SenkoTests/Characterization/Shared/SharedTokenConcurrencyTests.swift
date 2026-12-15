import XCTest
import CryptoKit
@testable import Senko

private final class TokenCountProbeResults: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [Int]
    init(count: Int) { counts = Array(repeating: -1, count: count) }
    func put(_ value: Int, at index: Int) { lock.lock(); counts[index] = value; lock.unlock() }
    func snapshot() -> [Int] { lock.lock(); defer { lock.unlock() }; return counts }
}

final class SharedTokenConcurrencyTests: XCTestCase {
    func testParallelCountsAndLongPieces() throws {
        let inputs = [String(repeating: "hello world! ", count: 1000),
                      String(repeating: "a", count: 16384),
                      String(repeating: "0123456789", count: 2000),
                      String(repeating: "日本語😀", count: 2000)]
        let rounds = 8
        let results = TokenCountProbeResults(count: inputs.count * rounds)
        let began = Date()
        DispatchQueue.concurrentPerform(iterations: inputs.count * rounds) { index in
            results.put(Senko.BPETokenizer.shared.countTokens(inputs[index % inputs.count]), at: index)
        }
        let elapsed = Date().timeIntervalSince(began)
        let counts = results.snapshot()
        for index in inputs.count..<counts.count { XCTAssertEqual(counts[index], counts[index % inputs.count]) }
        let bytes = try JSONSerialization.data(withJSONObject: counts)
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "1be97358441ca59d0d54084722b716bc70ad0081f41b8a1c3e7df9a22bac33e6")
        print("TOKEN_CONCURRENCY_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("TOKEN_CONCURRENCY_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        print("TOKEN_CONCURRENCY_ELAPSED " + String(elapsed))
        XCTAssertFalse(counts.contains(-1))
    }
}
