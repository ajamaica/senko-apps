import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review: a page's read is from the descriptor and bounded.
@MainActor
final class BoundedReadTests: SenkoChatPageFixture {
    func testReadsAreWholeAndBounded() throws {
        let file = site(0).appendingPathComponent("blob.bin")
        try Data(repeating: 3, count: 600_000).write(to: file)
        guard case .success(let payload) = SenkoURLSchemeHandler.load(URL(string: "senko://workspace/site/blob.bin")!, sessionID: chats[0])
        else { return XCTFail("read") }
        XCTAssertEqual(payload.0, Data(repeating: 3, count: 600_000))
        XCTAssertGreaterThan(SenkoWebResource.readLimit, 0)
    }
}
